import 'package:flutter/material.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/discover/tmdb_detail_page.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/request/clients/tmdb_client.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/services/discover/watchlist_store.dart';
import 'package:XL/theme/rex_big_view.dart';

/// TMDB 发现页：今日趋势 / 热门电影 / 热门剧集 / 为你推荐
/// 四个模块可排序、可隐藏；顶部筛选（地区/类型/年份/评分）
/// 一旦启用就切到筛选结果网格。库内已有的片子贴「已在库」。
///
/// TMDB 的定位：发现只在 Emby 底胶囊内（[capsule] 页签），没有独立
/// 发现页；还没有导入/加载 Emby 服务器时它就是 Emby 首页
/// （[embedded] 模式嵌在 Emby 首页页签里，带「导入服务器」入口）。
/// 版式与 Emby 首页一致：通栏 hero 大图轮播 + 海报轨道，筛选 chips
/// 与搜索在 hero 下方，海报沉浸、无白卡。
/// 点击任意电影/剧集逐台检索用户全部 Emby 服务器（弹层逐台显示
/// 检索中 / 已在库 / 没有 / 没连上）：有 → 片源卡选源进 Emby 详情，
/// 没有 → 「媒体库里还没有这部作品」+ 收想看票 / 看 TMDB 详情。
class DiscoverPage extends StatefulWidget {
  const DiscoverPage({
    super.key,
    this.embedded = false,
    this.capsule = false,
    this.onImportServer,
  });

  /// 嵌在 Emby 首页（无服务器状态）时为 true：标题区带导入入口、
  /// 底部给二级导航胶囊留白。
  final bool embedded;

  /// Emby 首页胶囊「发现」页签：有服务器时也在首页内显示 TMDB。
  final bool capsule;

  /// 「导入服务器」面板入口（embedded 时由 Emby 首页传入）。
  final VoidCallback? onImportServer;

  @override
  State<DiscoverPage> createState() => _DiscoverPageState();
}

