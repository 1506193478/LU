import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:XL/bean/dialog/dialog.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/emby/emby_badges.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/theme/rex_design.dart';
import 'package:XL/pages/emby/emby_widgets.dart';
import 'package:XL/pages/emby/emby_source_cards.dart';
import 'package:XL/pages/emby/player/emby_player_args.dart';
import 'package:XL/pages/history/history_controller.dart';
import 'package:XL/services/emby/emby_playback_builder.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/discover/watchlist_store.dart';

/// 剧集 / 电影详情 —— 对齐 3.9.20 预览稿（视频 ca688619）。
///
/// 版式（对齐参考截图）：顶部沉浸式通栏背景图、底部渐隐进页面底色；
/// 标题优先用服务端 Logo 图（透明底片名字体），没有才退回大字排版；
/// 下面 ★评分行 / meta 行（时长 · 日期）+ 媒体徽标（4K / HDR / 码率 /
/// 大小…）/ 白底播放大胶囊（续播时带剩余时间）/ 动作行
/// （已看·收藏·预告·音频·评论）/ 简介；季下拉 + 集号圆点 + 横版
/// 剧照集卡横滑（E02·标题 + 简介 + 徽标）；最后演职员、类似作品和
/// 当前集媒体信息。竖屏居中、横屏左对齐。
/// 数据：列表条目先画，详情接口（People / MediaSources / Logo /
/// RemoteTrailers）回来后补齐，拿不到也不影响打开。
class EmbyDetailPage extends StatefulWidget {
  const EmbyDetailPage({super.key, required this.item});

  final EmbyItem item;

  @override
  State<EmbyDetailPage> createState() => _EmbyDetailPageState();
}

class _EmbyDetailPageState extends State<EmbyDetailPage> {
  Future<_DetailData>? _future;

  /// 当前季的剧集。季可以切换，所以单独持有而不是塞进 _DetailData。
  Future<List<EmbyItem>>? _episodesFuture;

  /// 详情接口回来前先用列表条目画 hero+标题，避免黑屏等加载。
  final _pendingEpisodes = Completer<List<EmbyItem>>().future;
  String? _seasonId;

  /// 选中集（0 起算）。集号圆点、集卡、播放、简介前缀都跟着它走。
  int _picked = 0;
  bool _descending = false;
  bool _starting = false;
  bool _overviewExpanded = false;
  bool _favorite = false;
  bool _played = false;
  bool _favoriteBusy = false;
  bool _playedBusy = false;

  /// 加载序号：刷新/切季连点时旧请求回来不许覆盖新状态。
  int _loadSerial = 0;
  int _episodesSerial = 0;

  /// 详情接口补齐后的条目（演职员 / 媒体源 / Logo / 预告）。
  /// 没回来之前用列表传进来的那份先画。
  EmbyItem? _detailItem;

  EmbyItem get _item => _detailItem ?? widget.item;

  /// 选中集的播放信息缓存：itemId -> mediaSource（可能为 null = 加载失败）。
  final Map<String, EmbyMediaSource?> _mediaCache = {};

  /// 正在拉 PlaybackInfo 的集 id；失败不进缓存，下次选中可重试。
  final Set<String> _mediaLoading = {};
  final Map<String, GlobalKey> _cardKeys = {};
  final Map<String, GlobalKey> _numKeys = {};

  @override
  void initState() {
    super.initState();
    _favorite = widget.item.isFavorite;
    _played = widget.item.played;
    _future = _load();
  }

  void _reload() {
    setState(() => _future = _load());
  }

  Future<_DetailData> _load() async {
    final serial = ++_loadSerial;
    final service = EmbyService.instance;
    await service.load();
    final server = service.activeServer;
    if (server == null) {
      return const _DetailData(server: null, seasons: [], similar: []);
    }
    final client = service.clientFor(server);
    // 详情补齐（Logo / 演职员 / 媒体源徽标 / 预告外链）。失败返回
    // null，退回列表条目，不挡页面。
    final detail = await client.fetchItemDetail(
      itemId: widget.item.id,
      userId: server.userId,
    );
    if (detail != null && mounted && serial == _loadSerial) {
      _detailItem = detail;
      _favorite = detail.isFavorite;
      _played = detail.played;
    }
    var seasons = <EmbyItem>[];
    if (widget.item.isSeries) {
      try {
        seasons = await client.fetchSeasons(
          seriesId: widget.item.id,
          userId: server.userId,
        );
      } catch (e) {
        KazumiLogger().w('Emby detail: failed to load seasons', error: e);
      }
    }
    if (serial == _loadSerial) {
      _seasonId = seasons.isNotEmpty ? seasons.first.id : null;
      _episodesFuture = _loadEpisodes(server, _seasonId);
    }

    var similar = <EmbyItem>[];
    try {
      similar = await client.fetchSimilar(
        itemId: widget.item.id,
        userId: server.userId,
      );
    } catch (e) {
      KazumiLogger().w('Emby detail: failed to load similar', error: e);
    }
    return _DetailData(server: server, seasons: seasons, similar: similar);
  }

  Future<List<EmbyItem>> _loadEpisodes(
    EmbyServer server,
    String? seasonId,
  ) async {
    final serial = ++_episodesSerial;
    final client = EmbyService.instance.clientFor(server);
    final List<EmbyItem> episodes;
    if (widget.item.isSeries) {
      episodes = await client.fetchEpisodes(
        userId: server.userId,
        seriesId: widget.item.id,
        seasonId: seasonId,
      );
    } else {
      // 电影、单个视频：它自己就是唯一一集。用详情版（带媒体源，
      // 徽标不用再等 PlaybackInfo）。
      episodes = [_item];
    }
    if (episodes.isEmpty) return episodes;
    if (serial != _episodesSerial) return episodes;
    // 恢复观看：上次看到第几集就选中第几集。
    final progress = inject<HistoryController>().lastWatching(
      embyBangumiItem(widget.item, server),
      server.adapterName,
    );
    if (progress != null && progress.episode >= 1 && episodes.isNotEmpty) {
      _picked = (progress.episode - 1).clamp(0, episodes.length - 1);
    } else {
      _picked = 0;
    }
    _ensureMedia(episodes[_picked]);
    return episodes;
  }

  void _switchSeason(EmbyServer server, String seasonId) {
    if (seasonId == _seasonId) return;
    setState(() {
      _seasonId = seasonId;
      _picked = 0;
      _episodesFuture = _loadEpisodes(server, seasonId);
    });
  }

  /// 剧集列表加载失败/为空时的真重试：重新拉当前季。
  void _retryEpisodes(EmbyServer server) {
    setState(() {
      _episodesFuture = _loadEpisodes(server, _seasonId);
    });
  }

  void _toggleOrder() {
    setState(() => _descending = !_descending);
  }

