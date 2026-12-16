import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/tmdb/tmdb_models.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/request/clients/tmdb_client.dart';
import 'package:XL/services/discover/library_matcher.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/discover/watchlist_store.dart';

/// TMDB 详情：沉浸式背景图 + logo、海报、简介、演员、相似、
/// 剧集季/集列表；已在 Emby 库的直接给出「在库中打开」，
/// 没入库的可以收一张想看票根。
class TmdbDetailPage extends StatefulWidget {
  const TmdbDetailPage({
    super.key,
    required this.item,
    this.searchedServers,
    this.failedServers = 0,
  });

  final TmdbItem item;

  /// 点击时已直接搜过的服务器台数（null = 还没搜，详情页自己搜）。
  final int? searchedServers;
  final int failedServers;

  @override
  State<TmdbDetailPage> createState() => _TmdbDetailPageState();
}

class _TmdbDetailPageState extends State<TmdbDetailPage> {
  late Future<TmdbDetail> _future;
  EmbyItem? _libraryItem;
  String? _libraryServerName;

  /// 命中条目所在服务器 id。详情/播放都走 activeServer，
  /// 打开前必须先切到这台，否则会拿别的服务器的 id 串台。
  String? _libraryServerId;
  bool _searchingLibrary = false;
  int? _searchedServers;
  int _failedServers = 0;
  int _season = 1;
  Future<List<TmdbEpisode>>? _episodesFuture;

  TmdbItem get item => widget.item;

  @override
  void initState() {
    super.initState();
    _future = TmdbClient.instance.detail(item.mediaType, item.id);
    _libraryItem = LibraryMatcher.instance.match(item);
    if (_libraryItem != null) {
      // 索引条目属于 LibraryMatcher 加载时那台服务器，未必是当前激活的。
      _libraryServerId = LibraryMatcher.instance.server?.id;
    }
    _searchedServers = widget.searchedServers;
    _failedServers = widget.failedServers;
    if (_libraryItem == null && _searchedServers == null) {
      _searchLibrary();
    }
    WatchlistStore.instance.revision.addListener(_onWatchlistChanged);
  }

  @override
  void dispose() {
    WatchlistStore.instance.revision.removeListener(_onWatchlistChanged);
    super.dispose();
  }

  /// 直接搜全部服务器确认库里有没有这部。
  Future<void> _searchLibrary() async {
    setState(() => _searchingLibrary = true);
    final result = await LibraryMatcher.instance.searchAllServers(item);
    if (!mounted) return;
    setState(() {
      _searchingLibrary = false;
      _searchedServers = result.searched;
      _failedServers = result.failed;
      if (result.item != null) {
        _libraryItem = result.item;
        _libraryServerName = result.server?.name;
        _libraryServerId = result.server?.id;
      }
    });
  }

  /// 打开库内详情：命中在别的服务器上就先切 activeServer，
  /// 否则详情页会用当前服务器去拉这个 id（串台/加载失败）。
  Future<void> _openLibrary() async {
    final libraryItem = _libraryItem;
    if (libraryItem == null) return;
    final serverId = _libraryServerId;
    if (serverId != null &&
        EmbyService.instance.activeServer?.id != serverId &&
        EmbyService.instance.servers.any((s) => s.id == serverId)) {
      await EmbyService.instance.setActive(serverId);
    }
    if (!mounted) return;
    await context.pushNamed('/emby/detail', arguments: libraryItem);
  }

  void _onWatchlistChanged() {
    if (mounted) setState(() {});
  }

  void _loadEpisodes(int season) {
    setState(() {
      _season = season;
      _episodesFuture = TmdbClient.instance.seasonEpisodes(item.id, season);
    });
  }

