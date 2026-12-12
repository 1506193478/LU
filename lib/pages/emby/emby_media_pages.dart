import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:media_kit/media_kit.dart';

import 'package:XL/bean/widget/error_widget.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/emby/emby_badges.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/pages/emby/emby_widgets.dart';
import 'package:XL/pages/emby/player/emby_player_args.dart';
import 'package:XL/request/clients/emby_client.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/theme/rex_design.dart';

/// Emby 直播 / 音乐 / 有声书页面。
///
/// 以前客户端只认 Movie/Series/BoxSet/Video，这三类库在首页被过滤掉、
/// 点进去也是空的（库页写死 Series,Movie）。这里补齐：
/// - 直播：`/LiveTv/Channels` + `/LiveTv/Programs`，点频道开直播流
///   后复用现有视频播放器（directUrl + isLive 标志）；
/// - 音乐：专辑 / 歌手 / 歌曲 / 歌单，点歌进音频播放页；
/// - 有声书：列表 + 章节 / 分段 + 续播，音频播放页带倍速和睡眠定时。
///
/// 音频不用视频播放器：它走 `/Videos` 解析地址，音频条目会 404，
/// 而且没有倍速记忆 / 睡眠定时的合适位置。音频页自己用 media_kit，
/// 并按 Sessions/Playing 上报进度，有声书续播靠服务端那份记录。

String _img(EmbyServer server, EmbyItem item, {int maxHeight = 400}) {
  // 歌曲自己常常没封面，封面挂在专辑上。
  final hasOwn = (item.primaryImageTag ?? '').isNotEmpty;
  final albumId = item.albumId;
  return embyImageUrl(
    serverUrl: server.url,
    itemId: !hasOwn && albumId != null && albumId.isNotEmpty
        ? albumId
        : item.id,
    accessToken: server.accessToken,
    maxHeight: maxHeight,
    tag: hasOwn ? item.primaryImageTag : null,
  );
}

String embyDurationLabel(Duration? duration) {
  if (duration == null || duration <= Duration.zero) return '';
  final hours = duration.inHours;
  final minutes = duration.inMinutes % 60;
  final seconds = duration.inSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

Future<EmbyServer?> _resolveServer([EmbyServer? server]) async {
  if (server != null) return server;
  final service = EmbyService.instance;
  await service.load();
  return service.activeServer;
}

/// 打开一个直播 / 音乐 / 有声书条目。处理了返回 true；
/// 影视条目返回 false，调用方走原来的详情 / 播放路径。
Future<bool> openEmbyMediaItem(
  BuildContext context,
  EmbyItem item, {
  EmbyServer? server,
}) async {
  if (!item.isLiveChannel &&
      !item.isAudioPlayable &&
      !item.isAudioContainer &&
      !item.isBook) {
    return false;
  }
  final resolved = await _resolveServer(server);
  if (resolved == null || !context.mounted) return true;
  if (item.isLiveChannel) {
    await playLiveChannel(context, resolved, item);
  } else if (item.isAudioBook) {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbyAudiobookPage(server: resolved, item: item),
      ),
    );
  } else if (item.isSong) {
    await openAudioQueue(context, resolved, [item], 0);
  } else if (item.isBook) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text('这是电子书，LU 还不能打开阅读；有声书可以正常播放'),
        behavior: SnackBarBehavior.floating,
      ),
    );
  } else {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmbyAudioContainerPage(server: resolved, item: item),
      ),
    );
  }
  return true;
}

/// 点频道起播：先开直播流拿到带 LiveStreamId 的 HLS 地址，
/// 再把地址塞进条目的 directUrl 交给现有视频播放器。
/// 频道条目清掉续播位置——直播没有「上次看到哪」。
Future<void> playLiveChannel(
  BuildContext context,
  EmbyServer server,
  EmbyItem channel,
) async {
  final client = EmbyService.instance.clientFor(server);
  ({String url, String? mediaSourceId, String? liveStreamId}) stream;
  try {
    stream = await client.openLiveStream(
      userId: server.userId,
      channelId: channel.id,
    );
  } catch (e) {
    KazumiLogger().w('Emby live: open stream failed', error: e);
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('直播打开失败：${embyErrorMessage(e)}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    return;
  }
  if (!context.mounted) {
    await client.closeLiveStream(stream.liveStreamId);
    return;
  }
  final program = channel.currentProgram?.name.trim() ?? '';
  try {
    await context.pushNamed(
      '/emby/player',
      arguments: EmbyPlaybackLaunch(
        server: server,
        title: program.isEmpty ? channel.name : '${channel.name} · $program',
        episodes: [
          channel.copyWith(
            directUrl: stream.url,
            clearPlaybackPosition: true,
          ),
        ],
        isLive: true,
      ),
    );
  } finally {
    // 不关的话服务端调谐器一直被占着，下一路直播可能开不出来。
    await client.closeLiveStream(stream.liveStreamId);
  }
}

Future<void> openAudioQueue(
  BuildContext context,
  EmbyServer server,
  List<EmbyItem> queue,
  int index, {
  Duration? startPosition,
}) async {
  if (queue.isEmpty) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => EmbyAudioPlayerPage(
        server: server,
        queue: queue,
        initialIndex: index.clamp(0, queue.length - 1),
        startPosition: startPosition,
      ),
    ),
  );
}