  void _pick(List<EmbyItem> episodes, int index) {
    if (index < 0 || index >= episodes.length) return;
    setState(() => _picked = index);
    _ensureMedia(episodes[index]);
    // 集卡和集号圆点都滚到看得见的位置。
    final id = episodes[index].id;
    final cardCtx = _cardKeys[id]?.currentContext;
    if (cardCtx != null) {
      Scrollable.ensureVisible(
        cardCtx,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      );
    }
    final numCtx = _numKeys[id]?.currentContext;
    if (numCtx != null) {
      Scrollable.ensureVisible(
        numCtx,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        alignment: 0.5,
      );
    }
  }

  /// 选中集变了就把它的媒体流信息拉回来（媒体信息胶囊用）。
  Future<void> _ensureMedia(EmbyItem episode) async {
    // 合集本身没有媒体源，别拿合集 id 去打 PlaybackInfo。
    if (episode.type == 'BoxSet') return;
    if (_mediaCache[episode.id] != null) return;
    if (_mediaLoading.contains(episode.id)) return;
    // 条目自带媒体源（详情 / 单集列表带了 MediaSources）就直接用，
    // 徽标立刻有，不必再打一发 PlaybackInfo。
    if (episode.mediaSources.isNotEmpty) {
      _mediaCache[episode.id] = episode.mediaSources.first;
      return;
    }
    final server = EmbyService.instance.activeServer;
    if (server == null) return;
    _mediaLoading.add(episode.id);
    try {
      final source = await EmbyService.instance
          .clientFor(server)
          .fetchPlaybackInfo(itemId: episode.id, userId: server.userId);
      // 失败（null）不记缓存：下次选中/刷新还能重试，不永久空白。
      if (source != null && mounted) {
        setState(() => _mediaCache[episode.id] = source);
      }
    } catch (e) {
      KazumiLogger().w('Emby detail: playback info failed', error: e);
    } finally {
      _mediaLoading.remove(episode.id);
    }
  }

  /// 合集播放解析：取合集子项里可直接播的（电影/视频）排成播放列表；
  /// 子项全是剧集时取第一部剧的剧集列表。没有可播子项返回 null。
  Future<({List<EmbyItem> items, String title})?> _resolveBoxSetPlayable(
    EmbyServer server,
  ) async {
    try {
      final client = EmbyService.instance.clientFor(server);
      final children = await client.fetchItems(
        userId: server.userId,
        parentId: _item.id,
        includeItemTypes: 'Movie,Series,Video',
      );
      final playable = children.where((e) => e.isPlayable).toList();
      if (playable.isNotEmpty) {
        return (items: playable, title: playable.first.name);
      }
      for (final series in children.where((e) => e.isSeries)) {
        final episodes = await client.fetchEpisodes(
          userId: server.userId,
          seriesId: series.id,
        );
        if (episodes.isNotEmpty) {
          return (items: episodes, title: series.name);
        }
      }
    } catch (e) {
      KazumiLogger().w('Emby detail: boxset children failed', error: e);
    }
    return null;
  }

  Future<void> _play(List<EmbyItem> items, int index) async {
    if (_starting) return;
    final server = EmbyService.instance.activeServer;
    if (server == null) {
      KazumiDialog.showToast(message: '服务器配置丢失，请返回重新进入');
      return;
    }
    if (index < 0 || index >= items.length) return;
    setState(() => _starting = true);
    try {
      var playItems = items;
      var playIndex = index;
      var title = _item.name;
      // 合集（BoxSet）本身不可播：播放按钮要播它的子项，
      // 不能把合集 id 丢给播放器（必然加载失败）。
      if (_item.type == 'BoxSet') {
        final resolved = await _resolveBoxSetPlayable(server);
        if (resolved == null) {
          KazumiDialog.showToast(message: '合集里没有可播放的子项');
          return;
        }
        playItems = resolved.items;
        playIndex = 0;
        title = resolved.title;
      }
      // 秒播：选中集时 _ensureMedia 已经预取过 PlaybackInfo 并进了客户端
      // 60 秒缓存，播放器起播直接命中。这里再补一发当前集（缓存过期时
      // 请求与路由跳转并行，播放器等的是同一份在途请求）和下一集预热。
      final client = EmbyService.instance.clientFor(server);
      client.prefetchPlaybackInfo(
        itemId: playItems[playIndex].id,
        userId: server.userId,
      );
      if (playIndex + 1 < playItems.length) {
        client.prefetchPlaybackInfo(
          itemId: playItems[playIndex + 1].id,
          userId: server.userId,
        );
      }
      KazumiLogger().i(
        '[Emby秒播] play tap item=${playItems[playIndex].id} index=$playIndex',
      );
      if (!mounted) return;
      // 走 Emby 自己的播放器，不再借番剧那条链路（弹幕/一起看/假插件）。
      await context.pushNamed(
        '/emby/player',
        arguments: EmbyPlaybackLaunch(
          server: server,
          title: title,
          episodes: playItems,
          initialIndex: playIndex,
          initialMediaSourceId: _mediaCache[playItems[playIndex].id]?.id,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _starting = false);
        _reload();
      }
    }
  }

  Future<void> _toggleFavorite(EmbyServer server) async {
    if (_favoriteBusy) return;
    _favoriteBusy = true;
    final next = !_favorite;
    setState(() => _favorite = next);
    try {
      await EmbyService.instance
          .clientFor(server)
          .setFavorite(_item.id, next, userId: server.userId);
    } catch (e) {
      KazumiLogger().w('Emby detail: set favorite failed', error: e);
      if (mounted) setState(() => _favorite = !next);
    } finally {
      _favoriteBusy = false;
    }
  }

  Future<void> _togglePlayed(EmbyServer server) async {
    if (_playedBusy) return;
    _playedBusy = true;
    final next = !_played;
    setState(() => _played = next);
    try {
      await EmbyService.instance
          .clientFor(server)
          .setPlayed(_item.id, next, userId: server.userId);
    } catch (e) {
      KazumiLogger().w('Emby detail: set played failed', error: e);
      if (mounted) setState(() => _played = !next);
    } finally {
      _playedBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return EmbyPageShell(
      title: '',
      overlay: true,
      actions: [
        RexIconButton(
          icon: Icons.refresh_rounded,
          iconSize: 18,
          size: 36,
          glass: false,
          color: Colors.white,
          tooltip: '刷新',
          onTap: _reload,
        ),
      ],
      body: FutureBuilder<_DetailData>(
        future: _future,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (data != null) {
            return ColoredBox(
              color: RexPalette.of(context).canvas,
              child: _body(context, data),
            );
          }
          if (snapshot.hasError) {
            return EmbyFutureView<_DetailData>(
              future: _future!,
              onRetry: _reload,
              builder: (context, data) => _body(context, data),
            );
          }
          final server = EmbyService.instance.activeServer;
          if (server == null) {
            return ColoredBox(color: RexPalette.of(context).canvas);
          }
          _episodesFuture ??= widget.item.isSeries
              ? _pendingEpisodes
              : Future.value([widget.item]);
          return ColoredBox(
            color: RexPalette.of(context).canvas,
            child: _body(
              context,
              _DetailData(server: server, seasons: const [], similar: const []),
            ),
          );
        },
      ),
    );
  }

