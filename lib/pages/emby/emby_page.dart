import 'dart:async';

import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/discover/discover_page.dart';
import 'package:XL/pages/emby/emby_cloud_sheet.dart';
import 'package:XL/pages/emby/emby_favorites_page.dart';
import 'package:XL/pages/emby/emby_import_panel.dart';
import 'package:XL/pages/emby/emby_audio_engine.dart';
import 'package:XL/pages/emby/emby_media_dedicated.dart';
import 'package:XL/pages/emby/emby_media_pages.dart';
import 'package:XL/pages/emby/emby_qr_scan_page.dart';
import 'package:XL/pages/emby/emby_server_form_page.dart';
import 'package:XL/services/emby/lu_cloud_drive.dart';
import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_res_pane.dart';
import 'package:XL/pages/emby/emby_search_pane.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/pages/emby/emby_widgets.dart';
import 'package:XL/pages/emby/player/emby_player_args.dart';
import 'package:XL/services/emby/emby_auto_scrape.dart';
import 'package:XL/services/emby/emby_home_prefs.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/snapshot_cache.dart';
import 'package:XL/theme/rex_big_view.dart';

/// Emby 首页：底部二级导航「媒体库 / 资源库 / 我的」。
///
/// 按 `LU_3.9.19_预览.html` 落地：
/// - **媒体库**：通栏大图 + 服务器胶囊（页内下拉切换）+ 继续观看 +
///   我的媒体 + 每库一轨的海报滑轨 + 统计条；
/// - **资源库**：搜索条 + 两列渐变网格卡 + 添加来源 / 显示选项菜单；
/// - **我的**：Emby 服务器信息 + 资源模块 + 播放器设置（iOS 分组）。
///
/// 二级导航浮在底栏上方（不占内容高度），三个页签用 [IndexedStack] 保状态。
class EmbyPage extends StatefulWidget {
  const EmbyPage({super.key});

  @override
  State<EmbyPage> createState() => _EmbyPageState();
}

class _EmbyPageState extends State<EmbyPage> {
  int _pane = 0;
  Future<_HomeData>? _future;
  bool _opening = false;

  /// reload 序号：旧一轮加载回来不许写快照/触发刮削覆盖新一轮。
  int _loadSerial = 0;

  /// 顶栏要用的服务器。故意和 future 解耦：future 还在跑、或者已经失败，
  /// 顶栏也得显示当前是哪台服务器，否则用户不知道自己在连谁。
  EmbyServer? _server;

  /// Emby 首页离线快照：先画缓存再后台刷新，刷新失败留缓存 + 提示条。
  _HomeData? _cachedHome;
  DateTime? _cachedHomeAt;

  @override
  void initState() {
    super.initState();
    // `load()` 里没有真正的 await，同步读一次就能拿到已保存的服务器。
    unawaited(EmbyService.instance.load());
    _server = EmbyService.instance.activeServer;
    _readSnapshot();
    _future = _load();
    EmbyService.instance.revision.addListener(_onRevisionChanged);
  }

  /// 我的页签要显示的库数量（_load 拉到 libraries 后更新）。
  int _libCount = 0;

  @override
  void dispose() {
    EmbyService.instance.revision.removeListener(_onRevisionChanged);
    super.dispose();
  }

  void _onRevisionChanged() {
    if (!mounted) return;
    setState(() {
      _server = EmbyService.instance.activeServer;
      _readSnapshot();
      _future = _load();
    });
  }

  void _readSnapshot() {
    _cachedHome = null;
    _cachedHomeAt = null;
    final server = _server;
    if (server == null) return;
    final snap = SnapshotCache.read('embyHome.${server.id}');
    if (snap == null) return;
    final (savedAt, payload) = snap;
    if (payload is! Map) return;
    final map = Map<String, dynamic>.from(payload);
    final libraries = [
      for (final e in (map['libraries'] as List? ?? const []))
        if (embyLibraryFromSnapshot(e) case final lib?) lib,
    ];
    final countsRaw = map['counts'];
    _cachedHome = _HomeData(
      server: server,
      libraries: libraries,
      resume: embyListFromSnapshot(map['resume']),
      latest: embyListFromSnapshot(map['latest']),
      rails: [
        for (final r in (map['rails'] as List? ?? const []))
          if (r is Map && embyLibraryFromSnapshot(r['library']) != null)
            _LibRail(
              library: embyLibraryFromSnapshot(r['library'])!,
              items: embyListFromSnapshot(r['items']),
              count: (r['count'] as num?)?.toInt() ?? 0,
            ),
      ],
      availability: map['availability'] is Map
          ? LuMediaAvailability(
              live: (map['availability'] as Map)['live'] == true,
              music: (map['availability'] as Map)['music'] == true,
              radio: (map['availability'] as Map)['radio'] == true,
              audiobook: (map['availability'] as Map)['audiobook'] == true,
            )
          : LuMediaAvailability.detect(
              libraries: libraries,
              liveChannels: const [],
            ),
      counts: countsRaw is Map
          ? EmbyItemCounts(
              movies: (countsRaw['movies'] as num?)?.toInt() ?? 0,
              series: (countsRaw['series'] as num?)?.toInt() ?? 0,
              episodes: (countsRaw['episodes'] as num?)?.toInt() ?? 0,
            )
          : null,
    );
    _cachedHomeAt = savedAt;
    _libCount = libraries.length;
  }

  void _writeSnapshot(_HomeData data) {
    final server = data.server;
    if (server == null) return;
    SnapshotCache.write('embyHome.${server.id}', {
      'libraries': [for (final l in data.libraries) embyLibraryToSnapshot(l)],
      'resume': [for (final i in data.resume) embyItemToSnapshot(i)],
      'latest': [for (final i in data.latest) embyItemToSnapshot(i)],
      'rails': [
        for (final r in data.rails)
          {
            'library': embyLibraryToSnapshot(r.library),
            'items': [for (final i in r.items) embyItemToSnapshot(i)],
            'count': r.count,
          },
      ],
      'availability': {
        'live': data.availability.live,
        'music': data.availability.music,
        'radio': data.availability.radio,
        'audiobook': data.availability.audiobook,
      },
      'counts': data.counts == null
          ? null
          : {
              'movies': data.counts!.movies,
              'series': data.counts!.series,
              'episodes': data.counts!.episodes,
            },
    });
  }