// ------------------------------------------------------------------ 通用小件

class _SquareCover extends StatelessWidget {
  const _SquareCover({
    required this.server,
    required this.item,
    required this.size,
    required this.fallbackIcon,
  });

  final EmbyServer server;
  final EmbyItem item;
  final double size;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: p.surfaceSunken,
              child: Icon(fallbackIcon, size: size * 0.42, color: p.inkTertiary),
            ),
            EmbyImage(
              url: _img(server, item, maxHeight: 400),
              headers: embyAuthHeaders(server),
            ),
          ],
        ),
      ),
    );
  }
}

class _MediaRow extends StatelessWidget {
  const _MediaRow({
    required this.server,
    required this.item,
    required this.fallbackIcon,
    this.subtitle,
    this.trailing,
    this.progress,
    required this.onTap,
  });

  final EmbyServer server;
  final EmbyItem item;
  final IconData fallbackIcon;
  final String? subtitle;
  final Widget? trailing;

  /// 0~1，贴在行底部的细进度条（当前节目 / 有声书进度）。
  final double? progress;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    final sub = subtitle ?? item.cardSubtitle;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _SquareCover(
                    server: server,
                    item: item,
                    size: 52,
                    fallbackIcon: fallbackIcon,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: RexText.bodyStrong.copyWith(
                            color: p.inkPrimary,
                          ),
                        ),
                        if (sub.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            sub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RexText.caption.copyWith(
                              color: p.inkSecondary,
                            ),
                          ),
                        ],
                        if (embyBadgesFor(item).isNotEmpty) ...[
                          const SizedBox(height: 3),
                          EmbyBadgeRow(
                            badges: embyBadgesFor(item),
                            alignment: WrapAlignment.start,
                            onDark: p.isDark,
                            maxCount: 4,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) trailing!,
                ],
              ),
              if (progress != null && progress! > 0) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: progress!.clamp(0.0, 1.0),
                    minHeight: 3,
                    backgroundColor: p.surfaceSunken,
                    color: p.accent,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyMedia extends StatelessWidget {
  const _EmptyMedia({
    required this.title,
    required this.message,
    required this.icon,
    required this.onRetry,
  });

  final String title;
  final String message;
  final IconData icon;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: GeneralErrorWidget(
        title: title,
        errMsg: message,
        icon: icon,
        onRetry: onRetry,
      ),
    );
  }
}

IconData embyMediaFallbackIcon(EmbyItem item) {
  if (item.isLiveChannel) return Icons.live_tv_rounded;
  if (item.isMusicArtist) return Icons.person_rounded;
  if (item.isPlaylist) return Icons.queue_music_rounded;
  if (item.isAudioBook || item.isBook) return Icons.headphones_rounded;
  return Icons.music_note_rounded;
}

// ------------------------------------------------------------------ 直播

/// 直播频道页：频道台标 + 当前节目 + 下一档，点频道直接播。
class EmbyLiveTvPage extends StatefulWidget {
  const EmbyLiveTvPage({super.key, this.library, this.server});

  final EmbyLibrary? library;
  final EmbyServer? server;

  @override
  State<EmbyLiveTvPage> createState() => _EmbyLiveTvPageState();
}

class _EmbyLiveTvPageState extends State<EmbyLiveTvPage> {
  bool _loading = true;
  String _error = '';
  EmbyServer? _server;
  List<EmbyItem> _channels = const [];