  Widget _body(BuildContext context, _DetailData data) {
    final server = data.server;
    if (server == null) return const SizedBox.shrink();

    final bool desktop = embyIsDesktop(context);
    final size = MediaQuery.sizeOf(context);
    // 竖屏居中、横屏左对齐（参考截图）。桌面窗口通常是横的，
    // 一并走左对齐，只是内容列限宽更宽。
    final bool landscape = size.width > size.height;
    final double heroH = landscape
        ? (size.height * 1.05).clamp(320.0, 540.0)
        : (desktop ? 400 : 424);
    final double overlap = landscape ? heroH * 0.52 : (desktop ? 190 : 196);
    final double inset = landscape
        ? (MediaQuery.paddingOf(context).left + 28).clamp(28.0, 64.0)
        : (desktop ? 24 : 20);

    // 集数部分单独一个 Future：季切换时会换。
    final episodesFuture = _episodesFuture;
    if (episodesFuture == null) {
      return const Center(child: CircularProgressIndicator());
    }

    Widget content = ListView(
      padding: EdgeInsets.zero,
      children: [
        // hero 图不占布局（Positioned），内容列整体上移叠在图上。
        Stack(
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: heroH,
              child: _Hero(item: _item, server: server),
            ),
            Padding(
              padding: EdgeInsets.only(top: heroH - overlap),
              child: _InfoColumn(
                item: _item,
                landscape: landscape,
                server: server,
                seasons: data.seasons,
                similar: data.similar,
                episodesFuture: episodesFuture,
                inset: inset,
                playStarting: _starting,
                picked: _picked,
                descending: _descending,
                overviewExpanded: _overviewExpanded,
                favorite: _favorite,
                played: _played,
                mediaCache: _mediaCache,
                cardKeys: _cardKeys,
                numKeys: _numKeys,
                onToggleOverview: () =>
                    setState(() => _overviewExpanded = !_overviewExpanded),
                onToggleOrder: _toggleOrder,
                onSwitchSeason: (id) => _switchSeason(server, id),
                onRetryEpisodes: () => _retryEpisodes(server),
                onPick: _pick,
                onPlayPicked: (items, index) => _play(items, index),
                onToggleFavorite: () => _toggleFavorite(server),
                onTogglePlayed: () => _togglePlayed(server),
                currentSeasonId: _seasonId ?? '',
                onPickedFromAllPage: (i) =>
                    _episodesFuture?.then((eps) => _pick(eps, i)),
                onSelectSource: (ep, src) =>
                    setState(() => _mediaCache[ep.id] = src),
              ),
            ),
          ],
        ),
        SizedBox(height: desktop ? 40 : 30),
      ],
    );

    // 宽屏：整列限宽。横屏左对齐排版，限宽放宽到 1080。
    if (desktop || landscape) {
      content = Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: landscape ? 1080 : 760),
          child: content,
        ),
      );
    }
    return content;
  }
}

class _DetailData {
  const _DetailData({
    required this.server,
    required this.seasons,
    required this.similar,
  });

  final EmbyServer? server;
  final List<EmbyItem> seasons;
  final List<EmbyItem> similar;
}

// ---------------------------------------------------------------- hero 大图

/// 通栏大图：顶到页面最上面，底部 270px 渐隐进页面底色。
class _Hero extends StatelessWidget {
  const _Hero({required this.item, required this.server});