  Future<_HomeData> _load() async {
    final serial = ++_loadSerial;
    final service = EmbyService.instance;
    await service.load();
    final server = service.activeServer;
    if (server == null) {
      return const _HomeData(
        server: null,
        libraries: [],
        resume: [],
        latest: [],
        rails: [],
      );
    }
    final client = service.clientFor(server);
    final libraries = await client.fetchLibraries(server.userId);
    if (mounted && serial == _loadSerial) {
      setState(() => _libCount = libraries.length);
    }

    // 这两块是「锦上添花」，服务器不支持或者超时都不该让整页变成错误态。
    var resume = <EmbyItem>[];
    var latest = <EmbyItem>[];
    EmbyItemCounts? counts;
    try {
      resume = await client.fetchResume(userId: server.userId);
    } catch (e) {
      KazumiLogger().w('Emby home: failed to load resume', error: e);
    }
    // 有声书 / 歌曲的续播是 Audio 类型，默认的 Video 续播捞不到。
    try {
      final audioResume = await client.fetchResume(
        userId: server.userId,
        limit: 6,
        mediaTypes: 'Audio',
      );
      final seen = {for (final item in resume) item.id};
      resume = [
        ...resume,
        for (final item in audioResume)
          if (!seen.contains(item.id)) item,
      ];
    } catch (e) {
      KazumiLogger().w('Emby home: failed to load audio resume', error: e);
    }
    // 直播频道：只有服务器真有直播库 / 频道时首页才出现直播区块。
    // 没开直播（无 Premiere / 无直播源）时接口回空，区块自然不显示。
    var liveChannels = <EmbyItem>[];
    try {
      liveChannels = await client.fetchLiveChannels(userId: server.userId);
    } catch (e) {
      KazumiLogger().w('Emby home: failed to load live channels', error: e);
    }
    // CollectionType is not reliable on every Emby-compatible server:
    // mixed libraries and newer audiobook albums can hide the resource
    // kind. Probe actual item types as well as library metadata.
    var probed = (live: false, music: false, audiobook: false);
    try {
      probed = await client.probeMediaKinds(userId: server.userId);
    } catch (e) {
      KazumiLogger().w('Emby home: media probe failed', error: e);
    }
    final availability = LuMediaAvailability.detect(
      libraries: libraries,
      liveChannels: liveChannels,
      probedLive: probed.live,
      probedMusic: probed.music,
      probedAudiobook: probed.audiobook,
    );
    try {
      latest = await client.fetchLatest(userId: server.userId);
    } catch (e) {
      KazumiLogger().w('Emby home: failed to load latest', error: e);
    }

    // 每个内容库一条海报滑轨（预览稿的「3.追番」「4.日番」就是这种轨）。
    // 音乐 / 书籍类库不进首页，最多取 4 条轨避免一次打太多请求。
    final rails = <_LibRail>[];
    final railLibs = libraries
        .where(
          (lib) =>
              !lib.isMusic &&
              !lib.isAudiobooks &&
              !lib.isBooks &&
              !lib.isPlaylists &&
              !lib.isLiveTv,
        )
        .take(4);
    final railFutures = <Future<_LibRail?>>[
      for (final lib in railLibs)
        () async {
          try {
            final items = await client.fetchLatest(
              userId: server.userId,
              parentId: lib.id,
              limit: 12,
            );
            var count = 0;
            try {
              count = await client.fetchLibraryCount(
                userId: server.userId,
                parentId: lib.id,
              );
            } catch (_) {}
            return _LibRail(library: lib, items: items, count: count);
          } catch (e) {
            KazumiLogger().w(
              'Emby home: failed to load rail ${lib.name}',
              error: e,
            );
            return null;
          }
        }(),
    ];
    rails.addAll((await Future.wait(railFutures)).whereType<_LibRail>());

    // 音乐 / 有声书库各一条最新滑轨（以前直接被过滤掉，首页看不见）。
    // 只在服务器有这类库且真有内容时才出现。
    final mediaRails = <_LibRail>[];
    final mediaLibs = libraries
        .where((lib) => lib.isMusic || lib.isAudiobooks || lib.isBooks)
        .take(3);
    final mediaFutures = <Future<_LibRail?>>[
      for (final lib in mediaLibs)
        () async {
          try {
            final items = await client.fetchLatest(
              userId: server.userId,
              parentId: lib.id,
              limit: 12,
              includeItemTypes: lib.isMusic
                  ? 'MusicAlbum,Audio'
                  : 'AudioBook,Book,MusicAlbum',
            );
            if (items.isEmpty) return null;
            var count = 0;
            try {
              count = await client.fetchLibraryCount(
                userId: server.userId,
                parentId: lib.id,
                includeItemTypes: lib.isMusic
                    ? 'MusicAlbum'
                    : 'AudioBook,Book,MusicAlbum',
              );
            } catch (_) {}
            return _LibRail(library: lib, items: items, count: count);
          } catch (e) {
            KazumiLogger().w(
              'Emby home: failed to load media rail ${lib.name}',
              error: e,
            );
            return null;
          }
        }(),
    ];
    mediaRails.addAll((await Future.wait(mediaFutures)).whereType<_LibRail>());
    // If the content exists but no typed library was returned, still show
    // it on the home page instead of only adding a capsule entry.
    if (availability.music && !libraries.any((lib) => lib.isMusic)) {
      try {
        final items = await client.fetchLatest(
          userId: server.userId,
          limit: 12,
          includeItemTypes: 'MusicAlbum,Audio',
        );
        final visible = items.where((item) => !item.isAudioBook).toList();
        if (visible.isNotEmpty) {
          mediaRails.add(
            _LibRail(
              library: const EmbyLibrary(
                id: 'lu-music',
                name: '音乐',
                collectionType: 'music',
              ),
              items: visible,
              count: visible.length,
            ),
          );
        }
      } catch (_) {}
    }
    if (availability.audiobook &&
        !libraries.any((lib) => lib.isAudiobooks || lib.isBooks)) {
      try {
        final books = await client.fetchAudiobooks(
          userId: server.userId,
          parentId: '',
          includeBooks: true,
        );
        if (books.isNotEmpty) {
          mediaRails.add(
            _LibRail(
              library: const EmbyLibrary(
                id: 'lu-audiobooks',
                name: '有声书',
                collectionType: 'audiobooks',
              ),
              items: books.take(12).toList(),
              count: books.length,
            ),
          );
        }
      } catch (_) {}
    }

    // 统计条：电影 / 节目 / 集数。拿不到就整条不显示。
    try {
      counts = await client.fetchItemCounts(userId: server.userId);
    } catch (e) {
      KazumiLogger().w('Emby home: failed to load counts', error: e);
    }

    // 多服统一：其他服务器的继续观看 + 最近入库并行拉，失败不挡首页。
    final crossRails = <_CrossRail>[];
    final others = service.servers.where((e) => e.id != server.id).take(3);
    await Future.wait([
      for (final other in others)
        () async {
          final c = service.clientFor(other);
          try {
            final r = await c.fetchResume(userId: other.userId, limit: 12);
            if (r.isNotEmpty) {
              crossRails.add(
                _CrossRail(
                  server: other,
                  title: '${other.name} · 继续观看',
                  items: r,
                ),
              );
            }
          } catch (_) {}
          try {
            final l = await c.fetchLatest(userId: other.userId, limit: 12);
            if (l.isNotEmpty) {
              crossRails.add(
                _CrossRail(
                  server: other,
                  title: '${other.name} · 最近入库',
                  items: l,
                ),
              );
            }
          } catch (_) {}
        }(),
    ]);

    final data = _HomeData(
      server: server,
      libraries: libraries,
      resume: resume,
      latest: latest,
      rails: rails,
      counts: counts,
      liveChannels: liveChannels,
      mediaRails: mediaRails,
      availability: availability,
      crossRails: crossRails,
    );
    if (serial != _loadSerial) return data;
    _writeSnapshot(data);
    // 自动刮削：首页数据里缺海报 / Logo / 简介的条目，后台让服务端
    // 补齐（管理员才触发、节流 + 每日去重都在 EmbyAutoScrape 里）。
    // 不 await，不挡首页；进度走 progress 提示条。
    unawaited(
      EmbyAutoScrape.instance.maybeRun(
        server: server,
        client: client,
        items: [...resume, ...latest, for (final rail in rails) ...rail.items],
      ),
    );
    return data;
  }

