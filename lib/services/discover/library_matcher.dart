import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/logging/logger.dart';

/// TMDB 条目 ↔ Emby 库内条目的对应关系。
///
/// 匹配顺序（从准到糙）：
/// 1. Emby `ProviderIds.Tmdb` 精确命中（服务端刮削过才有）；
/// 2. 标题（中文名/原名）规范化后相等 + 年份差 ≤1；
/// 3. 只有标题相等（年份缺失时）。
/// 宁可漏配也不要错配——把 A 的「已在库」徽标贴到 B 身上，
/// 点进去播错片比没徽标糟得多。
class LibraryMatcher {
  LibraryMatcher._();

  static final LibraryMatcher instance = LibraryMatcher._();

  List<EmbyItem> _items = const [];
  EmbyServer? _server;
  DateTime? _loadedAt;

  /// 缓存属于哪台服务器：切服后旧索引不许继续用。
  String? _loadedServerId;
  Future<void>? _loading;

  EmbyServer? get server => _server;
  List<EmbyItem> get items => _items;
  bool get hasLibrary => _items.isNotEmpty;

  String _normalize(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_:：·・.,，。!！?？()（）\[\]【】]'), '')
      .trim();

  /// 拉当前服务器的电影+剧集索引（只拉一次，30 分钟内复用）。
  /// 没配服务器 / 拉失败时静默降级为「无库」，发现页照常浏览。
  Future<void> ensureLoaded({bool force = false}) async {
    await EmbyService.instance.load();
    final activeId = EmbyService.instance.activeServer?.id;
    final fresh =
        _loadedAt != null &&
        _loadedServerId == activeId &&
        DateTime.now().difference(_loadedAt!) < const Duration(minutes: 30);
    if (!force && fresh) return;
    if (_loading != null) return _loading;
    _loading = _load();
    try {
      await _loading;
    } finally {
      _loading = null;
    }
  }

  Future<void> _load() async {
    try {
      await EmbyService.instance.load();
      final server = EmbyService.instance.activeServer;
      final client = EmbyService.instance.activeClient;
      if (server == null || client == null) {
        _items = const [];
        _server = null;
        // 没服务器不记新鲜：加了服务器后下次立刻重试。
        _loadedAt = null;
        _loadedServerId = null;
        return;
      }
      final libraries = await client.fetchLibraries(server.userId);
      final all = <EmbyItem>[];
      var failures = 0;
      for (final library in libraries) {
        if (library.collectionType != 'movies' &&
            library.collectionType != 'tvshows' &&
            library.collectionType.isNotEmpty) {
          continue;
        }
        try {
          all.addAll(
            await client.fetchItems(
              userId: server.userId,
              parentId: library.id,
            ),
          );
        } catch (e) {
          failures++;
          KazumiLogger().w(
            'Discover: library ${library.name} load failed',
            error: e,
          );
        }
      }
      _items = all;
      _server = server;
      _loadedServerId = server.id;
      // 有库拉失败不记新鲜，下次进发现页重试补齐。
      _loadedAt = failures == 0 ? DateTime.now() : null;
    } catch (e) {
      KazumiLogger().w('Discover: library index load failed', error: e);
      // 失败不记新鲜，否则 30 分钟内都当「无库」。
      _loadedAt = null;
      _loadedServerId = null;
    }
  }

  /// 找 TMDB 条目在库里的对应项；找不到返回 null。
  EmbyItem? match(TmdbItem item) => matchIn(_items, item);

  /// 在给定条目集合里匹配（跨服务器搜索复用同一套规则）。
  EmbyItem? matchIn(List<EmbyItem> items, TmdbItem item) {
    if (items.isEmpty) return null;
    for (final candidate in items) {
      if (candidate.tmdbId == item.id &&
          ((item.mediaType == TmdbMediaType.movie && candidate.isMovie) ||
              (item.mediaType == TmdbMediaType.tv && candidate.isSeries))) {
        return candidate;
      }
    }
    final titles = {
      _normalize(item.title),
      if (item.originalTitle.isNotEmpty) _normalize(item.originalTitle),
    }..remove('');
    EmbyItem? titleOnly;
    for (final candidate in items) {
      final typeOk = item.mediaType == TmdbMediaType.movie
          ? candidate.isMovie
          : candidate.isSeries;
      if (!typeOk) continue;
      if (!titles.contains(_normalize(candidate.name))) continue;
      final year = item.year;
      final candidateYear = candidate.productionYear;
      if (year == null || candidateYear == null) {
        titleOnly ??= candidate;
      } else if ((year - candidateYear).abs() <= 1) {
        return candidate;
      }
    }
    return titleOnly;
  }

  bool isInLibrary(TmdbItem item) => match(item) != null;