  final EmbyItem item;
  final EmbyServer server;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    final String image = item.backdropImageTag != null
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
          );

    return Stack(
      fit: StackFit.expand,
      children: [
        EmbyImage(url: image, headers: embyAuthHeaders(server)),
        // 底部渐隐到页面底色，标题压在渐变上。
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.36, 1.0],
              colors: [
                Colors.transparent,
                Colors.black.withValues(alpha: 0.18),
                p.canvas,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------ 详情正文

class _InfoColumn extends StatelessWidget {
  const _InfoColumn({
    required this.item,
    required this.landscape,
    required this.server,
    required this.seasons,
    required this.similar,
    required this.episodesFuture,
    required this.inset,
    required this.playStarting,
    required this.picked,
    required this.descending,
    required this.overviewExpanded,
    required this.favorite,
    required this.played,
    required this.mediaCache,
    required this.cardKeys,
    required this.numKeys,
    required this.onToggleOverview,
    required this.onToggleOrder,
    required this.onSwitchSeason,
    required this.onRetryEpisodes,
    required this.onPick,
    required this.onPlayPicked,
    required this.onToggleFavorite,
    required this.onTogglePlayed,
    required this.currentSeasonId,
    required this.onPickedFromAllPage,
    required this.onSelectSource,
  });

  final EmbyItem item;

  /// 横屏左对齐 / 竖屏居中。
  final bool landscape;
  final EmbyServer server;
  final List<EmbyItem> seasons;
  final List<EmbyItem> similar;
  final Future<List<EmbyItem>> episodesFuture;
  final double inset;
  final bool playStarting;
  final int picked;
  final bool descending;
  final bool overviewExpanded;
  final bool favorite;
  final bool played;
  final Map<String, EmbyMediaSource?> mediaCache;
  final Map<String, GlobalKey> cardKeys;
  final Map<String, GlobalKey> numKeys;
  final VoidCallback onToggleOverview;
  final VoidCallback onToggleOrder;
  final ValueChanged<String> onSwitchSeason;
  final VoidCallback onRetryEpisodes;
  final void Function(List<EmbyItem> items, int index) onPick;
  final void Function(List<EmbyItem> items, int index) onPlayPicked;
  final VoidCallback onToggleFavorite;
  final VoidCallback onTogglePlayed;

  /// 当前选中的季 id（state 持有）。
  final String currentSeasonId;

  /// 全集列表页里点了某一集并关闭后回传的下标。
  final ValueChanged<int> onPickedFromAllPage;
  final void Function(EmbyItem, EmbyMediaSource) onSelectSource;

  @override
  Widget build(BuildContext context) {
    return EmbyFutureView<List<EmbyItem>>(
      future: episodesFuture,
      onRetry: onRetryEpisodes,
      isEmpty: (eps) => eps.isEmpty,
      emptyTitle: '没有可播放的内容',
      emptyMessage: '这个季在 Emby 服务端还没有任何剧集文件。',
      builder: (context, episodes) {
        final order = _orderOf(episodes.length);
        final pickedItem = episodes[picked.clamp(0, episodes.length - 1)];
        final source = mediaCache[pickedItem.id];
        final String seasonName = seasons.isEmpty
            ? item.name
            : _currentSeasonName(seasons);

        final wrapAlign = landscape
            ? WrapAlignment.start
            : WrapAlignment.center;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // —— 标题：Logo 图优先（透明底片名字体），没有退回大字排版。
            // 竖屏居中、横屏左对齐，都压在背景渐变上。
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: _LogoTitle(
                item: item,
                server: server,
                landscape: landscape,
              ),
            ),
            if ((item.tagline ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: Text(
                  item.tagline!.trim(),
                  textAlign: landscape ? TextAlign.start : TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            // —— 评分行：★ 分数 · 分级胶囊 · 类型
            const SizedBox(height: 11),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: _RateRow(item: item, alignment: wrapAlign),
            ),
            // —— meta 行：时长 · 日期（选中集）
            const SizedBox(height: 10),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: _MetaRow(
                item: pickedItem,
                fallback: item,
                alignment: wrapAlign,
              ),
            ),
            // —— 媒体徽标：4K / HDR / FPS / 编码 / 音频 / 码率 / 大小…
            if (embyBadgesFor(pickedItem, source: source).isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: EmbyBadgeRow(
                  badges: embyBadgesFor(pickedItem, source: source),
                  alignment: wrapAlign,
                  onDark: true,
                ),
              ),
            ],
            // —— 播放大按钮（白底胶囊；续播时带剩余时间）
            const SizedBox(height: 16),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: Align(
                alignment: landscape ? Alignment.centerLeft : Alignment.center,
                child: SizedBox(
                  width: landscape ? 340 : double.infinity,
                  child: _PlayButton(
                    label: _playLabel(episodes.length, pickedItem),
                    starting: playStarting,
                    onTap: () => onPlayPicked(episodes, picked),
                  ),
                ),
              ),
            ),
            // —— 动作行：已看 / 收藏 / 预告 / 音频 / 评论
            const SizedBox(height: 14),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: _ActionRow(
                played: played,
                favorite: favorite,
                landscape: landscape,
                hasTrailer: (item.remoteTrailerUrl ?? '').trim().isNotEmpty,
                audioStreams: source?.audioStreams ?? const [],
                onTogglePlayed: onTogglePlayed,
                onToggleFavorite: onToggleFavorite,
                onTrailer: () => _openTrailer(context),
                onAudio: () => _showAudioSheet(context, source),
                onComment: () =>
                    KazumiDialog.showToast(message: 'Emby 服务端没有评论功能'),
                item: item,
                server: server,
              ),
            ),
            // —— 片源卡（多版本切换，截图规格）
            if (pickedItem.mediaSources.isNotEmpty) ...[
              const SizedBox(height: 18),
              LuSourceCards(
                sources: pickedItem.mediaSources,
                serverName: server.name,
                selectedId: source?.id,
                onSelect: (src) => onSelectSource(pickedItem, src),
              ),
            ],
            // —— 简介（单集没简介时退回整部剧的）
            if (_overviewText(pickedItem).isNotEmpty) ...[
              const SizedBox(height: 16),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: _Overview(
                  prefix: episodes.length > 1
                      ? '[${item.name} · $seasonName · 第 ${picked + 1} 集] '
                      : '',
                  text: _overviewText(pickedItem),
                  expanded: overviewExpanded,
                  onToggle: onToggleOverview,
                ),
              ),
            ],
            // —— 季选择 + 排序 + 全集列表入口
            if (seasons.length > 1 || episodes.length > 1) ...[
              const SizedBox(height: 20),
              _SeasonBar(
                seasons: seasons,
                currentSeasonId: currentSeasonId,
                seasonName: seasonName,
                descending: descending,
                pickedIndex: picked,
                onOpenAll: () => _openAllEpisodes(context, episodes),
                onSwitchSeason: onSwitchSeason,
                onToggleOrder: onToggleOrder,
              ),
              // —— 集号圆点横滑
              const SizedBox(height: 12),
              _EpisodeNums(
                episodes: episodes,
                order: order,
                picked: picked,
                numKeys: numKeys,
                onPick: (i) => onPick(episodes, i),
              ),
              // —— 集卡横滑
              const SizedBox(height: 14),
              _EpisodeRail(
                episodes: episodes,
                order: order,
                picked: picked,
                server: server,
                inset: inset,
                cardKeys: cardKeys,
                onPick: (i) => onPick(episodes, i),
              ),
            ],
            // —— 演职员（详情 People，有才显示）
            if (item.people.isNotEmpty) ...[
              const SizedBox(height: 26),
              EmbySectionHeader(title: '演职人员'),
              _CastSection(people: item.people, server: server, inset: inset),
            ],
            // —— 剧照（多张 backdrop）
            if (item.backdropTags.length > 1) ...[
              const SizedBox(height: 26),
              EmbySectionHeader(title: '剧照 · ${item.backdropTags.length} 张'),
              SizedBox(
                height: 120,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  itemCount: item.backdropTags.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, i) => ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      width: 213,
                      child: EmbyImage(
                        url: embyBackdropUrl(
                          serverUrl: server.url,
                          itemId: item.id,
                          accessToken: server.accessToken,
                          tag: item.backdropTags[i],
                          index: i,
                          maxWidth: 640,
                        ),
                        headers: embyAuthHeaders(server),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            // —— 类似作品
            if (similar.isNotEmpty) ...[
              const SizedBox(height: 26),
              EmbySectionHeader(title: '类似作品'),
              EmbyRail(
                itemCount: similar.length,
                itemBuilder: (context, index) {
                  final s = similar[index];
                  return EmbyPosterTile(
                    item: s,
                    imageUrl: embyImageUrl(
                      serverUrl: server.url,
                      itemId: s.id,
                      accessToken: server.accessToken,
                      maxHeight: 420,
                      tag: s.primaryImageTag,
                    ),
                    headers: embyAuthHeaders(server),
                    onTap: () =>
                        context.pushNamed('/emby/detail', arguments: s),
                  );
                },
              ),
            ],
            // —— 花絮 / 合集入口（有才显示）
            _ExtrasRail(item: item, server: server, inset: inset),
            if (item.type == 'BoxSet')
              _BoxSetRail(item: item, server: server, inset: inset),
            // —— 媒体信息（选中集）：徽标全集 + 每条流的原始名字
            if (source != null && _streamsOf(source).isNotEmpty) ...[
              const SizedBox(height: 26),
              EmbySectionHeader(title: '媒体信息'),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: EmbyBadgeRow(
                  badges: embyBadgesFor(pickedItem, source: source),
                  alignment: WrapAlignment.start,
                ),
              ),
              const SizedBox(height: 10),
              _MediaInfoScroll(source: source, inset: inset),
            ],
          ],
        );
      },
    );
  }

  String _overviewText(EmbyItem pickedItem) {
    final own = pickedItem.overview?.trim() ?? '';
    if (own.isNotEmpty) return own;
    return item.overview?.trim() ?? '';
  }

  /// 播放胶囊文案：续播带剩余时间（横屏截图就是这个形态，
  /// 竖屏一并带上，信息不藏）。
  String _playLabel(int episodeCount, EmbyItem pickedItem) {
    final base = episodeCount > 1 ? '播放 · 第 ${picked + 1} 集' : '播放';
    final resume = pickedItem.resumePosition;
    final total = pickedItem.runTime;
    if (resume == null || total == null || resume >= total) return base;
    final remaining = total - resume;
    final label = remaining.inHours >= 1
        ? '剩余 ${remaining.inHours} 小时 ${remaining.inMinutes % 60} 分'
        : '剩余 ${remaining.inMinutes} 分钟';
    return episodeCount > 1
        ? '继续播放 · 第 ${picked + 1} 集 · $label'
        : '继续播放 · $label';
  }

  Future<void> _openTrailer(BuildContext context) async {
    final url = item.remoteTrailerUrl?.trim() ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) {
      KazumiDialog.showToast(message: '打不开预告片链接');
    }
  }

  /// 音频动作：列出选中集的音轨（只看信息；真正切换在播放器里，
  /// 这里不假装能预选，避免和播放器的轨道选择打架）。
  void _showAudioSheet(BuildContext context, EmbyMediaSource? source) {
    final tracks = source?.audioStreams ?? const <EmbyMediaStream>[];
    if (tracks.isEmpty) {
      KazumiDialog.showToast(message: '没有读到音轨信息');
      return;
    }
    final p = RexPalette.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: p.canvas,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '音频',
                style: TextStyle(
                  color: p.inkPrimary,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '播放时在播放器里切换音轨',
                style: TextStyle(color: p.inkTertiary, fontSize: 12),
              ),
              const SizedBox(height: 12),
              for (final track in tracks)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      Icon(
                        Icons.graphic_eq_rounded,
                        size: 18,
                        color: track.isDefault ? p.accent : p.inkTertiary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          track.label,
                          style: TextStyle(
                            color: p.inkPrimary,
                            fontSize: 14,
                            fontWeight: track.isDefault
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (track.isDefault)
                        Text(
                          '默认',
                          style: TextStyle(color: p.inkTertiary, fontSize: 12),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _currentSeasonName(List<EmbyItem> seasons) {
    for (final s in seasons) {
      if (s.id == currentSeasonId) return s.name;
    }
    return seasons.isNotEmpty ? seasons.first.name : '第1季';
  }

  List<int> _orderOf(int count) => descending
      ? List<int>.generate(count, (int i) => count - 1 - i)
      : List<int>.generate(count, (int i) => i);

  void _openAllEpisodes(BuildContext context, List<EmbyItem> episodes) {
    Navigator.of(context)
        .push<int>(
          MaterialPageRoute<int>(
            builder: (_) => _AllEpisodesPage(
              seasonName: _currentSeasonName(seasons),
              server: server,
              episodes: episodes,
              descending: descending,
              pickedIndex: picked,
            ),
          ),
        )
        .then((index) {
          if (index != null) onPickedFromAllPage(index);
        });
  }
}

// ------------------------------------------------------------- 小组件

/// 标题：服务端 Logo 图（透明底片名字体）优先，没有 / 加载失败
/// 退回大字排版。竖屏居中、横屏左对齐。
///
/// Logo 图不能走 [EmbyImage]：那个组件强制铺满 + 失败画渐变占位，
/// 透明 Logo 会被拉变形、失败时还会留一块渐变块。这里用
/// [CachedNetworkImage] 按比例 contain，失败直接换文字标题。
class _LogoTitle extends StatelessWidget {
  const _LogoTitle({
    required this.item,
    required this.server,
    required this.landscape,
  });

  final EmbyItem item;
  final EmbyServer server;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final align = landscape ? Alignment.centerLeft : Alignment.center;
    if (!item.hasLogo) {
      return Align(alignment: align, child: _textTitle());
    }
    final maxHeight = landscape ? 104.0 : 88.0;
    return Align(
      alignment: align,
      child: Semantics(
        label: item.name,
        image: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: maxHeight,
            maxWidth: landscape ? 480 : 320,
          ),
          child: CachedNetworkImage(
            imageUrl: embyLogoUrl(
              serverUrl: server.url,
              itemId: item.logoItemId,
              accessToken: server.accessToken,
              tag: item.effectiveLogoTag,
            ),
            httpHeaders: embyAuthHeaders(server),
            fit: BoxFit.contain,
            alignment: landscape ? Alignment.centerLeft : Alignment.center,
            // 加载中先占住高度，避免标题区跳动；失败退回文字。
            placeholder: (_, _) => SizedBox(height: maxHeight * 0.72),
            errorWidget: (_, _, _) => _textTitle(),
          ),
        ),
      ),
    );
  }

  Widget _textTitle() {
    return Text(
      item.name,
      textAlign: landscape ? TextAlign.left : TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white,
        fontSize: landscape ? 40 : 34,
        fontWeight: FontWeight.w800,
        height: 1.1,
        letterSpacing: -1.2,
        shadows: const [
          Shadow(
            color: Color(0x73000000),
            blurRadius: 18,
            offset: Offset(0, 3),
          ),
        ],
      ),
    );
  }
}