  Future<void> _openServers() async {
    await context.pushNamed('/emby/servers');
  }

  /// 导入服务器面板（恢复 Clara 设计的面板 UI）：选来源 → 对应表单/授权。
  Future<void> _importServer() async {
    final type = await showLuImportServerPanel(context);
    if (type == null || !mounted) return;
    if (type == 'scan') {
      final draft = await Navigator.of(context).push<QrServerDraft>(
        MaterialPageRoute(builder: (_) => const EmbyQrScanPage()),
      );
      if (draft == null || !mounted) return;
      await showEmbyServerSheet(
        context,
        type: draft.type,
        prefill: LuVaultServer(
          id: '',
          type: draft.type,
          name: draft.name,
          host: draft.host,
          path: draft.path,
          port: draft.port,
          https: draft.https,
          user: draft.user,
          password: draft.password,
        ),
      );
    } else if (LuCloudDrive.isCloudType(type)) {
      await showLuCloudSheet(context, type: type);
    } else {
      await showEmbyServerSheet(context, type: type);
    }
    if (mounted) _onRevisionChanged();
  }

  /// 搜索现在是 Emby 的第三个页签（见二级导航），不再另外开页面。
  Future<void> _openSearch() async {
    if (mounted) setState(() => _pane = 3);
  }

  void _openDetail(EmbyItem item) {
    context.pushNamed('/emby/detail', arguments: item);
  }

  void _openLibrary(EmbyLibrary library) {
    context.pushNamed('/emby/library', arguments: library);
  }

  /// 点资源库里的服务器卡片：切成这台服务器并跳到媒体库页签。
  ///
  /// 换服务器会触发 revision，`_onRevisionChanged` 自己会把媒体库刷一遍。
  Future<void> _switchServer(EmbyServer server) async {
    final current = EmbyService.instance.activeServer;
    if (current?.id == server.id) {
      setState(() => _pane = 0);
      return;
    }
    await EmbyService.instance.setActive(server.id);
    if (mounted) setState(() => _pane = 0);
  }

  void _pickPane(int index) {
    if (index == _pane) return;
    HapticFeedback.selectionClick();
    setState(() => _pane = index);
  }