  Future<void> _toggleWatchlist() async {
    final added = await WatchlistStore.instance.toggleTmdb(item);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(added ? '已收进想看票根' : '已从想看票根移除')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: LuColors.page(context),
      body: FutureBuilder<TmdbDetail>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return _shell(
              child: const Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.hasError || !snapshot.hasData) {
            final error = snapshot.error;
            return _shell(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        error is TmdbNotConfiguredException
                            ? 'TMDB 连接不可用，可在连接设置里检查'
                            : '详情加载失败',
                        style: LuText.section(context),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '$error',
                        textAlign: TextAlign.center,
                        style: LuText.rowSub(context),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => setState(() {
                          _future = TmdbClient.instance.detail(
                            item.mediaType,
                            item.id,
                            forceRefresh: true,
                          );
                        }),
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }
          return _content(snapshot.data!);
        },
      ),
    );
  }

  Widget _shell({required Widget child}) {
    return SafeArea(
      child: Column(
        children: [
          _topBar(),
          Expanded(child: child),
        ],
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      child: Row(
        children: [
          LuAdaptiveIconButton(
            icon: Icons.arrow_back_ios_new_rounded,
            semanticLabel: '返回',
            onTap: () => Navigator.of(context).maybePop(),
          ),
          const Spacer(),
          LuAdaptiveIconButton(
            icon: WatchlistStore.instance.containsTmdb(item)
                ? Icons.confirmation_number_rounded
                : Icons.confirmation_number_outlined,
            semanticLabel: '想看票根',
            onTap: _toggleWatchlist,
          ),
        ],
      ),
    );
  }

  Widget _content(TmdbDetail detail) {
    final detailItem = detail.item;
    final inWatchlist = WatchlistStore.instance.containsTmdb(item);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _hero(detail)),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detailItem.title,
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: LuColors.ink(context),
                  ),
                ),
                if (detailItem.originalTitle.isNotEmpty &&
                    detailItem.originalTitle != detailItem.title)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      detailItem.originalTitle,
                      style: LuText.rowSub(context),
                    ),
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    LuAdaptiveChip(label: detailItem.metaLine),
                    if (detail.runtimeMinutes != null)
                      LuAdaptiveChip(label: '${detail.runtimeMinutes} 分钟'),
                    for (final genre in detail.genres.take(4))
                      LuAdaptiveChip(label: genre.name),
                    if (detail.status.isNotEmpty)
                      LuAdaptiveChip(label: detail.status),
                  ],
                ),
                if (detail.tagline.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    detail.tagline,
                    style: TextStyle(
                      fontSize: 14,
                      fontStyle: FontStyle.italic,
                      color: LuColors.ink2(context),
                    ),
                  ),
                ],
                if (detailItem.overview.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    detailItem.overview,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.6,
                      color: LuColors.ink2(context),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: _libraryItem != null
                          ? FilledButton.icon(
                              onPressed: _openLibrary,
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text(
                                _libraryServerName == null
                                    ? '已在库 · 打开播放'
                                    : '已在库 · $_libraryServerName 打开播放',
                              ),
                            )
                          : FilledButton.icon(
                              onPressed: _toggleWatchlist,
                              icon: Icon(
                                inWatchlist
                                    ? Icons.check_rounded
                                    : Icons.confirmation_number_outlined,
                              ),
                              label: Text(inWatchlist ? '已在想看票根' : '收一张想看票'),
                            ),
                    ),
                    if (detail.trailer != null) ...[
                      const SizedBox(width: 10),
                      OutlinedButton.icon(
                        onPressed: () => launchUrl(
                          Uri.parse(detail.trailer!.watchUrl!),
                          mode: LaunchMode.externalApplication,
                        ),
                        icon: const Icon(Icons.movie_outlined, size: 18),
                        label: const Text('预告'),
                      ),
                    ],
                  ],
                ),
                if (_libraryItem == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      children: [
                        Icon(
                          _searchingLibrary
                              ? Icons.search_rounded
                              : Icons.cloud_off_outlined,
                          size: 15,
                          color: LuColors.ink3(context),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _searchingLibrary
                                ? '正在搜你的服务器…'
                                : _searchedServers == null
                                ? '还没确认库里有没有这部'
                                : _searchedServers == 0
                                ? '还没导入服务器，导入后点影片就能直接搜库播放'
                                : '媒体库里还没有这部作品（已搜 $_searchedServers 台服务器）'
                                      '${_failedServers > 0 ? '（$_failedServers 台没连上）' : ''}',
                            style: LuText.count(context),
                          ),
                        ),
                        if (!_searchingLibrary)
                          TextButton(
                            onPressed: _searchLibrary,
                            child: const Text('再搜一次'),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (detail.cast.isNotEmpty) ...[
          _sectionHead('演员'),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 132,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: detail.cast.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final member = detail.cast[index];
                  return SizedBox(
                    width: 68,
                    child: Column(
                      children: [
                        CircleAvatar(
                          radius: 30,
                          backgroundColor: LuColors.capsule(context),
                          backgroundImage: member.profileUrl == null
                              ? null
                              : CachedNetworkImageProvider(member.profileUrl!),
                          child: member.profileUrl == null
                              ? Text(
                                  member.name.isEmpty
                                      ? '?'
                                      : member.name.characters.first,
                                )
                              : null,
                        ),
                        const SizedBox(height: 7),
                        Text(
                          member.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: LuColors.ink(context),
                          ),
                        ),
                        if (member.character.isNotEmpty)
                          Text(
                            member.character,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: LuText.count(context),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
        if (item.mediaType == TmdbMediaType.tv &&
            detail.seasons.isNotEmpty) ...[
          _sectionHead('季与集'),
          SliverToBoxAdapter(child: _seasons(detail)),
        ],
        if (detail.crew.isNotEmpty) ...[
          _sectionHead('工作人员'),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 132,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: detail.crew.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final member = detail.crew[index];
                  return SizedBox(
                    width: 68,
                    child: Column(
                      children: [
                        CircleAvatar(
                          radius: 30,
                          backgroundColor: LuColors.capsule(context),
                          backgroundImage: member.profileUrl == null
                              ? null
                              : CachedNetworkImageProvider(member.profileUrl!),
                          child: member.profileUrl == null
                              ? Text(
                                  member.name.isEmpty
                                      ? '?'
                                      : member.name.characters.first,
                                )
                              : null,
                        ),
                        const SizedBox(height: 7),
                        Text(
                          member.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: LuColors.ink(context),
                          ),
                        ),
                        if (member.character.isNotEmpty)
                          Text(
                            member.character,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: LuText.count(context),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
        if (detail.backdropPaths.length > 1) ...[
          _sectionHead('剧照 · ${detail.backdropPaths.length} 张'),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: detail.backdropPaths.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, index) => ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: CachedNetworkImage(
                    imageUrl:
                        tmdbImageUrl(
                          detail.backdropPaths[index],
                          size: 'w780',
                        ) ??
                        '',
                    width: 213,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
          ),
        ],
        if (detail.similar.isNotEmpty) ...[
          _sectionHead('相似推荐'),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                itemCount: detail.similar.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final similar = detail.similar[index];
                  return TmdbPosterCard(
                    item: similar,
                    inLibrary: LibraryMatcher.instance.isInLibrary(similar),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TmdbDetailPage(item: similar),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 36)),
      ],
    );
  }

  Widget _hero(TmdbDetail detail) {
    final backdrop = detail.item.backdropUrl;
    return Stack(
      children: [
        AspectRatio(
          aspectRatio: 16 / 10,
          child: backdrop == null
              ? Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF2B3A55), Color(0xFF6B4E8E)],
                    ),
                  ),
                )
              : CachedNetworkImage(
                  imageUrl: backdrop,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) =>
                      Container(color: const Color(0xFF2B3A55)),
                ),
        ),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.25),
                  Colors.transparent,
                  LuColors.page(context),
                ],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
        ),
        SafeArea(bottom: false, child: _topBar()),
        if (detail.logoUrl != null)
          Positioned(
            left: 20,
            right: 20,
            bottom: 14,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240, maxHeight: 84),
                child: CachedNetworkImage(
                  imageUrl: detail.logoUrl!,
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomLeft,
                  errorWidget: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _sectionHead(String title) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
        child: Text(title, style: LuText.section(context)),
      ),
    );
  }

  Widget _seasons(TmdbDetail detail) {
    final seasons = detail.seasons.where((s) => s.seasonNumber > 0).toList()
      ..sort((a, b) => a.seasonNumber.compareTo(b.seasonNumber));
    if (seasons.isEmpty) return const SizedBox.shrink();
    if (_episodesFuture == null) {
      // 首帧后加载默认季（最后一季优先，追更的人最关心新集）。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _episodesFuture == null) {
          _loadEpisodes(seasons.last.seasonNumber);
        }
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: seasons.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final season = seasons[index];
              return LuAdaptiveChip(
                label: '第 ${season.seasonNumber} 季 · ${season.episodeCount} 集',
                selected: season.seasonNumber == _season,
                onTap: () => _loadEpisodes(season.seasonNumber),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        if (_episodesFuture == null)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          FutureBuilder<List<TmdbEpisode>>(
            future: _episodesFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (snapshot.hasError) {
                return DiscoverInlineError(
                  message: '集列表加载失败：${snapshot.error}',
                  onRetry: () => _loadEpisodes(_season),
                );
              }
              final episodes = snapshot.data ?? const <TmdbEpisode>[];
              final today = DateTime.now();
              return Column(
                children: [
                  for (final episode in episodes)
                    ListTile(
                      dense: true,
                      leading: Text(
                        episode.code,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: LuColors.ink3(context),
                        ),
                      ),
                      title: Text(
                        episode.name.isEmpty
                            ? '第 ${episode.episodeNumber} 集'
                            : episode.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        [
                          if (episode.airDate != null)
                            '${episode.airDate!.year}-${episode.airDate!.month.toString().padLeft(2, '0')}-${episode.airDate!.day.toString().padLeft(2, '0')}',
                          if (episode.runtimeMinutes != null)
                            '${episode.runtimeMinutes} 分钟',
                        ].join(' · '),
                      ),
                      trailing:
                          episode.airDate != null &&
                              episode.airDate!.isAfter(today)
                          ? const Chip(
                              label: Text('未播', style: TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                            )
                          : null,
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}