/// 演职人员：演员 / 工作人员切换（截图规格）。
class _CastSection extends StatefulWidget {
  const _CastSection({
    required this.people,
    required this.server,
    required this.inset,
  });
  final List<EmbyPerson> people;
  final EmbyServer server;
  final double inset;
  @override
  State<_CastSection> createState() => _CastSectionState();
}

class _CastSectionState extends State<_CastSection> {
  bool _crew = false;
  @override
  Widget build(BuildContext context) {
    final actors = widget.people
        .where((p) => p.type == 'Actor' || p.type == 'GuestStar')
        .toList();
    final crew = widget.people
        .where((p) => p.type != 'Actor' && p.type != 'GuestStar')
        .toList();
    final shown = _crew ? crew : actors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: widget.inset),
          child: Row(
            children: [
              LuAdaptiveChip(
                label: '演员',
                selected: !_crew,
                onTap: () => setState(() => _crew = false),
              ),
              const SizedBox(width: 8),
              LuAdaptiveChip(
                label: '工作人员',
                selected: _crew,
                onTap: () => setState(() => _crew = true),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (shown.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: widget.inset),
            child: const Text('暂无'),
          )
        else
          _CastRail(people: shown, server: widget.server, inset: widget.inset),
      ],
    );
  }
}

/// 演职员横滑：圆头像 + 名字 + 角色。没头像的给首字占位。
class _CastRail extends StatelessWidget {
  const _CastRail({
    required this.people,
    required this.server,
    required this.inset,
  });