class _DiscoverPageState extends State<DiscoverPage> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  TmdbDiscoverFilter _filter = const TmdbDiscoverFilter();
  List<TmdbGenre> _movieGenres = const [];
  List<TmdbGenre> _tvGenres = const [];

  final Map<String, Future<List<TmdbItem>>> _moduleFutures = {};
  Future<List<TmdbItem>>? _filterFuture;
  Future<List<TmdbItem>>? _searchFuture;
  int _refreshTick = 0;

  bool get _filtering => !_filter.isEmpty;
  bool get _searching => _query.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    DiscoverModulePrefs.revision.addListener(_onPrefsChanged);
    _bootstrap();
  }

  @override
  void dispose() {
    DiscoverModulePrefs.revision.removeListener(_onPrefsChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _bootstrap() async {
    // 库索引与类型表并行拉；失败都不挡浏览（徽标/筛选降级）。
    await LibraryMatcher.instance.ensureLoaded();
    if (mounted) setState(() {});
    if (!TmdbClient.instance.isConfigured) return;
    try {
      final results = await Future.wait([
        TmdbClient.instance.genres(TmdbMediaType.movie),
        TmdbClient.instance.genres(TmdbMediaType.tv),
      ]);
      if (!mounted) return;
      setState(() {
        _movieGenres = results[0];
        _tvGenres = results[1];
      });
    } catch (_) {
      // 类型表拉不到时筛选行只剩地区/年份/评分，照常可用。
    }
  }

  Future<List<TmdbItem>> _moduleFuture(String module) {
    return _moduleFutures.putIfAbsent(module, () {
      final client = TmdbClient.instance;
      final force = _refreshTick > 0;
      return switch (module) {
        'trending' => client.trending(forceRefresh: force),
        'popularMovie' => client.popular(
          TmdbMediaType.movie,
          forceRefresh: force,
        ),
        'popularTv' => client.popular(TmdbMediaType.tv, forceRefresh: force),
        'upcoming' => client.upcoming(forceRefresh: force),
        'topRated' => client.topRated(TmdbMediaType.movie, forceRefresh: force),
        'forYou' => _forYou(force),
        _ => Future.value(const <TmdbItem>[]),
      };
    });
  }

  Future<List<TmdbItem>> _forYou(bool force) async {
    await LibraryMatcher.instance.ensureLoaded();
    final matcher = LibraryMatcher.instance;
    final movieIds = matcher.tmdbGenreIdsForLibrary(TmdbMediaType.movie);
    final tvIds = matcher.tmdbGenreIdsForLibrary(TmdbMediaType.tv);
    final results = await Future.wait([
      TmdbClient.instance.discoverByGenres(
        TmdbMediaType.movie,
        movieIds,
        forceRefresh: force,
      ),
      TmdbClient.instance.discoverByGenres(
        TmdbMediaType.tv,
        tvIds,
        forceRefresh: force,
      ),
    ]);
    // 库里已有的不算「推荐发现」，滤掉；两类交错排。
    final merged = <TmdbItem>[];
    final seen = <String>{};
    for (var i = 0; i < 20; i++) {
      for (final list in results) {
        if (i >= list.length) continue;
        final item = list[i];
        if (!seen.add(item.key)) continue;
        if (matcher.isInLibrary(item)) continue;
        merged.add(item);
      }
    }
    return merged;
  }

  void _applyFilter(TmdbDiscoverFilter filter) {
    setState(() {
      _filter = filter;
      _filterFuture = _filtering ? TmdbClient.instance.discover(filter) : null;
    });
  }

  void _runSearch(String value) {
    setState(() {
      _query = value;
      _searchFuture = _searching ? TmdbClient.instance.search(value) : null;
    });
  }

  Future<void> _refresh() async {
    setState(() {
      _refreshTick++;
      _moduleFutures.clear();
      if (_filtering) {
        _filterFuture = TmdbClient.instance.discover(
          _filter,
          forceRefresh: true,
        );
      }
    });
    await LibraryMatcher.instance.ensureLoaded(force: true);
    if (mounted) setState(() {});
  }

  bool _searchingLibrary = false;

  /// 点击 TMDB 条目：弹层逐台检索全部 Emby 服务器并逐台显示状态；
  /// 命中给片源卡选源进 Emby 详情，未命中给「媒体库里还没有这部
  /// 作品」+ 想看 / TMDB 详情。检索与匹配复用 [LibraryMatcher.matchIn]。
  Future<void> _openDetail(TmdbItem item) async {
    if (_searchingLibrary) return;
    _searchingLibrary = true;
    try {
      final result = await showModalBottomSheet<_LibrarySearchResult>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _LibrarySearchSheet(
          item: item,
          canImportServer: widget.embedded && widget.onImportServer != null,
        ),
      );
      if (!mounted || result == null) return;
      switch (result.action) {
        case _LibrarySearchAction.openLibrary:
          final hit = result.hit!;
          // 命中在别的服务器上就先切过去，详情/播放才对得上。
          if (EmbyService.instance.activeServer?.id != hit.server.id) {
            await EmbyService.instance.setActive(hit.server.id);
          }
          if (!mounted) return;
          await context.pushNamed('/emby/detail', arguments: hit.item);
        case _LibrarySearchAction.openTmdbDetail:
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TmdbDetailPage(
                item: item,
                searchedServers: result.searched,
                failedServers: result.failed,
              ),
            ),
          );
        case _LibrarySearchAction.importServer:
          widget.onImportServer?.call();
      }
    } finally {
      _searchingLibrary = false;
    }
  }

  /// hero 顶栏 / 无 hero 时的页头：标题 + 导入（embedded）+ 模块调节。
  /// hero 在时浮在图上（玻璃），不在时是普通大标题行。
  Widget _head({required bool onHero}) {
    final title = widget.embedded ? 'TMDB' : '发现';
    if (!onHero) {
      return SafeArea(
        bottom: false,
        child: LuPageHead(
          title: title,
          topPadding: 10,
          actions: [
            if (widget.embedded && widget.onImportServer != null)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: FilledButton.icon(
                  onPressed: widget.onImportServer,
                  icon: const Icon(Icons.dns_rounded, size: 17),
                  label: const Text('导入服务器'),
                ),
              ),
            LuIconBtn(
              icon: Icons.tune_rounded,
              tooltip: '模块排序与显隐',
              onTap: _showModuleEditor,
            ),
          ],
        ),
      );
    }
    final dark = LuColors.isDark(context);
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        child: Row(
          children: [
            // 与首页服务器胶囊同款玻璃 chip，只换文案，不变形。
            Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 13),
              decoration: BoxDecoration(
                color: dark
                    ? Colors.black.withValues(alpha: 0.42)
                    : LuSurfacePalette.lightGlassTop.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.10)
                      : Colors.white.withValues(alpha: 0.38),
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1F141E32),
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  color: dark
                      ? const Color(0xFFEDEDEF)
                      : const Color(0xFF1B1B1F),
                ),
              ),
            ),
            const Spacer(),
            if (widget.embedded && widget.onImportServer != null) ...[
              FilledButton.icon(
                onPressed: widget.onImportServer,
                icon: const Icon(Icons.dns_rounded, size: 17),
                label: const Text('导入服务器'),
              ),
              const SizedBox(width: 8),
            ],
            LuIconBtn(
              icon: Icons.tune_rounded,
              tooltip: '模块排序与显隐',
              onTap: _showModuleEditor,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final configured = TmdbClient.instance.isConfigured;
    // 与 Emby 首页同版式：通栏 hero 大图轮播在最上，搜索 / 筛选 /
    // 轨道在 hero 下方一整页滚动。搜索或筛选时收起 hero 直接看网格。
    final showHero = configured && !_searching && !_filtering;
    return Scaffold(
      backgroundColor: LuColors.page(context),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          children: [
            if (showHero) _heroCarousel() else _head(onHero: false),
            if (widget.embedded)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Text(
                  '还没有导入服务器，先逛 TMDB。点任意影片会逐台搜你的服务器，库里有就能播。',
                  style: LuText.rowSub(context),
                ),
              ),
            if (!configured)
              TmdbSetupPrompt(
                onConfigured: () {
                  setState(() {
                    _moduleFutures.clear();
                  });
                  _bootstrap();
                },
              )
            else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                child: TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: _runSearch,
                  onChanged: (value) {
                    if (value.trim().isEmpty && _searching) _runSearch('');
                  },
                  decoration: InputDecoration(
                    hintText: '搜索电影 / 剧集',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    suffixIcon: _searching
                        ? IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _searchController.clear();
                              _runSearch('');
                            },
                          )
                        : null,
                    filled: true,
                    fillColor: LuColors.searchFill(context),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                  ),
                ),
              ),
              if (!_searching) _filterBar(),
              if (_searching)
                _grid(_searchFuture!, emptyText: '没有找到相关内容', inList: true)
              else if (_filtering)
                _grid(_filterFuture!, emptyText: '这个筛选下没有内容', inList: true)
              else
                ..._moduleSections(),
            ],
            SizedBox(height: (widget.embedded || widget.capsule) ? 120 : 32),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------- 筛选

  Widget _filterBar() {
    final genres = _filter.mediaType == TmdbMediaType.movie
        ? _movieGenres
        : _tvGenres;
    final years = [
      for (var y = DateTime.now().year; y >= DateTime.now().year - 9; y--) y,
    ];
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          // 横滑列表里分段控件必须给固定宽，否则内部 Expanded 无界。
          SizedBox(
            width: 148,
            child: LuAdaptiveSegmented(
              labels: const ['电影', '剧集'],
              selectedIndex: _filter.mediaType == TmdbMediaType.movie ? 0 : 1,
              height: 34,
              onSelect: (index) => _applyFilter(
                _filter.copyWith(
                  mediaType: index == 0
                      ? TmdbMediaType.movie
                      : TmdbMediaType.tv,
                  clearGenreId: true,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          for (final (code, label) in const [
            ('CN', '内地'),
            ('HK', '香港'),
            ('TW', '台湾'),
            ('US', '美国'),
            ('JP', '日本'),
            ('KR', '韩国'),
            ('GB', '英国'),
          ]) ...[
            LuAdaptiveChip(
              label: label,
              selected: _filter.originCountry == code,
              onTap: () => _applyFilter(
                _filter.originCountry == code
                    ? _filter.copyWith(clearOriginCountry: true)
                    : _filter.copyWith(originCountry: code),
              ),
            ),
            const SizedBox(width: 8),
          ],
          for (final genre in genres.take(12)) ...[
            LuAdaptiveChip(
              label: genre.name,
              selected: _filter.genreId == genre.id,
              onTap: () => _applyFilter(
                _filter.genreId == genre.id
                    ? _filter.copyWith(clearGenreId: true)
                    : _filter.copyWith(genreId: genre.id),
              ),
            ),
            const SizedBox(width: 8),
          ],
          for (final year in years) ...[
            LuAdaptiveChip(
              label: '$year',
              selected: _filter.year == year,
              onTap: () => _applyFilter(
                _filter.year == year
                    ? _filter.copyWith(clearYear: true)
                    : _filter.copyWith(year: year),
              ),
            ),
            const SizedBox(width: 8),
          ],
          for (final rating in const [7.0, 8.0, 8.5]) ...[
            LuAdaptiveChip(
              label: '$rating 分以上',
              selected: _filter.minRating == rating,
              onTap: () => _applyFilter(
                _filter.minRating == rating
                    ? _filter.copyWith(clearMinRating: true)
                    : _filter.copyWith(
                        minRating: rating,
                        sortBy: 'vote_average.desc',
                      ),
              ),
            ),
            const SizedBox(width: 8),
          ],
          if (_filtering)
            LuAdaptiveChip(
              label: '清除筛选',
              icon: Icons.close_rounded,
              onTap: () => _applyFilter(
                TmdbDiscoverFilter(mediaType: _filter.mediaType),
              ),
            ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------- 模块

  /// 海报轨道：热门电影 / 热门剧集 / 即将上映 / 高分佳作等模块
  /// （顺序与显隐走 DiscoverModulePrefs，与「重新认识 LU」同一份）。
  List<Widget> _moduleSections() {
    final visible = DiscoverModulePrefs.visibleOrder;
    if (visible.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            children: [
              Text('所有模块都被隐藏了', style: LuText.section(context)),
              const SizedBox(height: 8),
              Text('点右上角的调节按钮，把想看的模块打开。', style: LuText.rowSub(context)),
            ],
          ),
        ),
      ];
    }
    return [for (final module in visible) _moduleSection(module)];
  }

  Widget _moduleSection(String module) {
    final label = DiscoverModulePrefs.labels[module] ?? module;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
          child: Row(
            children: [
              Text(label, style: LuText.section(context)),
              const Spacer(),
              LuAdaptiveChip(
                label: '查看全部',
                icon: Icons.arrow_forward_rounded,
                onTap: () => _openModuleGrid(module, label),
              ),
              if (module == 'forYou' &&
                  LibraryMatcher.instance.topLibraryGenres.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '按你库里的 ${LibraryMatcher.instance.topLibraryGenres.take(3).join(' / ')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LuText.count(context),
                  ),
                ),
              ],
            ],
          ),
        ),
        FutureBuilder<List<TmdbItem>>(
          future: _moduleFuture(module),
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 196,
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return DiscoverInlineError(
                message: '$label 加载失败：${snapshot.error}',
                onRetry: () => setState(() => _moduleFutures.remove(module)),
              );
            }
            final items = snapshot.data ?? const <TmdbItem>[];
            if (items.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('暂时没有内容', style: LuText.rowSub(context)),
              );
            }
            return SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return TmdbPosterCard(
                    item: item,
                    inLibrary: LibraryMatcher.instance.isInLibrary(item),
                    onTap: () => _openDetail(item),
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }

  void _openModuleGrid(String module, String label) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: LuColors.page(context),
          appBar: AppBar(title: Text(label)),
          body: _grid(_moduleFuture(module), emptyText: '暂时没有内容'),
        ),
      ),
    );
  }

  /// 首页同款通栏 hero 大图轮播：今日趋势前 5，图片顶到状态栏、
  /// 底部渐隐进页面底色，标题 / 评分 / 年份 / 类型 / 简介压在渐隐
  /// 带上；库里有贴透明描边「已在库」、想看贴「想看」，不遮图。
  Widget _heroCarousel() {
    final double heroHeight = (MediaQuery.sizeOf(context).height * 0.59).clamp(
      440.0,
      560.0,
    );
    return FutureBuilder<List<TmdbItem>>(
      future: _moduleFuture('trending'),
      builder: (context, snapshot) {
        final items = (snapshot.data ?? const <TmdbItem>[])
            .where((i) => i.backdropUrl != null)
            .take(5)
            .toList();
        if (items.isEmpty) {
          if (snapshot.connectionState != ConnectionState.done) {
            // 加载中先占住 hero 高度，版式不塌、不跳。
            return SizedBox(
              height: heroHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0xFF3A5680), Color(0xFF7A5EA8)],
                      ),
                    ),
                  ),
                  const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: 0,
                    child: _head(onHero: true),
                  ),
                ],
              ),
            );
          }
          // 趋势拉不到就不占大图，退回普通页头，轨道照常显示错误/重试。
          return _head(onHero: false);
        }
        final genreNames = <int, String>{
          for (final g in [..._movieGenres, ..._tvGenres]) g.id: g.name,
        };
        return ValueListenableBuilder<int>(
          valueListenable: WatchlistStore.instance.revision,
          builder: (context, _, _) => RexBigViewCarousel(
            height: heroHeight,
            fadeColor: LuColors.page(context),
            topOverlay: _head(onHero: true),
            items: [
              for (final item in items)
                RexBigViewItem(
                  imageUrl: item.backdropUrl!,
                  title: item.title,
                  score: item.voteAverage != null && item.voteAverage! > 0
                      ? item.voteAverage!.toStringAsFixed(1)
                      : null,
                  year: item.year?.toString(),
                  badge: LibraryMatcher.instance.isInLibrary(item)
                      ? '已在库'
                      : WatchlistStore.instance.containsTmdb(item)
                      ? '想看'
                      : item.mediaType.label,
                  genres: item.genreIds
                      .map((id) => genreNames[id])
                      .whereType<String>()
                      .take(2)
                      .join(' / '),
                  desc: item.overview.trim().isEmpty
                      ? null
                      : item.overview.trim(),
                  onTap: () => _openDetail(item),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _grid(
    Future<List<TmdbItem>> future, {
    required String emptyText,
    bool inList = false,
  }) {
    return FutureBuilder<List<TmdbItem>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return inList
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              : const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          final error = Column(
            children: [
              const SizedBox(height: 24),
              DiscoverInlineError(
                message: '加载失败：${snapshot.error}',
                onRetry: () => setState(() {
                  if (_searching) {
                    _searchFuture = TmdbClient.instance.search(
                      _query,
                      forceRefresh: true,
                    );
                  } else {
                    _filterFuture = TmdbClient.instance.discover(
                      _filter,
                      forceRefresh: true,
                    );
                  }
                }),
              ),
            ],
          );
          return inList ? error : ListView(children: [error]);
        }
        final items = snapshot.data ?? const <TmdbItem>[];
        if (items.isEmpty) {
          final empty = Padding(
            padding: const EdgeInsets.all(32),
            child: Center(
              child: Text(emptyText, style: LuText.rowSub(context)),
            ),
          );
          return inList ? empty : ListView(children: [empty]);
        }
        return GridView.builder(
          shrinkWrap: inList,
          physics: inList ? const NeverScrollableScrollPhysics() : null,
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            inList ? 8 : ((widget.embedded || widget.capsule) ? 120 : 32),
          ),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 132,
            mainAxisSpacing: 18,
            crossAxisSpacing: 14,
            childAspectRatio: 104 / 196,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final item = items[index];
            return FittedBox(
              fit: BoxFit.contain,
              alignment: Alignment.topCenter,
              child: TmdbPosterCard(
                item: item,
                inLibrary: LibraryMatcher.instance.isInLibrary(item),
                onTap: () => _openDetail(item),
              ),
            );
          },
        );
      },
    );
  }

  // ---------------------------------------------------------- 模块编辑

  void _showModuleEditor() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final order = DiscoverModulePrefs.order;
            final hidden = DiscoverModulePrefs.hidden;
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('发现页模块', style: LuText.section(context)),
                    const SizedBox(height: 4),
                    Text(
                      '上下移动调整顺序，开关控制显隐，立即生效。',
                      style: LuText.rowSub(context),
                    ),
                    const SizedBox(height: 12),
                    for (var i = 0; i < order.length; i++)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          DiscoverModulePrefs.labels[order[i]] ?? order[i],
                        ),
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.arrow_upward_rounded),
                              tooltip: '上移',
                              onPressed: i == 0
                                  ? null
                                  : () async {
                                      final next = List.of(order);
                                      final moved = next.removeAt(i);
                                      next.insert(i - 1, moved);
                                      await DiscoverModulePrefs.saveOrder(next);
                                      setSheetState(() {});
                                    },
                            ),
                            IconButton(
                              icon: const Icon(Icons.arrow_downward_rounded),
                              tooltip: '下移',
                              onPressed: i == order.length - 1
                                  ? null
                                  : () async {
                                      final next = List.of(order);
                                      final moved = next.removeAt(i);
                                      next.insert(i + 1, moved);
                                      await DiscoverModulePrefs.saveOrder(next);
                                      setSheetState(() {});
                                    },
                            ),
                          ],
                        ),
                        trailing: LuAdaptiveSwitch(
                          value: !hidden.contains(order[i]),
                          onChanged: (value) async {
                            await DiscoverModulePrefs.setHidden(
                              order[i],
                              !value,
                            );
                            setSheetState(() {});
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

// ------------------------------------------------------------ 逐台检索

enum _LibrarySearchAction { openLibrary, openTmdbDetail, importServer }

class _LibrarySearchResult {
  const _LibrarySearchResult(
    this.action, {
    this.hit,
    this.searched = 0,
    this.failed = 0,
  });

  final _LibrarySearchAction action;
  final ({EmbyItem item, EmbyServer server})? hit;
  final int searched;
  final int failed;
}

enum _ServerSearchState { pending, searching, hit, miss, failed }

/// 点 TMDB 条目后的逐台检索弹层：每台服务器一行，状态实时更新
/// （待检索 → 检索中 → 已在库 / 没有 / 没连上）。全部搜完后：
/// 有命中给片源卡选源，没有给「媒体库里还没有这部作品」+ 想看。
/// B 版玻璃底、无白卡；关玻璃同布局实色雾面。
class _LibrarySearchSheet extends StatefulWidget {
  const _LibrarySearchSheet({required this.item, this.canImportServer = false});

  final TmdbItem item;
  final bool canImportServer;

  @override
  State<_LibrarySearchSheet> createState() => _LibrarySearchSheetState();
}

class _LibrarySearchSheetState extends State<_LibrarySearchSheet> {
  List<EmbyServer> _servers = const [];
  final Map<String, _ServerSearchState> _states = {};
  final List<({EmbyItem item, EmbyServer server})> _hits = [];
  bool _done = false;
  bool _cancelled = false;
  int _searched = 0;
  int _failed = 0;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _run() async {
    await EmbyService.instance.load();
    if (!mounted || _cancelled) return;
    final activeId = EmbyService.instance.activeServer?.id;
    // 激活服务器优先逐台搜，命中片源卡排前面、进详情不用切服。
    final ordered = [...EmbyService.instance.servers]
      ..sort((a, b) => (b.id == activeId ? 1 : 0) - (a.id == activeId ? 1 : 0));
    setState(() {
      _servers = ordered;
      for (final server in ordered) {
        _states[server.id] = _ServerSearchState.pending;
      }
    });
    final keywords = <String>{
      widget.item.title.trim(),
      if (widget.item.originalTitle.trim().isNotEmpty)
        widget.item.originalTitle.trim(),
    }..remove('');
    for (final server in ordered) {
      if (_cancelled || !mounted) return;
      setState(() => _states[server.id] = _ServerSearchState.searching);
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
        if (_cancelled || !mounted) return;
        _searched++;
        final hit = LibraryMatcher.instance.matchIn(found, widget.item);
        setState(() {
          if (hit != null) {
            _states[server.id] = _ServerSearchState.hit;
            _hits.add((item: hit, server: server));
          } else {
            _states[server.id] = _ServerSearchState.miss;
          }
        });
      } catch (_) {
        if (_cancelled || !mounted) return;
        _failed++;
        setState(() => _states[server.id] = _ServerSearchState.failed);
      }
    }
    if (mounted && !_cancelled) setState(() => _done = true);
  }

  Future<void> _toggleWatchlist() async {
    final added = await WatchlistStore.instance.toggleTmdb(widget.item);
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(added ? '已收进想看票根' : '已从想看票根移除')));
  }

  void _pop(
    _LibrarySearchAction action, {
    ({EmbyItem item, EmbyServer server})? hit,
  }) {
    Navigator.of(context).pop(
      _LibrarySearchResult(
        action,
        hit: hit,
        searched: _searched,
        failed: _failed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final inWatchlist = WatchlistStore.instance.containsTmdb(item);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: LuGlassCard(
          radius: 28,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.78,
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: LuColors.ink3(context).withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: LuColors.ink(context),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    !_done
                        ? '正在逐台检索你的 Emby 服务器…'
                        : _hits.isNotEmpty
                        ? '库里有这部，选一个片源打开'
                        : '媒体库里还没有这部作品',
                    style: LuText.rowSub(context),
                  ),
                  const SizedBox(height: 14),
                  if (_servers.isEmpty && _done)
                    Text(
                      '还没导入服务器，导入后点影片就能逐台搜库播放。',
                      style: LuText.rowSub(context),
                    )
                  else
                    for (final server in _servers)
                      _serverRow(server, _states[server.id]!),
                  if (_done && _hits.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    for (final hit in _hits) _sourceCard(hit),
                  ],
                  if (_done && _hits.isEmpty) ...[
                    if (_failed > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          '$_failed 台服务器没连上，可能在那台上。',
                          style: LuText.count(context),
                        ),
                      ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _toggleWatchlist,
                      icon: Icon(
                        inWatchlist
                            ? Icons.check_rounded
                            : Icons.confirmation_number_outlined,
                      ),
                      label: Text(inWatchlist ? '已在想看票根' : '收一张想看票'),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () =>
                                _pop(_LibrarySearchAction.openTmdbDetail),
                            child: const Text('看 TMDB 详情'),
                          ),
                        ),
                        if (widget.canImportServer) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  _pop(_LibrarySearchAction.importServer),
                              icon: const Icon(Icons.dns_rounded, size: 17),
                              label: const Text('导入服务器'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _serverRow(EmbyServer server, _ServerSearchState state) {
    final (icon, label, color) = switch (state) {
      _ServerSearchState.pending => (
        Icons.schedule_rounded,
        '待检索',
        LuColors.ink3(context),
      ),
      _ServerSearchState.searching => (
        Icons.search_rounded,
        '检索中…',
        LuColors.blue,
      ),
      _ServerSearchState.hit => (
        Icons.check_circle_rounded,
        '已在库',
        LuColors.green,
      ),
      _ServerSearchState.miss => (
        Icons.remove_circle_outline_rounded,
        '没有',
        LuColors.ink3(context),
      ),
      _ServerSearchState.failed => (
        Icons.cloud_off_outlined,
        '没连上',
        LuColors.red,
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          if (state == _ServerSearchState.searching)
            const SizedBox(
              width: 17,
              height: 17,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(icon, size: 17, color: color),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              server.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: LuColors.ink(context),
              ),
            ),
          ),
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  /// 片源卡：一台命中服务器一张，点开进该服务器的 Emby 详情。
  Widget _sourceCard(({EmbyItem item, EmbyServer server}) hit) {
    final meta = <String>[
      hit.item.isSeries ? '剧集' : '电影',
      if (hit.item.productionYear != null) '${hit.item.productionYear}',
      if (hit.item.communityRating != null && hit.item.communityRating! > 0)
        '${hit.item.communityRating!.toStringAsFixed(1)} 分',
      if ((hit.item.officialRating ?? '').isNotEmpty) hit.item.officialRating!,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LuGlassCard(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        onTap: () => _pop(_LibrarySearchAction.openLibrary, hit: hit),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: LuColors.green,
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.play_arrow_rounded,
                size: 20,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '片源 · ${hit.server.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: LuColors.ink(context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${hit.item.name} · $meta',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: LuText.count(context),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: LuColors.chev(context),
            ),
          ],
        ),
      ),
    );
  }
}