  /// channelId → (当前节目, 下一档)
  Map<String, (EmbyProgram?, EmbyProgram?)> _guide = const {};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final server = await _resolveServer(widget.server);
      if (server == null) {
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '还没有添加 Emby 服务器';
          });
        }
        return;
      }
      final client = EmbyService.instance.clientFor(server);
      final channels = await client.fetchLiveChannels(userId: server.userId);
      // 节目单是锦上添花：拿不到就只显示频道自带的当前节目。
      var guide = <String, (EmbyProgram?, EmbyProgram?)>{};
      if (channels.isNotEmpty) {
        try {
          final now = DateTime.now();
          final programs = await client.fetchPrograms(
            userId: server.userId,
            channelIds: [for (final c in channels) c.id],
            from: now.subtract(const Duration(hours: 6)),
            to: now.add(const Duration(hours: 12)),
          );
          guide = _buildGuide(channels, programs, now);
        } catch (e) {
          KazumiLogger().w('Emby live: guide failed', error: e);
        }
      }
      if (!mounted) return;
      setState(() {
        _server = server;
        _channels = channels;
        _guide = guide;
        _loading = false;
      });
    } catch (e) {
      KazumiLogger().w('Emby live: channels failed', error: e);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = embyErrorMessage(e);
      });
    }
  }

  Map<String, (EmbyProgram?, EmbyProgram?)> _buildGuide(
    List<EmbyItem> channels,
    List<EmbyProgram> programs,
    DateTime now,
  ) {
    final byChannel = <String, List<EmbyProgram>>{};
    for (final program in programs) {
      final channelId = program.channelId;
      if (channelId == null || channelId.isEmpty) continue;
      byChannel.putIfAbsent(channelId, () => []).add(program);
    }
    final guide = <String, (EmbyProgram?, EmbyProgram?)>{};
    for (final channel in channels) {
      final list = byChannel[channel.id] ?? const <EmbyProgram>[];
      EmbyProgram? current;
      EmbyProgram? next;
      for (final program in list) {
        if (program.isOnAir) {
          current = program;
        } else if (program.startDate != null &&
            program.startDate!.isAfter(now) &&
            (next == null ||
                program.startDate!.isBefore(next.startDate!))) {
          next = program;
        }
      }
      guide[channel.id] = (current ?? channel.currentProgram, next);
    }
    return guide;
  }

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    return EmbyPageShell(
      title: widget.library?.name ?? '直播',
      subtitle: _channels.isEmpty ? null : '${_channels.length} 个频道',
      actions: [
        RexIconButton(
          icon: Icons.refresh_rounded,
          iconSize: 18,
          size: 36,
          glass: false,
          tooltip: '刷新',
          onTap: _reload,
        ),
      ],
      body: _buildBody(p),
    );
  }

  Widget _buildBody(RexPalette p) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error.isNotEmpty) {
      return _EmptyMedia(
        title: '直播加载失败',
        message: '$_error\n\n直播需要 Emby Premiere，并在服务端配置好直播源'
            '（M3U / 调谐器）与节目单，账号也要有直播权限。',
        icon: Icons.live_tv_rounded,
        onRetry: _reload,
      );
    }
    final server = _server;
    if (_channels.isEmpty || server == null) {
      return _EmptyMedia(
        title: '服务器未开启直播',
        message: '这台服务器没有可看的直播频道。直播需要 Emby Premiere，'
            '并在服务端添加直播源（M3U / 调谐器）和节目单，'
            '同时确认当前账号有直播权限。',
        icon: Icons.live_tv_outlined,
        onRetry: _reload,
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 28),
        itemCount: _channels.length,
        separatorBuilder: (_, _) =>
            Divider(height: 1, indent: 80, color: p.hairline),
        itemBuilder: (context, index) {
          final channel = _channels[index];
          final (current, next) =
              _guide[channel.id] ?? (channel.currentProgram, null);
          final number = channel.channelNumber?.trim() ?? '';
          final subtitle = [
            if (current != null && current.name.isNotEmpty)
              '${current.timeLabel.isEmpty ? '' : '${current.timeLabel} '}'
                  '${current.name}',
            if (next != null && next.name.isNotEmpty) '下一档 ${next.name}',
          ].join(' · ');
          return _MediaRow(
            server: server,
            item: channel,
            fallbackIcon: Icons.live_tv_rounded,
            subtitle: subtitle.isEmpty ? '直播频道' : subtitle,
            progress: current?.progress,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (number.isNotEmpty)
                  Text(
                    number,
                    style: RexText.caption.copyWith(color: p.inkTertiary),
                  ),
                const SizedBox(width: 6),
                Icon(Icons.play_circle_fill_rounded,
                    size: 26, color: p.accent),
              ],
            ),
            onTap: () => playLiveChannel(context, server, channel),
          );
        },
      ),
    );
  }
}

// ------------------------------------------------------------------ 音乐

enum _MusicTab {
  albums('专辑'),
  artists('歌手'),
  songs('歌曲'),
  playlists('歌单');

  const _MusicTab(this.label);
  final String label;
}

/// 音乐库页：专辑 / 歌手 / 歌曲 / 歌单四页签，按需加载并缓存。
class EmbyMusicPage extends StatefulWidget {
  const EmbyMusicPage({super.key, required this.library, this.server});

  final EmbyLibrary library;
  final EmbyServer? server;

  @override
  State<EmbyMusicPage> createState() => _EmbyMusicPageState();
}