  final List<EmbyPerson> people;
  final EmbyServer server;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    // 演员在前、导演等在后，最多 20 个，免得整页被客串名单占满。
    final sorted = [...people]
      ..sort((a, b) {
        int rank(EmbyPerson person) => switch (person.type) {
          'Actor' => 0,
          'GuestStar' => 1,
          'Director' => 2,
          _ => 3,
        };
        return rank(a).compareTo(rank(b));
      });
    final shown = sorted.take(20).toList();
    return SizedBox(
      height: 118,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: inset),
        itemCount: shown.length,
        itemBuilder: (context, index) {
          final person = shown[index];
          final hasImage =
              person.id.isNotEmpty && (person.primaryImageTag ?? '').isNotEmpty;
          return Padding(
            padding: EdgeInsets.only(right: index == shown.length - 1 ? 0 : 14),
            child: SizedBox(
              width: 72,
              child: Column(
                children: [
                  ClipOval(
                    child: SizedBox(
                      width: 62,
                      height: 62,
                      child: hasImage
                          ? EmbyImage(
                              url: embyImageUrl(
                                serverUrl: server.url,
                                itemId: person.id,
                                accessToken: server.accessToken,
                                maxHeight: 200,
                                tag: person.primaryImageTag,
                              ),
                              headers: embyAuthHeaders(server),
                            )
                          : ColoredBox(
                              color: p.surfaceSunken,
                              child: Center(
                                child: Text(
                                  person.name.isEmpty
                                      ? '?'
                                      : String.fromCharCode(
                                          person.name.runes.first,
                                        ),
                                  style: TextStyle(
                                    color: p.inkSecondary,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    person.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: p.inkPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (person.role.isNotEmpty)
                    Text(
                      person.role,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: p.inkTertiary, fontSize: 11),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// ★ 评分 + 分级胶囊 + 类型。
class _RateRow extends StatelessWidget {
  const _RateRow({required this.item, this.alignment = WrapAlignment.center});

  final EmbyItem item;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[
      if (item.communityRating != null) ...[
        const Text(
          '★',
          style: TextStyle(color: Color(0xFFFFD166), fontSize: 14),
        ),
        const SizedBox(width: 3),
        Text(
          item.communityRating!.toStringAsFixed(1),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontSize: 13.5,
            shadows: [Shadow(color: Color(0x40000000), blurRadius: 6)],
          ),
        ),
      ],
      if (item.officialRating != null && item.officialRating!.isNotEmpty)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
          decoration: BoxDecoration(
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.85),
              width: 1.3,
            ),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            item.officialRating!,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      if (item.genres.isNotEmpty)
        Text(
          item.genres.take(3).join(' / '),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            shadows: [Shadow(color: Color(0x40000000), blurRadius: 6)],
          ),
        ),
    ];
    if (chips.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: alignment,
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: chips,
    );
  }
}

/// meta 行：时长 · 日期。画质类信息（4K / SDR / FPS / 大小…）
/// 走下面的徽标行，这里只放文字 meta，和参考截图一致。
class _MetaRow extends StatelessWidget {
  const _MetaRow({
    required this.item,
    required this.fallback,
    this.alignment = WrapAlignment.center,
  });

  /// 选中集（时长看它的）。
  final EmbyItem item;

  /// 整部剧 / 电影本体（日期优先看它的，单集首播日不一定准）。
  final EmbyItem fallback;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    final parts = <String>[
      if (item.runTime != null) _formatRuntime(item.runTime!),
      if (_dateLabel() != null) _dateLabel()!,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Wrap(
      alignment: alignment,
      spacing: 10,
      runSpacing: 6,
      children: [
        for (final part in parts)
          Text(
            part,
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    );
  }

  String? _dateLabel() {
    final date = fallback.premiereDate ?? item.premiereDate;
    if (date != null) {
      return '${date.year}-${date.month.toString().padLeft(2, '0')}-'
          '${date.day.toString().padLeft(2, '0')}';
    }
    final year = fallback.productionYear ?? item.productionYear;
    return year == null ? null : '$year';
  }

  String _formatRuntime(Duration value) {
    if (value.inHours >= 1) {
      final minutes = value.inMinutes % 60;
      return minutes == 0
          ? '${value.inHours} 小时'
          : '${value.inHours} 小时 $minutes 分';
    }
    return '${value.inMinutes} 分钟';
  }
}

/// 液态玻璃大播放按钮。
class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.label,
    required this.starting,
    required this.onTap,
  });

  final String label;
  final bool starting;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return LuGlassButton(
      label: label,
      icon: Icons.play_arrow_rounded,
      height: 50,
      busy: starting,
      onTap: starting ? null : onTap,
    );
  }
}

/// 动作行：已看 / 收藏 / 预告 / 音频 / 评论（图标 + 小字标签）。
///
/// 预告只在服务端给了 RemoteTrailers 时出现；音频列选中集音轨；
/// 评论 Emby 服务端没有这个功能，点了明确告知，不做假入口。
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.played,
    required this.favorite,
    required this.landscape,
    required this.hasTrailer,
    required this.audioStreams,
    required this.onTogglePlayed,
    required this.onToggleFavorite,
    required this.onTrailer,
    required this.onAudio,
    required this.onComment,
    required this.item,
    required this.server,
  });

  final bool played;
  final bool favorite;
  final bool landscape;
  final bool hasTrailer;
  final List<EmbyMediaStream> audioStreams;
  final VoidCallback onTogglePlayed;
  final VoidCallback onToggleFavorite;
  final VoidCallback onTrailer;
  final VoidCallback onAudio;
  final VoidCallback onComment;

  /// 想看票根（TASK D）：库内条目也能收一张票，状态自理。
  final EmbyItem item;
  final EmbyServer server;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);

    Widget action({
      required bool on,
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LuAdaptiveIconButton(
            icon: icon,
            onTap: onTap,
            size: 42,
            iconSize: 18,
            dark: true,
            semanticLabel: label,
          ),
          const SizedBox(height: 5),
          Text(
            label,
            style: TextStyle(
              color: on ? const Color(0xFF0A84FF) : p.inkSecondary,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }

    final actions = <Widget>[
      action(
        on: played,
        icon: Icons.check_rounded,
        label: '已看',
        onTap: onTogglePlayed,
      ),
      action(
        on: favorite,
        icon: favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        label: '收藏',
        onTap: onToggleFavorite,
      ),
      ValueListenableBuilder<int>(
        valueListenable: WatchlistStore.instance.revision,
        builder: (context, _, __) {
          final ticket = WatchlistTicket.fromEmby(item, server);
          final inWatchlist = WatchlistStore.instance.contains(ticket.key);
          return action(
            on: inWatchlist,
            icon: inWatchlist
                ? Icons.confirmation_number_rounded
                : Icons.confirmation_number_outlined,
            label: '想看',
            onTap: () async {
              if (inWatchlist) {
                await WatchlistStore.instance.remove(ticket.key);
              } else {
                await WatchlistStore.instance.add(ticket);
              }
              KazumiDialog.showToast(
                message: inWatchlist ? '已从想看票根移除' : '已收进想看票根',
              );
            },
          );
        },
      ),
      if (hasTrailer)
        action(
          on: false,
          icon: Icons.movie_outlined,
          label: '预告',
          onTap: onTrailer,
        ),
      action(
        on: false,
        icon: Icons.graphic_eq_rounded,
        label: '音频',
        onTap: onAudio,
      ),
      action(
        on: false,
        icon: Icons.mode_comment_outlined,
        label: '评论',
        onTap: onComment,
      ),
    ];

    if (landscape) {
      return Row(
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0) const SizedBox(width: 26),
            actions[i],
          ],
        ],
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: actions,
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.prefix,
    required this.text,
    required this.expanded,
    required this.onToggle,
  });

  final String prefix;
  final String text;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return GestureDetector(
      onTap: onToggle,
      child: Text(
        prefix + text,
        maxLines: expanded ? null : 3,
        overflow: expanded ? null : TextOverflow.ellipsis,
        style: TextStyle(color: p.inkSecondary, fontSize: 12.5, height: 1.65),
      ),
    );
  }
}

/// 季下拉 + 倒序/正序 + 「更多」打开全集列表页。
class _SeasonBar extends StatelessWidget {
  const _SeasonBar({
    required this.seasons,
    required this.currentSeasonId,
    required this.seasonName,
    required this.descending,
    required this.pickedIndex,
    required this.onOpenAll,
    required this.onSwitchSeason,
    required this.onToggleOrder,
  });