  /// 从首页直接起播。
  ///
  /// 单集要先把整季拉下来，否则播放器里没有「下一集」；剧集本身不能直接播，
  /// 交给详情页让用户选。电影就是自己一条。
  Future<void> _play(EmbyItem item) async {
    // 防重入前置：连点不能在 await 专用页解析期间开出两个播放器。
    if (_opening) return;
    final server = EmbyService.instance.activeServer;
    if (server == null) return;
    _opening = true;
    try {
      // 直播 / 歌曲 / 有声书 / 专辑等走专用页，不进影视播放器。
      if (await openEmbyMediaItem(context, item, server: server)) {
        return; // finally 里统一刷新
      }
      if (!mounted) return;
      if (item.isSeries) {
        _openDetail(item);
        return;
      }
      final client = EmbyService.instance.clientFor(server);
      var episodes = <EmbyItem>[item];
      var index = 0;
      if (item.isEpisode && (item.seriesId?.isNotEmpty ?? false)) {
        try {
          final all = await client.fetchEpisodes(
            userId: server.userId,
            seriesId: item.seriesId!,
          );
          if (all.isNotEmpty) {
            episodes = all;
            final found = all.indexWhere((e) => e.id == item.id);
            index = found < 0 ? 0 : found;
          }
        } catch (e) {
          KazumiLogger().w(
            'Emby home: failed to load episodes for play',
            error: e,
          );
        }
      }
      if (!mounted) return;
      await context.pushNamed(
        '/emby/player',
        arguments: EmbyPlaybackLaunch(
          server: server,
          title: item.isEpisode
              ? (item.seriesName?.isNotEmpty == true
                    ? item.seriesName!
                    : item.name)
              : item.name,
          episodes: episodes,
          initialIndex: index,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _onRevisionChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LuColors.page(context),
      body: Stack(
        children: [
          // IndexedStack 保三个页签的状态：切走再回来不用重新拉数据，
          // 滚动位置也还在。空服务器时三个页签都给引导。
          IndexedStack(
            index: _pane,
            children: [
              _LibraryPane(
                future: _future,
                server: _server,
                cachedData: _cachedHome,
                cachedAt: _cachedHomeAt,
                onRetry: _onRevisionChanged,
                onSwitchServer: _openServers,
                onImportServer: _importServer,
                onPlay: _play,
                onOpenDetail: _openDetail,
                onOpenLibrary: _openLibrary,
                onOpenSearch: _openSearch,
                onPickPane: _pickPane,
              ),
              const DiscoverPage(capsule: true),
              EmbyResourcePane(
                onSwitchServer: _switchServer,
                onEditServer: _openServers,
                onOpenLibrary: () => setState(() => _pane = 0),
              ),
              EmbySearchPane(
                onOpenDetail: _openDetail,
                onPlay: (item) => _play(item),
              ),
              EmbyMinePane(libraryCount: _libCount),
            ],
          ),
          // 二级导航：浮在底栏上方，不占内容高度。
          //
          // 基准必须用 `MediaQuery.padding.bottom`，不能再调
          // `immersiveTabBarInset()`。原因在外壳：`menu.dart` 的 Scaffold 是
          // `extendBody: true`，Flutter 会在 `_BodyBuilder` 里把底栏高度注入
          // body 的 MediaQuery——
          //   padding.bottom = max(系统安全区, bottomWidgetsHeight)
          // 也就是说 body 里量到的 padding.bottom **就是底栏上沿离屏幕底的
          // 距离**，body 本身是伸到屏幕底的。
          //
          // 之前两次都错在这一步：
          //   · `inset + 1`：immersiveTabBarInset 自己又加 62+6，底栏高度被算
          //     了两遍，整条浮到半空（截图量出来 68dp 正好是 62+6）；
          //   · `bottom: 2`：矫枉过正，整条沉到屏幕底，跟底栏完全重合、看不见。
          //
          // 现在 = 底栏上沿 + 6 的缝，落在「继续观看」下面那条空带上。
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.paddingOf(context).bottom + 48,
            child: const LuMiniPlayer(),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.paddingOf(context).bottom + 6,
            child: Center(
              child: _EmbySubDock(
                index: _pane,
                onChanged: _pickPane,
                onManage: _importServer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 二级导航胶囊（恢复 Clara 设计的胶囊界面）：首页 / 发现 / 资源库 /
/// 搜索 / 设置 / 管理。发现是 TMDB，在首页内按首页版式排。满圆角胶囊 + 滑动透镜指示器；前四项切页签，
/// 「管理」打开导入服务器面板（不占页签）。玻璃开带高光渐变 +
/// 背景模糊，关是优化实色雾面/石墨，版式不变。
class _EmbySubDock extends StatelessWidget {
  const _EmbySubDock({
    required this.index,
    required this.onChanged,
    required this.onManage,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final VoidCallback onManage;

  static const _items = <(IconData, String)>[
    (Icons.home_rounded, '首页'),
    (Icons.explore_rounded, '发现'),
    (Icons.dns_rounded, '资源库'),
    (Icons.search_rounded, '搜索'),
    (Icons.settings_rounded, '设置'),
    (Icons.tune_rounded, '管理'),
  ];

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final double maxWidth = MediaQuery.sizeOf(context).width - 24;
    final double itemWidth = (maxWidth - 6) / _items.length > 66
        ? 66
        : (maxWidth - 6) / _items.length;

    return LuGlassBuilder(
      builder: (context, glass) {
        final Widget dock = Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: glass.enabled
                ? (dark
                      ? Colors.black.withValues(alpha: 0.42)
                      : LuSurfacePalette.lightGlassTop.withValues(alpha: 0.72))
                : LuColors.card(context),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: dark
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.white.withValues(alpha: glass.enabled ? 0.38 : 0.28),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.32 : 0.10),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: SizedBox(
            width: itemWidth * _items.length,
            height: 34,
            child: Stack(
              children: [
                // 滑动透镜指示器
                AnimatedPositioned(
                  duration: Duration(milliseconds: reduce ? 0 : 420),
                  curve: const Cubic(0.34, 1.42, 0.44, 1.0),
                  left: itemWidth * index,
                  top: 0,
                  bottom: 0,
                  width: itemWidth,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: glass.enabled
                          ? LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: dark
                                  ? [
                                      Colors.white.withValues(alpha: 0.30),
                                      Colors.white.withValues(alpha: 0.14),
                                    ]
                                  : [
                                      LuSurfacePalette.lightGlassTop.withValues(
                                        alpha: 0.92,
                                      ),
                                      const Color(
                                        0xFFBFD4EE,
                                      ).withValues(alpha: 0.82),
                                    ],
                            )
                          : null,
                      color: glass.enabled ? null : LuColors.subCap(context),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: dark
                            ? Colors.white.withValues(alpha: 0.18)
                            : Colors.white.withValues(alpha: 0.38),
                        width: 0.6,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: dark ? 0.35 : 0.12,
                          ),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    for (var i = 0; i < _items.length; i++)
                      SizedBox(
                        width: itemWidth,
                        child: _SubDockButton(
                          icon: _items[i].$1,
                          label: _items[i].$2,
                          selected: i == index,
                          onTap: () => i == _items.length - 1
                              ? onManage()
                              : onChanged(i),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
        if (!glass.enabled) return dock;
        return ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: dock,
          ),
        );
      },
    );
  }
}

class _SubDockButton extends StatelessWidget {
  const _SubDockButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color ink = selected
        ? LuColors.subInk(context)
        : const Color(0xFF6C6C72);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: selected ? 1.12 : 1,
                  duration: const Duration(milliseconds: 300),
                  curve: const Cubic(0.34, 1.42, 0.44, 1.0),
                  child: Icon(icon, size: 13, color: ink),
                ),
                const SizedBox(width: 4),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 220),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: ink,
                  ),
                  child: Text(label),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 无主题依赖的按压缩放包装（预览稿的按下反馈很轻，只要一点透明度）。
class PressableInk extends StatelessWidget {
  const PressableInk({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: child,
      ),
    );
  }
}

class _HomeData {
  const _HomeData({
    required this.server,
    required this.libraries,
    required this.resume,
    required this.latest,
    this.rails = const [],
    this.counts,
    this.liveChannels = const [],
    this.mediaRails = const [],
    this.availability = const LuMediaAvailability(),
    this.crossRails = const [],
  });

  final EmbyServer? server;
  final List<EmbyLibrary> libraries;
  final List<EmbyItem> resume;
  final List<EmbyItem> latest;
  final List<_LibRail> rails;
  final EmbyItemCounts? counts;

  /// 直播频道（服务器没开直播时为空，首页不显示直播区块）。
  final List<EmbyItem> liveChannels;

  /// 音乐 / 有声书库的最新滑轨。
  final List<_LibRail> mediaRails;
  final LuMediaAvailability availability;

  /// 其他服务器的继续观看/最近入库（多服统一浏览，Plezy 式）。
  final List<_CrossRail> crossRails;
}

class _CrossRail {
  const _CrossRail({
    required this.server,
    required this.title,
    required this.items,
  });
  final EmbyServer server;
  final String title;
  final List<EmbyItem> items;
}

/// 每个内容库一条滑轨的数据。
class _LibRail {
  const _LibRail({
    required this.library,
    required this.items,
    required this.count,
  });

  final EmbyLibrary library;
  final List<EmbyItem> items;
  final int count;
}

/// 媒体库页签。
class _LibraryPane extends StatelessWidget {
  const _LibraryPane({
    required this.future,
    required this.server,
    this.cachedData,
    this.cachedAt,
    required this.onRetry,
    required this.onSwitchServer,
    required this.onImportServer,
    required this.onPlay,
    required this.onOpenDetail,
    required this.onOpenLibrary,
    required this.onOpenSearch,
    required this.onPickPane,
  });

  final Future<_HomeData>? future;
  final EmbyServer? server;
  final _HomeData? cachedData;
  final DateTime? cachedAt;
  final VoidCallback onRetry;
  final VoidCallback onSwitchServer;
  final VoidCallback onImportServer;
  final ValueChanged<EmbyItem> onPlay;
  final ValueChanged<EmbyItem> onOpenDetail;
  final ValueChanged<EmbyLibrary> onOpenLibrary;
  final VoidCallback onOpenSearch;
  final ValueChanged<int> onPickPane;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: EmbyFutureView<_HomeData>(
        future: future!,
        cachedData: cachedData,
        cachedAt: cachedAt,
        onRetry: onRetry,
        onSwitchServer: onSwitchServer,
        builder: (context, data) {
          if (data.server == null) {
            // 还没导入/加载服务器：TMDB 就是首页，点影片直接搜服务器；
            // 导入入口在 TMDB 标题区与二级导航胶囊「管理」里。
            return DiscoverPage(embedded: true, onImportServer: onImportServer);
          }
          return _HomeBody(
            data: data,
            onPlay: onPlay,
            onOpenDetail: onOpenDetail,
            onOpenLibrary: onOpenLibrary,
            onRetry: onRetry,
            onOpenServers: onSwitchServer,
            onOpenSearch: onOpenSearch,
            onPickPane: onPickPane,
          );
        },
      ),
    );
  }
}

class _HomeBody extends StatelessWidget {
  const _HomeBody({
    required this.data,
    required this.onPlay,
    required this.onOpenDetail,
    required this.onOpenLibrary,
    required this.onRetry,
    required this.onOpenServers,
    required this.onOpenSearch,
    required this.onPickPane,
  });

  final _HomeData data;
  final ValueChanged<EmbyItem> onPlay;
  final ValueChanged<EmbyItem> onOpenDetail;
  final ValueChanged<EmbyLibrary> onOpenLibrary;
  final VoidCallback onRetry;
  final VoidCallback onOpenServers;
  final VoidCallback onOpenSearch;
  final ValueChanged<int> onPickPane;

  @override
  Widget build(BuildContext context) {
    final server = data.server!;
    final bool desktop = embyIsDesktop(context);

    final heroItems = _heroItems();
    final double heroHeight = desktop
        ? 380
        : (MediaQuery.sizeOf(context).height * 0.59).clamp(440.0, 560.0);

    return RefreshIndicator(
      onRefresh: () async => onRetry(),
      child: CustomScrollView(
        slivers: [
          // 通栏大图：图片顶到状态栏底下，服务器胶囊浮在左上、爱心在右上。
          SliverToBoxAdapter(
            child: RexBigViewCarousel(
              items: heroItems,
              fadeColor: LuColors.page(context),
              height: heroHeight,
              emptyBuilder: _EmptyHero(onOpenServers: onOpenServers),
              topOverlay: SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    embyPagePadding(context) - 6,
                    10,
                    embyPagePadding(context),
                    0,
                  ),
                  child: Row(
                    children: [
                      _ServerChipWithDrop(
                        server: server,
                        onManage: onOpenServers,
                        onPickPane: onPickPane,
                      ),
                      const Spacer(),
                      // 爱心是真入口：打开服务端收藏列表，不再假 toast。
                      _HeartButton(
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const EmbyFavoritesPage(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // 资源胶囊：服务器检索到直播/音乐/电台/有声才出现对应入口；
          // 普通影视服务器整条不渲染，只显示首页。
          SliverToBoxAdapter(
            child: LuMediaCapsule(
              server: server,
              availability: data.availability,
              liveChannels: data.liveChannels,
            ),
          ),
          // 自动刮削进度：一条不打扰的小提示，跑完自己消失。
          SliverToBoxAdapter(
            child: ValueListenableBuilder<EmbyScrapeProgress?>(
              valueListenable: EmbyAutoScrape.instance.progress,
              builder: (context, progress, _) {
                if (progress == null) return const SizedBox.shrink();
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    embyPagePadding(context),
                    10,
                    embyPagePadding(context),
                    0,
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '正在补全海报与简介… ${progress.done}/${progress.total}',
                        style: TextStyle(
                          color: LuColors.ink3(context),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          if (data.resume.isNotEmpty && EmbyHomePrefs.visible('resume')) ...[
            LuSliverHead(
              title: '继续观看',
              count: '${data.resume.length}',
              onMore: () {},
            ),
            SliverToBoxAdapter(
              child: _ResumeRail(data: data, onPlay: onPlay),
            ),
          ],
          for (final rail
              in EmbyHomePrefs.visible('cross')
                  ? data.crossRails
                  : const <_CrossRail>[]) ...[
            LuSliverHead(title: rail.title, count: '${rail.items.length}'),
            SliverToBoxAdapter(
              child: _PosterRail(
                server: rail.server,
                items: rail.items,
                onTap: (item) async {
                  await EmbyService.instance.setActive(rail.server.id);
                  if (item.isSeries || item.isMovie) {
                    onOpenDetail(item);
                  } else {
                    onPlay(item);
                  }
                },
              ),
            ),
          ],
          LuSliverHead(
            title: '我的媒体',
            count: '${data.libraries.length}',
            onMore: () {},
          ),
          SliverToBoxAdapter(
            child: _MediaFolderRail(data: data, onOpen: onOpenLibrary),
          ),
          for (final rail
              in EmbyHomePrefs.visible('libraries')
                  ? data.rails
                  : const <_LibRail>[]) ...[
            LuSliverHead(
              title: rail.library.name,
              count: rail.count > 0 ? _formatCount(rail.count) : null,
              onMore: () => onOpenLibrary(rail.library),
            ),
            SliverToBoxAdapter(
              child: _PosterRail(
                server: server,
                items: rail.items,
                onTap: (item) => (item.isSeries || item.isMovie)
                    ? onOpenDetail(item)
                    : onPlay(item),
              ),
            ),
          ],
          if (data.liveChannels.isNotEmpty &&
              EmbyHomePrefs.visible('live')) ...[
            LuSliverHead(
              title: '直播',
              count: '${data.liveChannels.length}',
              onMore: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => LuLivePage(
                    server: server,
                    initialChannels: data.liveChannels,
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: _LiveRail(server: server, channels: data.liveChannels),
            ),
          ],
          for (final rail
              in EmbyHomePrefs.visible('media')
                  ? data.mediaRails
                  : const <_LibRail>[]) ...[
            LuSliverHead(
              title: rail.library.name,
              count: rail.count > 0 ? _formatCount(rail.count) : null,
              // 合成库（lu-music/lu-audiobooks）没有真实库 id，
              // 「更多」走专用页，不能拿假 id 去开媒体库页。
              onMore: () {
                if (rail.library.id == 'lu-music') {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LuMusicPage(server: server),
                    ),
                  );
                } else if (rail.library.id == 'lu-audiobooks') {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => LuAudiobookShelfPage(server: server),
                    ),
                  );
                } else {
                  onOpenLibrary(rail.library);
                }
              },
            ),
            SliverToBoxAdapter(
              child: _PosterRail(
                server: server,
                items: rail.items,
                onTap: (item) => onPlay(item),
              ),
            ),
          ],
          if (data.counts != null)
            SliverToBoxAdapter(child: _StatsRow(counts: data.counts!)),
          const SliverPadding(
            padding: EdgeInsets.only(bottom: luSubDockClearance),
          ),
        ],
      ),
    );
  }

  /// 大视图轮播数据：正在看的优先，再补最近入库，最多 5 条。
  List<RexBigViewItem> _heroItems() {
    final server = data.server!;
    final heroes = <EmbyItem>[];
    for (final item in data.resume) {
      if (item.isInProgress) heroes.add(item);
      if (heroes.length >= 5) break;
    }
    for (final item in data.latest) {
      if (heroes.length >= 5) break;
      if (!heroes.any((h) => h.id == item.id)) heroes.add(item);
    }
    if (heroes.isEmpty) {
      heroes.addAll(data.resume.take(2));
    }
    return [
      for (final item in heroes)
        RexBigViewItem(
          imageUrl: item.backdropImageTag != null
              ? embyBackdropUrl(
                  serverUrl: server.url,
                  itemId: item.id,
                  accessToken: server.accessToken,
                  tag: item.backdropImageTag,
                )
              : embyImageUrl(
                  serverUrl: server.url,
                  itemId: item.id,
                  accessToken: server.accessToken,
                  maxHeight: 900,
                  tag: item.primaryImageTag,
                ),
          headers: embyAuthHeaders(server),
          title: item.name,
          logoUrl: item.hasLogo
              ? embyLogoUrl(
                  serverUrl: server.url,
                  itemId: item.logoItemId,
                  accessToken: server.accessToken,
                  tag: item.effectiveLogoTag,
                )
              : null,
          score: item.communityRating?.toStringAsFixed(1),
          year: item.productionYear?.toString(),
          badge: (item.officialRating ?? '').isEmpty
              ? null
              : item.officialRating,
          genres: item.genres.isEmpty ? null : item.genres.take(2).join(' / '),
          desc: (item.overview ?? '').trim().isEmpty
              ? null
              : item.overview!.trim(),
          onTap: () =>
              item.isEpisode ||
                  item.isAudioPlayable ||
                  item.isLiveChannel ||
                  item.isAudioContainer
              ? onPlay(item)
              : onOpenDetail(item),
        ),
    ];
  }
}

/// 千分位格式化：15941 → 15,941（预览稿统计条样式）。
String _formatCount(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    buf.write(s[i]);
    final left = s.length - 1 - i;
    if (left > 0 && left % 3 == 0) buf.write(',');
  }
  return buf.toString();
}

/// `.sect` 区块标题的 Sliver 版。
class LuSliverHead extends SliverToBoxAdapter {
  LuSliverHead({
    super.key,
    required String title,
    String? count,
    VoidCallback? onMore,
  }) : super(
         child: LuSectionHead(title, count: count, onMore: onMore),
       );
}

/// 服务器胶囊 + 页内下拉：切换服务器 + 管理服务器入口（恢复）。
class _ServerChipWithDrop extends StatefulWidget {
  const _ServerChipWithDrop({
    required this.server,
    required this.onManage,
    required this.onPickPane,
  });

  final EmbyServer server;
  final VoidCallback onManage;
  final ValueChanged<int> onPickPane;

  @override
  State<_ServerChipWithDrop> createState() => _ServerChipWithDropState();
}

class _ServerChipWithDropState extends State<_ServerChipWithDrop> {
  final GlobalKey _chipKey = GlobalKey();

  Future<void> _openDrop() async {
    final box = _chipKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
    final service = EmbyService.instance;
    final servers = service.servers;
    final active = service.activeServer;

    await showLuMenu<Object>(
      context: context,
      minWidth: 250,
      position: RelativeRect.fromLTRB(
        origin.dx,
        origin.dy + box.size.height + 6,
        (overlay.size.width - origin.dx - 250).clamp(0.0, overlay.size.width),
        0,
      ),
      items: [
        for (final server in servers)
          LuMenuItem(
            server.name,
            checked: server.id == active?.id,
            onTap: () async {
              if (server.id == active?.id) return;
              await EmbyService.instance.setActive(server.id);
            },
          ),
        const LuMenuItem.divider(),
        LuMenuItem(
          '首页',
          icon: Icons.home_rounded,
          onTap: () => widget.onPickPane(0),
        ),
        LuMenuItem(
          '发现',
          icon: Icons.explore_rounded,
          onTap: () => widget.onPickPane(1),
        ),
        LuMenuItem(
          '资源库',
          icon: Icons.dns_rounded,
          onTap: () => widget.onPickPane(2),
        ),
        LuMenuItem(
          '搜索',
          icon: Icons.search_rounded,
          onTap: () => widget.onPickPane(3),
        ),
        LuMenuItem(
          '设置',
          icon: Icons.settings_rounded,
          onTap: () => widget.onPickPane(4),
        ),
        const LuMenuItem.divider(),
        LuMenuItem('管理服务器…', icon: Icons.tune_rounded, onTap: widget.onManage),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    return GestureDetector(
      key: _chipKey,
      onTap: _openDrop,
      child: Container(
        height: 34,
        padding: const EdgeInsets.fromLTRB(9, 0, 12, 0),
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
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 预览稿 chip2 的图标：绿色圆角方块 + 白色播放三角。
            Container(
              width: 19,
              height: 19,
              decoration: BoxDecoration(
                color: LuColors.green,
                borderRadius: BorderRadius.circular(6),
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.play_arrow_rounded,
                size: 15,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 7),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Text(
                widget.server.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.2,
                  color: dark
                      ? const Color(0xFFEDEDEF)
                      : const Color(0xFF1B1B1F),
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.expand_more_rounded,
              size: 14,
              color: dark ? const Color(0xFF9A9AA2) : const Color(0xFF5A5A60),
            ),
          ],
        ),
      ),
    );
  }
}

/// `.heartbtn`：38x38 白玻璃圆钮 + 红心。
class _HeartButton extends StatelessWidget {
  const _HeartButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: dark
              ? Colors.black.withValues(alpha: 0.42)
              : LuSurfacePalette.lightGlassTop.withValues(alpha: 0.78),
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
        child: const Icon(
          Icons.favorite_rounded,
          size: 19,
          color: LuColors.red,
        ),
      ),
    );
  }
}

/// 继续观看横滑：预览稿 `.resumecard`，一屏两张（58% 宽）、时间码贴右下。
class _ResumeRail extends StatelessWidget {
  const _ResumeRail({required this.data, required this.onPlay});

  final _HomeData data;
  final ValueChanged<EmbyItem> onPlay;

  @override
  Widget build(BuildContext context) {
    final server = data.server!;
    final double cardWidth = embyIsDesktop(context)
        ? 300
        : MediaQuery.sizeOf(context).width * 0.58;
    return SizedBox(
      height: cardWidth * 9 / 16 + 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: data.resume.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final item = data.resume[index];
          final hasOwnImage = (item.primaryImageTag ?? '').isNotEmpty;
          final seriesId = item.seriesId;
          final imageUrl = embyImageUrl(
            serverUrl: server.url,
            itemId: !hasOwnImage && seriesId != null && seriesId.isNotEmpty
                ? seriesId
                : item.id,
            accessToken: server.accessToken,
            maxHeight: 420,
            tag: hasOwnImage ? item.primaryImageTag : null,
          );
          return SizedBox(
            width: cardWidth,
            child: EmbyResumeCard(
              imageUrl: imageUrl,
              headers: embyAuthHeaders(server),
              title: item.isEpisode
                  ? (item.seriesName?.isNotEmpty == true
                        ? item.seriesName!
                        : item.name)
                  : item.name,
              subtitle: item.isEpisode
                  ? item.cardSubtitle
                  : item.isAudioBook
                  ? '继续听'
                  : item.isSong
                  ? '继续播放'
                  : '继续观看',
              timeLabel: _timeLabel(item),
              progress: item.watchedRatio,
              onTap: () => onPlay(item),
            ),
          );
        },
      ),
    );
  }

  String _timeLabel(EmbyItem item) {
    final total = item.runTime;
    if (total == null) return '继续播放';
    final watched = Duration(
      microseconds: (item.playbackPositionTicks ?? 0) ~/ 10,
    );
    String fmt(Duration d) {
      final m = d.inMinutes.clamp(0, 999);
      final s = d.inSeconds % 60;
      return '$m:${s.toString().padLeft(2, '0')}';
    }

    return '▶ ${fmt(watched)} / ${fmt(total)}';
  }
}

/// 我的媒体横滑：预览稿 `.mediacard`，47% 宽、文字压图正中。
class _MediaFolderRail extends StatelessWidget {
  const _MediaFolderRail({required this.data, required this.onOpen});

  final _HomeData data;
  final ValueChanged<EmbyLibrary> onOpen;

  static const _tones = <Color>[
    Color(0xFF5C6E82),
    Color(0xFF6E5C50),
    Color(0xFF4C5E6E),
    Color(0xFF56645C),
    Color(0xFF6E5C6E),
  ];

  @override
  Widget build(BuildContext context) {
    final server = data.server!;
    final double cardWidth = embyIsDesktop(context)
        ? 260
        : MediaQuery.sizeOf(context).width * 0.47;
    return SizedBox(
      height: cardWidth * 9 / 16 + 34,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: data.libraries.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final library = data.libraries[index];
          final hasImage = (library.imageTag ?? '').isNotEmpty;
          return SizedBox(
            width: cardWidth,
            child: EmbyFolderCard(
              name: library.name,
              imageUrl: hasImage
                  ? embyImageUrl(
                      serverUrl: server.url,
                      itemId: library.id,
                      accessToken: server.accessToken,
                      maxHeight: 420,
                      tag: library.imageTag,
                    )
                  : '',
              headers: embyAuthHeaders(server),
              fallbackColor: _tones[index % _tones.length],
              icon: _libraryIcon(library.collectionType),
              onTap: () => onOpen(library),
            ),
          );
        },
      ),
    );
  }

  IconData _libraryIcon(String type) {
    switch (type) {
      case 'movies':
        return Icons.movie_outlined;
      case 'tvshows':
        return Icons.live_tv_outlined;
      case 'music':
        return Icons.music_note_outlined;
      case 'livetv':
        return Icons.live_tv_outlined;
      case 'audiobooks':
        return Icons.headphones_outlined;
      case 'books':
        return Icons.menu_book_outlined;
      case 'playlists':
        return Icons.queue_music_outlined;
      case 'boxsets':
        return Icons.collections_bookmark_outlined;
      default:
        return Icons.folder_outlined;
    }
  }
}

/// 每库一条的海报滑轨。
class _PosterRail extends StatelessWidget {
  const _PosterRail({
    required this.server,
    required this.items,
    required this.onTap,
  });

  final EmbyServer server;
  final List<EmbyItem> items;
  final ValueChanged<EmbyItem> onTap;

  @override
  Widget build(BuildContext context) {
    return EmbyRail(
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final count = item.childCount ?? 0;
        return EmbyPosterTile(
          item: item,
          imageUrl: embyImageUrl(
            serverUrl: server.url,
            itemId: item.id,
            accessToken: server.accessToken,
            maxHeight: 480,
            tag: item.primaryImageTag,
          ),
          headers: embyAuthHeaders(server),
          // 预览稿海报右上角是集数徽标、右下角是评分。
          countBadge: item.isSeries && count > 0 ? _formatCount(count) : null,
          score: item.communityRating?.toStringAsFixed(1),
          onTap: () => onTap(item),
        );
      },
    );
  }
}

/// 首页直播横滑：台标 + 频道名 + 当前节目，点开直接播。
class _LiveRail extends StatelessWidget {
  const _LiveRail({required this.server, required this.channels});

  final EmbyServer server;
  final List<EmbyItem> channels;

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    return SizedBox(
      height: 118,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: channels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final channel = channels[index];
          final program = channel.currentProgram;
          return SizedBox(
            width: 150,
            child: GestureDetector(
              onTap: () => playLiveChannel(context, server, channel),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: LuColors.card(context),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: dark
                      ? null
                      : const [
                          BoxShadow(color: Color(0x0D000000), blurRadius: 3),
                        ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 44,
                            height: 32,
                            child: EmbyImage(
                              url: embyImageUrl(
                                serverUrl: server.url,
                                itemId: channel.id,
                                accessToken: server.accessToken,
                                maxHeight: 160,
                                tag: channel.primaryImageTag,
                              ),
                              headers: embyAuthHeaders(server),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.live_tv_rounded,
                          size: 15,
                          color: Color(0xFFFF3B30),
                        ),
                        const SizedBox(width: 3),
                        const Text(
                          'LIVE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFFF3B30),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      channel.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      program == null || program.name.isEmpty
                          ? '直播频道'
                          : program.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: dark
                            ? Colors.white.withValues(alpha: 0.5)
                            : const Color(0xFF8A8A90),
                      ),
                    ),
                    if (program != null && program.progress > 0) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: program.progress,
                          minHeight: 3,
                          backgroundColor: dark
                              ? Colors.white12
                              : LuColors.cardRaised(context),
                          color: const Color(0xFFFF3B30),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 统计条：电影 / 节目 / 集数三张等宽卡。
class _StatsRow extends StatelessWidget {
  const _StatsRow({required this.counts});

  final EmbyItemCounts counts;

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    final cardColor = LuColors.card(context);
    Widget stat(int n, String label, Color color) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 8),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(18),
            boxShadow: dark
                ? null
                : const [BoxShadow(color: Color(0x0D000000), blurRadius: 3)],
          ),
          child: Column(
            children: [
              Text(
                n > 0 ? _formatCount(n) : '—',
                style: LuText.statNum.copyWith(color: color),
              ),
              const SizedBox(height: 2),
              Text(label, style: LuText.statLabel(context)),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
      child: Row(
        children: [
          stat(counts.movies, '电影', const Color(0xFFFF3B30)),
          const SizedBox(width: 11),
          stat(counts.series, '节目', const Color(0xFF3E7BFA)),
          const SizedBox(width: 11),
          stat(counts.episodes, '集数', LuColors.green),
        ],
      ),
    );
  }
}

/// 大图为空时的占位：保持高度，给出一句引导。
class _EmptyHero extends StatelessWidget {
  const _EmptyHero({required this.onOpenServers});

  final VoidCallback onOpenServers;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: LuColors.searchFill(context),
      child: Center(
        child: Text(
          '还没有正在看和最近入库的内容',
          style: TextStyle(fontSize: 13, color: LuColors.ink3(context)),
        ),
      ),
    );
  }
}