class _EmbyMusicPageState extends State<EmbyMusicPage> {
  _MusicTab _tab = _MusicTab.albums;
  EmbyServer? _server;
  final Map<_MusicTab, List<EmbyItem>> _cache = {};
  final Set<_MusicTab> _loadingTabs = {};
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load(_tab);
  }

  Future<void> _load(_MusicTab tab, {bool force = false}) async {
    if (!force && (_cache.containsKey(tab) || _loadingTabs.contains(tab))) {
      return;
    }
    setState(() {
      _loadingTabs.add(tab);
      _error = '';
    });
    try {
      final server = await _resolveServer(widget.server);
      if (server == null) throw StateError('还没有添加 Emby 服务器');
      final client = EmbyService.instance.clientFor(server);
      final List<EmbyItem> items;
      if (tab == _MusicTab.albums) {
        items = await client.fetchMusicAlbums(
          userId: server.userId,
          parentId: widget.library.id,
        );
      } else if (tab == _MusicTab.artists) {
        items = await client.fetchMusicArtists(
          userId: server.userId,
          parentId: widget.library.id,
        );
      } else if (tab == _MusicTab.songs) {
        items = await client.fetchSongs(
          userId: server.userId,
          parentId: widget.library.id,
        );
      } else {
        items = await client.fetchPlaylists(userId: server.userId);
      }
      if (!mounted) return;
      setState(() {
        _server = server;
        _cache[tab] = items;
        _loadingTabs.remove(tab);
      });
    } catch (e) {
      KazumiLogger().w('Emby music: load $tab failed', error: e);
      if (!mounted) return;
      setState(() {
        _loadingTabs.remove(tab);
        _error = embyErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    return EmbyPageShell(
      title: widget.library.name,
      actions: [
        RexIconButton(
          icon: Icons.refresh_rounded,
          iconSize: 18,
          size: 36,
          glass: false,
          tooltip: '刷新',
          onTap: () => _load(_tab, force: true),
        ),
      ],
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SegmentedButton<_MusicTab>(
              segments: [
                for (final tab in _MusicTab.values)
                  ButtonSegment(value: tab, label: Text(tab.label)),
              ],
              selected: {_tab},
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                setState(() => _tab = selection.first);
                _load(_tab);
              },
            ),
          ),
          Expanded(child: _buildTab(p)),
        ],
      ),
    );
  }

  Widget _buildTab(RexPalette p) {
    final items = _cache[_tab];
    if (items == null) {
      if (_error.isNotEmpty) {
        return _EmptyMedia(
          title: '加载失败',
          message: _error,
          icon: Icons.music_off_rounded,
          onRetry: () => _load(_tab, force: true),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    final server = _server;
    if (items.isEmpty || server == null) {
      return _EmptyMedia(
        title: '无${_tab.label}',
        message: '这个音乐库里还没有${_tab.label}。'
            '在 Emby 服务端把音乐文件放进这个库并等它扫完再回来。',
        icon: Icons.music_note_outlined,
        onRetry: () => _load(_tab, force: true),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(_tab, force: true),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 28),
        itemCount: items.length + (_tab == _MusicTab.songs ? 1 : 0),
        separatorBuilder: (_, _) =>
            Divider(height: 1, indent: 80, color: p.hairline),
        itemBuilder: (context, index) {
          if (index >= items.length) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '歌曲只显示前 ${items.length} 首，找歌请用搜索或从专辑 / 歌手进入。',
                textAlign: TextAlign.center,
                style: RexText.caption.copyWith(color: p.inkTertiary),
              ),
            );
          }
          final item = items[index];
          return _MediaRow(
            server: server,
            item: item,
            fallbackIcon: embyMediaFallbackIcon(item),
            trailing: item.isSong
                ? Text(
                    embyDurationLabel(item.runTime),
                    style: RexText.caption.copyWith(color: p.inkTertiary),
                  )
                : Icon(Icons.chevron_right_rounded,
                    size: 20, color: p.inkTertiary),
            onTap: () {
              if (item.isSong) {
                // 队列就是当前歌曲列表，播完自动下一首。
                openAudioQueue(context, server, items, index);
              } else {
                openEmbyMediaItem(context, item, server: server);
              }
            },
          );
        },
      ),
    );
  }
}

// ------------------------------------------------------------------ 有声书

/// 有声书库页（books 库也走这里，电子书会标注且不可播）。
class EmbyAudiobooksPage extends StatefulWidget {
  const EmbyAudiobooksPage({super.key, required this.library, this.server});

  final EmbyLibrary library;
  final EmbyServer? server;

  @override
  State<EmbyAudiobooksPage> createState() => _EmbyAudiobooksPageState();
}

class _EmbyAudiobooksPageState extends State<EmbyAudiobooksPage> {
  bool _loading = true;
  String _error = '';
  EmbyServer? _server;
  List<EmbyItem> _items = const [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final server = await _resolveServer(widget.server);
      if (server == null) throw StateError('还没有添加 Emby 服务器');
      final items =
          await EmbyService.instance.clientFor(server).fetchAudiobooks(
                userId: server.userId,
                parentId: widget.library.id,
                includeBooks: widget.library.isBooks,
              );
      if (!mounted) return;
      setState(() {
        _server = server;
        _items = items;
        _loading = false;
      });
    } catch (e) {
      KazumiLogger().w('Emby audiobooks: load failed', error: e);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = embyErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    return EmbyPageShell(
      title: widget.library.name,
      subtitle: _items.isEmpty ? null : '共 ${_items.length} 本',
      actions: [
        RexIconButton(
          icon: Icons.refresh_rounded,
          iconSize: 18,
          size: 36,
          glass: false,
          tooltip: '刷新',
          onTap: _reload,
        ),
      ],
      body: _buildBody(p),
    );
  }

  Widget _buildBody(RexPalette p) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error.isNotEmpty) {
      return _EmptyMedia(
        title: '加载失败',
        message: _error,
        icon: Icons.headphones_rounded,
        onRetry: _reload,
      );
    }
    final server = _server;
    if (_items.isEmpty || server == null) {
      return _EmptyMedia(
        title: '无有声书',
        message: '这个库里还没有有声书。在 Emby 服务端确认库类型是'
            '「有声书 / Audiobooks」并等它扫完再回来。',
        icon: Icons.headphones_outlined,
        onRetry: _reload,
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 8, bottom: 28),
        itemCount: _items.length,
        separatorBuilder: (_, _) =>
            Divider(height: 1, indent: 80, color: p.hairline),
        itemBuilder: (context, index) {
          final item = _items[index];
          final resume = item.resumePosition;
          final subtitle = [
            if (item.isBook) '电子书',
            if (item.artistLine.isNotEmpty) item.artistLine,
            if (item.runTime != null) embyDurationLabel(item.runTime),
            if (resume != null && item.isInProgress)
              '听到 ${embyDurationLabel(resume)}',
          ].join(' · ');
          return _MediaRow(
            server: server,
            item: item,
            fallbackIcon: Icons.headphones_rounded,
            subtitle: subtitle,
            progress: item.isInProgress ? item.watchedRatio : null,
            trailing: Icon(
              item.isBook
                  ? Icons.menu_book_outlined
                  : Icons.chevron_right_rounded,
              size: 20,
              color: p.inkTertiary,
            ),
            onTap: () => openEmbyMediaItem(context, item, server: server),
          );
        },
      ),
    );
  }
}