  final List<EmbyItem> seasons;
  final String currentSeasonId;
  final String seasonName;
  final bool descending;
  final int pickedIndex;
  final VoidCallback onOpenAll;
  final ValueChanged<String> onSwitchSeason;
  final VoidCallback onToggleOrder;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          if (seasons.length > 1)
            PopupMenuButton<String>(
              initialValue: currentSeasonId,
              onSelected: onSwitchSeason,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              itemBuilder: (context) => [
                for (final s in seasons)
                  PopupMenuItem<String>(
                    value: s.id,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.name,
                            style: const TextStyle(fontSize: 14),
                          ),
                        ),
                        if (s.id == currentSeasonId)
                          const Icon(
                            Icons.check_rounded,
                            size: 16,
                            color: Color(0xFF0A84FF),
                          ),
                      ],
                    ),
                  ),
              ],
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    seasonName,
                    style: TextStyle(
                      color: p.inkPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: p.inkPrimary,
                  ),
                ],
              ),
            )
          else
            Text(
              seasonName,
              style: TextStyle(
                color: p.inkPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
              ),
            ),
          const Spacer(),
          IconButton(
            tooltip: descending ? '改为正序' : '改为倒序（最新在前）',
            onPressed: onToggleOrder,
            icon: Icon(
              Icons.format_line_spacing_rounded,
              size: 19,
              color: p.inkSecondary,
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: onOpenAll,
            child: Text(
              '更多',
              style: TextStyle(color: p.inkSecondary, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// 集号圆点横滑：34px 圆钮，选中白底深字并放大 1.06。
class _EpisodeNums extends StatelessWidget {
  const _EpisodeNums({
    required this.episodes,
    required this.order,
    required this.picked,
    required this.numKeys,
    required this.onPick,
  });

  final List<EmbyItem> episodes;
  final List<int> order;
  final int picked;
  final Map<String, GlobalKey> numKeys;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          for (final int i in order)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _EpNumButton(
                key: numKeys[episodes[i].id],
                label: '${i + 1}',
                selected: i == picked,
                onTap: () => onPick(i),
              ),
            ),
        ],
      ),
    );
  }
}

class _EpNumButton extends StatelessWidget {
  const _EpNumButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '第 $label 集',
      child: InkResponse(
        onTap: onTap,
        child: AnimatedScale(
          scale: selected ? 1.06 : 1.0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected
                  ? Theme.of(context).colorScheme.surface
                  : Theme.of(
                      context,
                    ).colorScheme.surface.withValues(alpha: 0.66),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x29000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : const [BoxShadow(color: Color(0x0D000000), blurRadius: 2)],
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected
                    ? Theme.of(context).colorScheme.onSurface
                    : Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.72),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 集卡横滑：横版 16:9 剧照、白圈选中、下面 E02·标题 + 简介 + 徽标。
class _EpisodeRail extends StatelessWidget {
  const _EpisodeRail({
    required this.episodes,
    required this.order,
    required this.picked,
    required this.server,
    required this.inset,
    required this.cardKeys,
    required this.onPick,
  });

  final List<EmbyItem> episodes;
  final List<int> order;
  final int picked;
  final EmbyServer server;
  final double inset;
  final Map<String, GlobalKey> cardKeys;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final bool landscape = size.width > size.height;
    // 卡宽按屏宽算（横滑 ListView 里 LayoutBuilder 拿到的主轴约束
    // 是无限的，不能拿它算比例——旧版就是这么写的，卡宽会变无穷大）。
    final double cardWidth = landscape
        ? 300
        : (size.width * 0.62).clamp(220.0, 300.0);
    final double imageHeight = cardWidth * 9 / 16;
    return SizedBox(
      // 图 + 标题 + 两行简介 + 一排徽标。
      height: imageHeight + 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: inset),
        children: [
          for (final int i in order)
            Padding(
              padding: EdgeInsets.only(right: i == order.last ? 0 : 12),
              child: SizedBox(
                width: cardWidth,
                child: _EpisodeCard(
                  key: cardKeys[episodes[i].id],
                  item: episodes[i],
                  server: server,
                  index: i,
                  selected: i == picked,
                  onPick: () => onPick(i),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EpisodeCard extends StatelessWidget {
  const _EpisodeCard({
    super.key,
    required this.item,
    required this.server,
    required this.index,
    required this.selected,
    required this.onPick,
  });

  final EmbyItem item;
  final EmbyServer server;
  final int index;
  final bool selected;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    // 单集经常没有自己的封面图（服务端默认不生成剧集缩略图），
    // 这时候拿剧集本身的图顶上——比留一块灰底强得多。
    final bool hasOwnImage = (item.primaryImageTag ?? '').isNotEmpty;
    final String? seriesId = item.seriesId;
    final String image = embyImageUrl(
      serverUrl: server.url,
      itemId: !hasOwnImage && seriesId != null && seriesId.isNotEmpty
          ? seriesId
          : item.id,
      accessToken: server.accessToken,
      maxHeight: 420,
      tag: hasOwnImage ? item.primaryImageTag : null,
    );
    final badges = embyBadgesFor(item);

    return GestureDetector(
      onTap: onPick,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              // 选中：白色描边，未选中留一圈很淡的内描边。
              border: Border.all(
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.22),
                width: selected ? 2.5 : 1,
              ),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x38000000),
                        blurRadius: 14,
                        offset: Offset(0, 3),
                      ),
                    ]
                  : const [],
            ),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    EmbyImage(url: image, headers: embyAuthHeaders(server)),
                    if (item.played)
                      const Positioned(
                        top: 6,
                        right: 6,
                        child: CircleAvatar(
                          radius: 10,
                          backgroundColor: Color(0xE60A84FF),
                          child: Icon(
                            Icons.check_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    if (item.watchedRatio > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          height: 3,
                          color: Colors.black45,
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: item.watchedRatio.clamp(0.0, 1.0),
                            child: const ColoredBox(color: Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'E${(index + 1).toString().padLeft(2, '0')} · ${embyEpisodeLabel(item, index + 1)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (item.overview != null && item.overview!.trim().isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              item.overview!.trim(),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: p.inkTertiary,
                fontSize: 11,
                height: 1.45,
              ),
            ),
          ],
          if (badges.isNotEmpty) ...[
            const SizedBox(height: 7),
            EmbyBadgeRow(
              badges: badges,
              alignment: WrapAlignment.start,
              maxCount: 4,
            ),
          ],
        ],
      ),
    );
  }
}

/// 媒体信息横滑胶囊：视频 / 音轨 / 字幕 / 容器。
class _MediaInfoScroll extends StatelessWidget {
  const _MediaInfoScroll({required this.source, required this.inset});