  /// 点击 TMDB 条目时直接搜用户全部服务器（不只当前激活那台）：
  /// 按中文名 + 原名逐台 SearchTerm，再用同一套匹配规则判定。
  /// 返回命中的条目与所在服务器、实际搜过的台数、失败台数，
  /// UI 据此给出「已在库 / 库里没有 / 没配服务器」的明确状态。
  Future<({EmbyItem? item, EmbyServer? server, int searched, int failed})>
  searchAllServers(TmdbItem item) async {
    await EmbyService.instance.load();
    final servers = EmbyService.instance.servers;
    if (servers.isEmpty) {
      return (item: null, server: null, searched: 0, failed: 0);
    }
    final keywords = <String>{
      item.title.trim(),
      if (item.originalTitle.trim().isNotEmpty) item.originalTitle.trim(),
    }..remove('');
    var searched = 0;
    var failed = 0;
    // 激活服务器优先，命中即返回（详情页不用切服务器）。
    final ordered = [...servers]
      ..sort((a, b) {
        final activeId = EmbyService.instance.activeServer?.id;
        return (b.id == activeId ? 1 : 0) - (a.id == activeId ? 1 : 0);
      });
    for (final server in ordered) {
      try {
        final client = EmbyService.instance.clientFor(server);
        final found = <EmbyItem>[];
        for (final keyword in keywords) {
          found.addAll(
            await client.search(
              userId: server.userId,
              keyword: keyword,
              limit: 30,
              includeItemTypes: 'Movie,Series',
            ),
          );
        }
        searched++;
        final hit = matchIn(found, item);
        if (hit != null) {
          return (
            item: hit,
            server: server,
            searched: searched,
            failed: failed,
          );
        }
      } catch (e) {
        failed++;
        KazumiLogger().w(
          'Discover: search server ${server.name} failed',
          error: e,
        );
      }
    }
    return (item: null, server: null, searched: searched, failed: failed);
  }

  /// 搜全部服务器并返回每台的命中（片源卡展示用，不命中即返回）。
  Future<
    ({
      List<({EmbyItem item, EmbyServer server})> hits,
      int searched,
      int failed,
    })
  >
  searchAllServersList(TmdbItem item) async {
    await EmbyService.instance.load();
    final servers = EmbyService.instance.servers;
    final keywords = <String>{
      item.title.trim(),
      if (item.originalTitle.trim().isNotEmpty) item.originalTitle.trim(),
    }..remove('');
    final hits = <({EmbyItem item, EmbyServer server})>[];
    var searched = 0, failed = 0;
    await Future.wait([
      for (final server in servers)
        () async {
          try {
            final client = EmbyService.instance.clientFor(server);
            final found = <EmbyItem>[];
            for (final keyword in keywords) {
              found.addAll(
                await client.search(
                  userId: server.userId,
                  keyword: keyword,
                  limit: 30,
                  includeItemTypes: 'Movie,Series',
                ),
              );
            }
            searched++;
            final hit = matchIn(found, item);
            if (hit != null) hits.add((item: hit, server: server));
          } catch (e) {
            failed++;
            KazumiLogger().w('search server ${server.name} failed', error: e);
          }
        }(),
    ]);
    return (hits: hits, searched: searched, failed: failed);
  }

  /// 库内高频类型名（Emby 的中文类型名），给「为你推荐」做画像。
  /// 映射到 TMDB genre id 的表在 [tmdbGenreIdsForLibrary]。
  List<String> get topLibraryGenres {
    final counts = <String, int>{};
    for (final item in _items) {
      for (final genre in item.genres) {
        counts[genre] = (counts[genre] ?? 0) + 1;
      }
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in sorted.take(5)) e.key];
  }

  /// Emby 中文类型名 → TMDB genre id（电影/剧集 id 表不同，
  /// 这里用电影表，剧集侧由调用方过滤不存在的 id 也不报错——
  /// TMDB 对未知 genre id 只是返回空，所以剧集单独给一份）。
  List<int> tmdbGenreIdsForLibrary(TmdbMediaType type) {
    const movieMap = <String, int>{
      '动作': 28,
      '冒险': 12,
      '动画': 16,
      '喜剧': 35,
      '犯罪': 80,
      '纪录': 99,
      '剧情': 18,
      '家庭': 10751,
      '奇幻': 14,
      '历史': 36,
      '恐怖': 27,
      '音乐': 10402,
      '悬疑': 9648,
      '爱情': 10749,
      '科幻': 878,
      '惊悚': 53,
      '战争': 10752,
      '西部': 37,
    };
    const tvMap = <String, int>{
      '动作': 10759,
      '冒险': 10759,
      '动画': 16,
      '喜剧': 35,
      '犯罪': 80,
      '纪录': 99,
      '剧情': 18,
      '家庭': 10751,
      '奇幻': 10765,
      '悬疑': 9648,
      '科幻': 10765,
      '战争': 10768,
      '西部': 37,
      '儿童': 10762,
      '真人秀': 10764,
      '脱口秀': 10767,
    };
    final map = type == TmdbMediaType.movie ? movieMap : tvMap;
    final ids = <int>[];
    for (final genre in topLibraryGenres) {
      final id = map[genre];
      if (id != null && !ids.contains(id)) ids.add(id);
    }
    return ids;
  }

  /// 库内剧集（日历用）：优先有进度/收藏的，再补其余。
  List<EmbyItem> get librarySeries {
    final series = _items.where((e) => e.isSeries).toList();
    series.sort((a, b) {
      int score(EmbyItem e) =>
          (e.isFavorite ? 2 : 0) + (e.isInProgress ? 1 : 0);
      return score(b).compareTo(score(a));
    });
    return series;
  }
}