/// 专辑 / 歌手 / 歌单的列表页：专辑和歌单列曲目，歌手列专辑。
class EmbyAudioContainerPage extends StatefulWidget {
  const EmbyAudioContainerPage({
    super.key,
    required this.server,
    required this.item,
  });

  final EmbyServer server;
  final EmbyItem item;

  @override
  State<EmbyAudioContainerPage> createState() =>
      _EmbyAudioContainerPageState();
}

class _EmbyAudioContainerPageState extends State<EmbyAudioContainerPage> {
  bool _loading = true;
  String _error = '';
  List<EmbyItem> _items = const [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final client = EmbyService.instance.clientFor(widget.server);
      final item = widget.item;
      final items = item.isMusicArtist
          ? await client.fetchArtistAlbums(
              userId: widget.server.userId,
              artistId: item.id,
            )
          : item.isPlaylist
              ? await client.fetchPlaylistItems(
                  userId: widget.server.userId,
                  playlistId: item.id,
                )
              : await client.fetchAudioChildren(
                  userId: widget.server.userId,
                  parentId: item.id,
                );
      if (!mounted) return;
      setState(() {
        _items = items;
        _loading = false;
      });
    } catch (e) {
      KazumiLogger().w('Emby audio container: load failed', error: e);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = embyErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    final item = widget.item;
    final playable = _items.where((i) => i.isAudioPlayable).toList();
    return EmbyPageShell(
      title: item.name,
      subtitle: item.cardSubtitle.isEmpty ? null : item.cardSubtitle,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty
              ? _EmptyMedia(
                  title: '加载失败',
                  message: _error,
                  icon: Icons.music_off_rounded,
                  onRetry: _reload,
                )
              : _items.isEmpty
                  ? _EmptyMedia(
                      title: '这里是空的',
                      message: '服务端没有返回条目，可能还没扫完库。',
                      icon: Icons.music_note_outlined,
                      onRetry: _reload,
                    )
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 28),
                      children: [
                        if (playable.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                            child: FilledButton.icon(
                              onPressed: () => openAudioQueue(
                                  context, widget.server, playable, 0),
                              icon: const Icon(Icons.play_arrow_rounded),
                              label: Text('播放全部（${playable.length}）'),
                            ),
                          ),
                        for (var i = 0; i < _items.length; i++) ...[
                          if (i > 0)
                            Divider(height: 1, indent: 80, color: p.hairline),
                          _MediaRow(
                            server: widget.server,
                            item: _items[i],
                            fallbackIcon:
                                embyMediaFallbackIcon(_items[i]),
                            trailing: _items[i].isAudioPlayable
                                ? Text(
                                    embyDurationLabel(_items[i].runTime),
                                    style: RexText.caption
                                        .copyWith(color: p.inkTertiary),
                                  )
                                : Icon(Icons.chevron_right_rounded,
                                    size: 20, color: p.inkTertiary),
                            onTap: () {
                              final tapped = _items[i];
                              if (tapped.isAudioPlayable &&
                                  !tapped.isAudioBook) {
                                openAudioQueue(
                                  context,
                                  widget.server,
                                  playable,
                                  playable
                                      .indexWhere((t) => t.id == tapped.id)
                                      .clamp(0, playable.length - 1),
                                );
                              } else {
                                openEmbyMediaItem(context, tapped,
                                    server: widget.server);
                              }
                            },
                          ),
                        ],
                      ],
                    ),
    );
  }
}

/// 有声书详情：封面 / 简介 / 章节或分段 / 续播按钮。
class EmbyAudiobookPage extends StatefulWidget {
  const EmbyAudiobookPage({
    super.key,
    required this.server,
    required this.item,
  });

  final EmbyServer server;
  final EmbyItem item;

  @override
  State<EmbyAudiobookPage> createState() => _EmbyAudiobookPageState();
}

class _EmbyAudiobookPageState extends State<EmbyAudiobookPage> {
  bool _loading = true;
  EmbyItem? _detail;
  List<EmbyItem> _parts = const [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final client = EmbyService.instance.clientFor(widget.server);
    EmbyItem? detail;
    var parts = <EmbyItem>[];
    try {
      detail = await client.fetchItemDetail(
        userId: widget.server.userId,
        itemId: widget.item.id,
      );
    } catch (e) {
      KazumiLogger().w('Emby audiobook: detail failed', error: e);
    }
    try {
      // 多文件有声书：书是容器，子项是分段；单文件时这里通常为空，
      // 章节走 detail.chapters。
      parts = await client.fetchAudioChildren(
        userId: widget.server.userId,
        parentId: widget.item.id,
      );
      // 子项就是自己或只有一段时按单文件处理，避免多一层列表。
      if (parts.length == 1 && parts.first.id == widget.item.id) {
        parts = const [];
      }
    } catch (e) {
      KazumiLogger().w('Emby audiobook: parts failed', error: e);
    }
    if (!mounted) return;
    setState(() {
      _detail = detail;
      _parts = parts;
      _loading = false;
    });
  }