  final EmbyMediaSource source;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    final chips = <String>[
      if (source.container.isNotEmpty) source.container.toUpperCase(),
      ..._streamsOf(source),
    ];
    return SizedBox(
      height: 30,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: inset),
        children: [
          for (final chip in chips)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: p.hairlineStrong.withValues(alpha: 0.6),
                  ),
                ),
                child: Text(
                  chip,
                  style: TextStyle(
                    color: p.inkSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

List<String> _streamsOf(EmbyMediaSource source) {
  final out = <String>[];
  for (final s in source.mediaStreams) {
    if (s.isAudio || s.isSubtitle) {
      final t = s.label;
      if (t.isNotEmpty && !out.contains(t)) out.add(t);
    } else {
      final t = s.label;
      if (t.isNotEmpty && !out.contains(t)) out.insert(0, t);
    }
    if (out.length >= 5) break;
  }
  return out;
}

// ---------------------------------------------------------- 全集列表页

/// 「第N季 · 全集」：白底、返回 + 居中标题 + 圆圈对号关闭、两列 16:9 网格。
class _AllEpisodesPage extends StatelessWidget {
  const _AllEpisodesPage({
    required this.seasonName,
    required this.server,
    required this.episodes,
    required this.descending,
    required this.pickedIndex,
  });

  final String seasonName;
  final EmbyServer server;
  final List<EmbyItem> episodes;
  final bool descending;
  final int pickedIndex;

  List<int> get _order => descending
      ? List<int>.generate(episodes.length, (int i) => episodes.length - 1 - i)
      : List<int>.generate(episodes.length, (int i) => i);

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return Scaffold(
      backgroundColor: p.canvas,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
              child: Row(
                children: [
                  RexIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconSize: 16,
                    size: 34,
                    glass: false,
                    color: p.inkPrimary,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Text(
                      '$seasonName · 全集',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: p.inkPrimary,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  // 右上圆圈对号 = 关闭返回。
                  _CircleCheck(onTap: () => Navigator.of(context).pop()),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) {
                  // 跟详情页集卡对齐：图片固定 3:4 竖版，下面留一行集号。
                  final double cardWidth = (c.maxWidth - 40 - 12) / 2;
                  final double extent = cardWidth * 4 / 3 + 7 + 21;
                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 34),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 18,
                      crossAxisSpacing: 12,
                      mainAxisExtent: extent,
                    ),
                    itemCount: episodes.length,
                    itemBuilder: (context, listIndex) {
                      final int i =
                          _order[listIndex.clamp(0, episodes.length - 1)];
                      final item = episodes[i];
                      return _AllEpisodeCard(
                        item: item,
                        server: server,
                        index: i,
                        selected: i == pickedIndex,
                        onTap: () => Navigator.of(context).pop(i),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleCheck extends StatelessWidget {
  const _CircleCheck({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return InkResponse(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: p.inkPrimary.withValues(alpha: 0.28),
            width: 1.6,
          ),
        ),
        child: Icon(Icons.check_rounded, size: 17, color: p.inkPrimary),
      ),
    );
  }
}

class _AllEpisodeCard extends StatelessWidget {
  const _AllEpisodeCard({
    required this.item,
    required this.server,
    required this.index,
    required this.selected,
    required this.onTap,
  });

  final EmbyItem item;
  final EmbyServer server;
  final int index;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    final bool hasOwnImage = (item.primaryImageTag ?? '').isNotEmpty;
    final String? seriesId = item.seriesId;
    final String image = embyImageUrl(
      serverUrl: server.url,
      itemId: !hasOwnImage && seriesId != null && seriesId.isNotEmpty
          ? seriesId
          : item.id,
      accessToken: server.accessToken,
      maxHeight: 420,
      tag: hasOwnImage ? item.primaryImageTag : null,
    );

    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.22),
                width: selected ? 2.5 : 1,
              ),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x38000000),
                        blurRadius: 14,
                        offset: Offset(0, 3),
                      ),
                    ]
                  : const [],
            ),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    EmbyImage(url: image, headers: embyAuthHeaders(server)),
                    if (item.played)
                      const Positioned(
                        top: 6,
                        right: 6,
                        child: CircleAvatar(
                          radius: 10,
                          backgroundColor: Color(0xE60A84FF),
                          child: Icon(
                            Icons.check_rounded,
                            size: 13,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    if (item.watchedRatio > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: Container(
                          height: 3,
                          color: Colors.black45,
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: item.watchedRatio.clamp(0.0, 1.0),
                            child: const ColoredBox(color: Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            'E${(index + 1).toString().padLeft(2, '0')} · ${embyEpisodeLabel(item, index + 1)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: p.inkPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ExtrasRail extends StatelessWidget {
  const _ExtrasRail({
    required this.item,
    required this.server,
    required this.inset,
  });
  final EmbyItem item;
  final EmbyServer server;
  final double inset;
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<EmbyItem>>(
      future: EmbyService.instance
          .clientFor(server)
          .fetchExtras(itemId: item.id, userId: server.userId),
      builder: (context, snap) {
        final extras = snap.data ?? const <EmbyItem>[];
        if (extras.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 26),
            EmbySectionHeader(title: '花絮 · ${extras.length}'),
            EmbyRail(
              itemCount: extras.length,
              itemBuilder: (context, index) {
                final e = extras[index];
                return EmbyPosterTile(
                  item: e,
                  imageUrl: embyImageUrl(
                    serverUrl: server.url,
                    itemId: e.id,
                    accessToken: server.accessToken,
                    maxHeight: 420,
                    tag: e.primaryImageTag,
                  ),
                  headers: embyAuthHeaders(server),
                  onTap: () => context.pushNamed('/emby/detail', arguments: e),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _BoxSetRail extends StatelessWidget {
  const _BoxSetRail({
    required this.item,
    required this.server,
    required this.inset,
  });
  final EmbyItem item;
  final EmbyServer server;
  final double inset;
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<EmbyItem>>(
      future: EmbyService.instance
          .clientFor(server)
          .fetchItems(
            userId: server.userId,
            parentId: item.id,
            includeItemTypes: 'Movie,Series,Video',
          ),
      builder: (context, snap) {
        final children = snap.data ?? const <EmbyItem>[];
        if (children.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 26),
            EmbySectionHeader(title: '合集内容 · ${children.length}'),
            EmbyRail(
              itemCount: children.length,
              itemBuilder: (context, index) {
                final e = children[index];
                return EmbyPosterTile(
                  item: e,
                  imageUrl: embyImageUrl(
                    serverUrl: server.url,
                    itemId: e.id,
                    accessToken: server.accessToken,
                    maxHeight: 420,
                    tag: e.primaryImageTag,
                  ),
                  headers: embyAuthHeaders(server),
                  onTap: () => context.pushNamed('/emby/detail', arguments: e),
                );
              },
            ),
          ],
        );
      },
    );
  }
}