  EmbyItem get _book => _detail ?? widget.item;

  void _play({int partIndex = 0, Duration? startPosition}) {
    if (_parts.isNotEmpty) {
      openAudioQueue(context, widget.server, _parts, partIndex,
          startPosition: startPosition);
    } else {
      openAudioQueue(context, widget.server, [_book], 0,
          startPosition: startPosition);
    }
  }

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    final book = _book;
    final resume = book.resumePosition;
    final chapters = book.chapters;
    return EmbyPageShell(
      title: book.name,
      subtitle: book.artistLine.isEmpty ? '有声书' : book.artistLine,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                Center(
                  child: _SquareCover(
                    server: widget.server,
                    item: book,
                    size: 180,
                    fallbackIcon: Icons.headphones_rounded,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _play(),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(
                          resume != null && book.isInProgress
                              ? '继续听 ${embyDurationLabel(resume)}'
                              : '开始听',
                        ),
                      ),
                    ),
                    if (resume != null && book.isInProgress) ...[
                      const SizedBox(width: 10),
                      OutlinedButton(
                        onPressed: () =>
                            _play(startPosition: Duration.zero),
                        child: const Text('从头听'),
                      ),
                    ],
                  ],
                ),
                if ((book.overview ?? '').trim().isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    book.overview!.trim(),
                    style: RexText.body.copyWith(color: p.inkSecondary),
                  ),
                ],
                if (_parts.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('分段（${_parts.length}）',
                      style:
                          RexText.headline.copyWith(color: p.inkPrimary)),
                  const SizedBox(height: 6),
                  for (var i = 0; i < _parts.length; i++)
                    _MediaRow(
                      server: widget.server,
                      item: _parts[i],
                      fallbackIcon: Icons.headphones_rounded,
                      subtitle: [
                        if (_parts[i].resumePosition != null &&
                            _parts[i].isInProgress)
                          '听到 ${embyDurationLabel(_parts[i].resumePosition)}',
                        embyDurationLabel(_parts[i].runTime),
                      ].where((s) => s.isNotEmpty).join(' · '),
                      progress: _parts[i].isInProgress
                          ? _parts[i].watchedRatio
                          : null,
                      onTap: () => _play(partIndex: i),
                    ),
                ] else if (chapters.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Text('章节（${chapters.length}）',
                      style:
                          RexText.headline.copyWith(color: p.inkPrimary)),
                  const SizedBox(height: 6),
                  for (final chapter in chapters)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.bookmark_outline_rounded,
                          size: 20, color: p.inkTertiary),
                      title: Text(chapter.name,
                          style: RexText.body
                              .copyWith(color: p.inkPrimary)),
                      trailing: Text(
                        embyDurationLabel(chapter.start),
                        style:
                            RexText.caption.copyWith(color: p.inkTertiary),
                      ),
                      onTap: () => _play(startPosition: chapter.start),
                    ),
                ],
              ],
            ),
    );
  }
}

// ------------------------------------------------------------------ 音频播放

/// 简单音频播放页（歌曲 / 有声书共用）。
///
/// 倍速、睡眠定时、章节跳转、队列上下首；进度按 Sessions/Playing
/// 上报服务端，有声书下次打开能续播。后台播放不在这里做——
/// 退出页面即停止，和现有视频播放器的行为一致。
class EmbyAudioPlayerPage extends StatefulWidget {
  const EmbyAudioPlayerPage({
    super.key,
    required this.server,
    required this.queue,
    this.initialIndex = 0,
    this.startPosition,
  });

  final EmbyServer server;
  final List<EmbyItem> queue;
  final int initialIndex;

  /// 指定起播位置（章节跳转 / 从头听）；null 时用服务端续播位置。
  final Duration? startPosition;

  @override
  State<EmbyAudioPlayerPage> createState() => _EmbyAudioPlayerPageState();
}

class _EmbyAudioPlayerPageState extends State<EmbyAudioPlayerPage> {
  static const List<double> _speeds = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  final Player _player = Player();
  final List<StreamSubscription<dynamic>> _subscriptions = [];

  int _index = 0;
  bool _loading = true;
  bool _playing = false;
  bool _buffering = false;
  String _error = '';
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  double _speed = 1.0;
  List<EmbyChapter> _chapters = const [];

  String? _mediaSourceId;
  Timer? _progressTimer;
  Timer? _sleepTimer;
  int _sleepMinutes = 0;
  bool _sleepAtTrackEnd = false;
  bool _disposed = false;
  bool _advancing = false;

  EmbyItem get _item => widget.queue[_index];
  EmbyClient get _client => EmbyService.instance.clientFor(widget.server);

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.queue.length - 1);
    _bindStreams();
    _open(_index, startPosition: widget.startPosition);
    _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_playing) unawaited(_reportProgress());
    });
  }

  void _bindStreams() {
    void bind<T>(Stream<T> stream, void Function(T) onData) {
      _subscriptions.add(stream.listen(onData));
    }

    bind(_player.stream.position, (value) {
      if (!_disposed && mounted) setState(() => _position = value);
    });
    bind(_player.stream.duration, (value) {
      if (!_disposed && mounted) setState(() => _duration = value);
    });
    bind(_player.stream.playing, (value) {
      if (!_disposed && mounted) setState(() => _playing = value);
    });
    bind(_player.stream.buffering, (value) {
      if (!_disposed && mounted) setState(() => _buffering = value);
    });
    bind(_player.stream.completed, (value) {
      if (value) unawaited(_onCompleted());
    });
    bind(_player.stream.error, (value) {
      KazumiLogger().w('Emby audio: player error $value');
      if (!_disposed && mounted && _loading) {
        setState(() {
          _loading = false;
          _error = '音频打开失败，请检查服务器和网络后重试';
        });
      }
    });
  }

  Future<void> _open(int index, {Duration? startPosition}) async {
    if (_disposed) return;
    setState(() {
      _index = index;
      _loading = true;
      _error = '';
      _position = Duration.zero;
      _duration = _item.runTime ?? Duration.zero;
      _chapters = _item.chapters;
      _mediaSourceId = null;
    });
    // 先问 PlaybackInfo 拿真实媒体源 id（上报进度要用），
    // 顺带把有声书章节补上。拿不到也不挡播放。
    final source = await _client.fetchPlaybackInfo(
      itemId: _item.id,
      userId: widget.server.userId,
    );
    if (_disposed || !mounted) return;
    _mediaSourceId = source?.id;
    if (source != null && source.chapters.isNotEmpty) {
      _chapters = source.chapters;
    }
    final start = startPosition ??
        (_item.isInProgress ? _item.resumePosition : null) ??
        Duration.zero;
    try {
      await _player.open(
        Media(
          _client.audioStreamUrl(_item.id, mediaSourceId: _mediaSourceId),
          start: start,
          httpHeaders: {
            'X-Emby-Token': widget.server.accessToken,
            'Authorization':
                'MediaBrowser Token="${widget.server.accessToken}"',
          },
        ),
        play: true,
      );
      if (_speed != 1.0) await _player.setRate(_speed);
    } catch (e) {
      KazumiLogger().w('Emby audio: open failed', error: e);
      if (!_disposed && mounted) {
        setState(() {
          _loading = false;
          _error = '音频打开失败：${embyErrorMessage(e)}';
        });
      }
      return;
    }
    if (_disposed || !mounted) return;
    setState(() => _loading = false);
    unawaited(_reportStart(start));
  }

  Future<void> _onCompleted() async {
    if (_disposed || _advancing) return;
    await _reportStopped();
    if (_sleepAtTrackEnd) {
      _sleepAtTrackEnd = false;
      if (mounted) setState(() {});
      return;
    }
    if (_index + 1 < widget.queue.length) {
      _advancing = true;
      try {
        await _open(_index + 1);
      } finally {
        _advancing = false;
      }
    } else if (mounted) {
      setState(() => _playing = false);
    }
  }

  int get _positionTicks => _position.inMicroseconds * 10;

  Future<void> _reportStart(Duration start) async {
    final sourceId = _mediaSourceId;
    if (sourceId == null || sourceId.isEmpty) return;
    await _client.reportPlaybackStart(
      itemId: _item.id,
      mediaSourceId: sourceId,
      positionTicks: start.inMicroseconds * 10,
    );
  }

  Future<void> _reportProgress() async {
    final sourceId = _mediaSourceId;
    if (sourceId == null || sourceId.isEmpty) return;
    await _client.reportPlaybackProgress(
      itemId: _item.id,
      mediaSourceId: sourceId,
      positionTicks: _positionTicks,
      isPaused: !_playing,
    );
  }

  Future<void> _reportStopped() async {
    final sourceId = _mediaSourceId;
    if (sourceId == null || sourceId.isEmpty) return;
    await _client.reportPlaybackStopped(
      itemId: _item.id,
      mediaSourceId: sourceId,
      positionTicks: _positionTicks,
    );
  }

  void _setSleep(int minutes, {bool atTrackEnd = false}) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    setState(() {
      _sleepMinutes = minutes;
      _sleepAtTrackEnd = atTrackEnd;
    });
    if (minutes > 0) {
      _sleepTimer = Timer(Duration(minutes: minutes), () async {
        await _player.pause();
        await _reportProgress();
        if (!_disposed && mounted) setState(() => _sleepMinutes = 0);
      });
    }
  }

  Future<void> _pickSleep() async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('睡眠定时')),
            for (final minutes in [0, 15, 30, 45, 60])
              ListTile(
                leading: Icon(minutes == 0
                    ? Icons.timer_off_outlined
                    : Icons.timer_outlined),
                title: Text(minutes == 0 ? '关闭' : '$minutes 分钟后停止'),
                trailing: _sleepMinutes == minutes && !_sleepAtTrackEnd
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.of(sheetContext).pop(minutes),
              ),
            ListTile(
              leading: const Icon(Icons.skip_next_outlined),
              title: const Text('播完当前停止'),
              trailing:
                  _sleepAtTrackEnd ? const Icon(Icons.check_rounded) : null,
              onTap: () => Navigator.of(sheetContext).pop(-1),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == -1) {
      _setSleep(0, atTrackEnd: true);
    } else {
      _setSleep(choice);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _progressTimer?.cancel();
    _sleepTimer?.cancel();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    // 先上报停止位置再释放引擎；上报失败不挡退出（客户端内部已吞错）。
    unawaited(_reportStopped().whenComplete(() => _player.dispose()));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final RexPalette p = RexPalette.of(context);
    final item = _item;
    final total = _duration > Duration.zero
        ? _duration
        : (item.runTime ?? Duration.zero);
    final sleepLabel = _sleepAtTrackEnd
        ? '播完停止'
        : _sleepMinutes > 0
            ? '$_sleepMinutes 分钟'
            : '睡眠';
    return EmbyPageShell(
      title: item.isAudioBook ? '有声书' : '正在播放',
      subtitle: widget.queue.length > 1
          ? '${_index + 1} / ${widget.queue.length}'
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Center(
            child: _SquareCover(
              server: widget.server,
              item: item,
              size: 220,
              fallbackIcon: embyMediaFallbackIcon(item),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            item.name,
            textAlign: TextAlign.center,
            style: RexText.title.copyWith(color: p.inkPrimary),
          ),
          if (item.cardSubtitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.cardSubtitle,
              textAlign: TextAlign.center,
              style: RexText.body.copyWith(color: p.inkSecondary),
            ),
          ],
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              _error,
              textAlign: TextAlign.center,
              style: RexText.body.copyWith(color: p.danger),
            ),
            const SizedBox(height: 8),
            Center(
              child: OutlinedButton(
                onPressed: () => _open(_index),
                child: const Text('重试'),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Slider(
            value: total.inSeconds <= 0
                ? 0
                : (_position.inSeconds / total.inSeconds)
                    .clamp(0.0, 1.0),
            onChanged: total.inSeconds <= 0
                ? null
                : (value) {
                    final target = Duration(
                      seconds: (value * total.inSeconds).round(),
                    );
                    setState(() => _position = target);
                    unawaited(_player.seek(target));
                  },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(embyDurationLabel(_position).isEmpty
                  ? '0:00'
                  : embyDurationLabel(_position)),
              Text(embyDurationLabel(total)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: '上一首',
                iconSize: 32,
                onPressed: _index > 0
                    ? () async {
                        await _reportStopped();
                        await _open(_index - 1);
                      }
                    : null,
                icon: const Icon(Icons.skip_previous_rounded),
              ),
              IconButton(
                tooltip: '快退 15 秒',
                iconSize: 30,
                onPressed: () => unawaited(_player.seek(
                  _position - const Duration(seconds: 15) < Duration.zero
                      ? Duration.zero
                      : _position - const Duration(seconds: 15),
                )),
                icon: const Icon(Icons.replay_10_rounded),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  shape: const CircleBorder(),
                  padding: const EdgeInsets.all(18),
                ),
                onPressed: _loading
                    ? null
                    : () =>
                        unawaited(_playing ? _player.pause() : _player.play()),
                child: _loading || _buffering
                    ? const SizedBox(
                        width: 30,
                        height: 30,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        _playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 30,
                      ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: '快进 15 秒',
                iconSize: 30,
                onPressed: () => unawaited(
                    _player.seek(_position + const Duration(seconds: 15))),
                icon: const Icon(Icons.forward_10_rounded),
              ),
              IconButton(
                tooltip: '下一首',
                iconSize: 32,
                onPressed: _index + 1 < widget.queue.length
                    ? () async {
                        await _reportStopped();
                        await _open(_index + 1);
                      }
                    : null,
                icon: const Icon(Icons.skip_next_rounded),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  final next = _speeds[
                      (_speeds.indexOf(_speed) + 1) % _speeds.length];
                  setState(() => _speed = next);
                  unawaited(_player.setRate(next));
                },
                icon: const Icon(Icons.speed_rounded, size: 18),
                label: Text('${_speed.toStringAsFixed(2)}×'),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _pickSleep,
                icon: const Icon(Icons.bedtime_outlined, size: 18),
                label: Text(sleepLabel),
              ),
            ],
          ),
          if (_chapters.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('章节',
                style: RexText.headline.copyWith(color: p.inkPrimary)),
            const SizedBox(height: 6),
            for (final chapter in _chapters)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.bookmark_outline_rounded,
                    size: 20, color: p.inkTertiary),
                title: Text(chapter.name,
                    style: RexText.body.copyWith(color: p.inkPrimary)),
                trailing: Text(
                  embyDurationLabel(chapter.start),
                  style: RexText.caption.copyWith(color: p.inkTertiary),
                ),
                onTap: () => unawaited(_player.seek(chapter.start)),
              ),
          ],
          if (widget.queue.length > 1) ...[
            const SizedBox(height: 24),
            Text('播放列表',
                style: RexText.headline.copyWith(color: p.inkPrimary)),
            const SizedBox(height: 6),
            for (var i = 0; i < widget.queue.length; i++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  i == _index
                      ? Icons.equalizer_rounded
                      : Icons.music_note_outlined,
                  size: 20,
                  color: i == _index ? p.accent : p.inkTertiary,
                ),
                title: Text(
                  widget.queue[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: RexText.body.copyWith(
                    color: i == _index ? p.accent : p.inkPrimary,
                  ),
                ),
                subtitle: widget.queue[i].cardSubtitle.isEmpty
                    ? null
                    : Text(widget.queue[i].cardSubtitle,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Text(
                  embyDurationLabel(widget.queue[i].runTime),
                  style: RexText.caption.copyWith(color: p.inkTertiary),
                ),
                onTap: i == _index
                    ? null
                    : () async {
                        await _reportStopped();
                        await _open(i);
                      },
              ),
          ],
        ],
      ),
    );
  }
}
