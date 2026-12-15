import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/error_widget.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/pages/emby/emby_audio_engine.dart';
import 'package:XL/pages/emby/emby_media_pages.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/pages/emby/emby_widgets.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/logging/logger.dart';
import 'package:XL/services/storage/storage.dart';
import 'package:XL/theme/rex_design.dart';

/// 直播 / 音乐 / 电台 / 有声书专用 UI（Clara 确认方案）。
///
/// 逻辑：这几个页面是给一台有对应资源的 Emby 服务器用的。
/// 服务器检索到哪类资源，胶囊才出现哪类入口；普通 Emby 只有
/// 影视时胶囊整条不出现、只显示 LU 首页；无服务器是 TMDB 首页
/// （不在这里）。这里没有添加源 / 源管理入口。

enum LuMediaKind { live, music, radio, audiobook }

/// 服务器资源检索结果：决定胶囊入口。
class LuMediaAvailability {
  const LuMediaAvailability({
    this.live = false,
    this.music = false,
    this.radio = false,
    this.audiobook = false,
  });

  final bool live;
  final bool music;
  final bool radio;
  final bool audiobook;

  bool get any => live || music || radio || audiobook;

  List<LuMediaKind> get kinds => [
    if (live) LuMediaKind.live,
    if (music) LuMediaKind.music,
    if (radio) LuMediaKind.radio,
    if (audiobook) LuMediaKind.audiobook,
  ];

  factory LuMediaAvailability.detect({
    required List<EmbyLibrary> libraries,
    required List<EmbyItem> liveChannels,
    bool probedLive = false,
    bool probedMusic = false,
    bool probedAudiobook = false,
  }) {
    final radioChannels = liveChannels
        .where(luIsRadioChannel)
        .toList(growable: false);
    return LuMediaAvailability(
      live:
          probedLive ||
          liveChannels.length > radioChannels.length ||
          (liveChannels.isNotEmpty && radioChannels.isEmpty),
      music: probedMusic || libraries.any((l) => l.isMusic),
      radio: radioChannels.isNotEmpty,
      audiobook:
          probedAudiobook || libraries.any((l) => l.isAudiobooks || l.isBooks),
    );
  }
}

/// 电台频道判定：直播频道里带广播/电台分类或名称的音频台。
/// Emby 没有单独的电台类型，服务端把电台当直播频道下发，
/// 只能按 Genres / 名称识别；识别不到就不出现电台入口。
bool luIsRadioChannel(EmbyItem channel) {
  if (!channel.isLiveChannel) return false;
  if ((channel.mediaType ?? '').toLowerCase() == 'audio') return true;
  final haystack = [
    channel.name,
    ...channel.genres,
    ...channel.tags,
    channel.overview ?? '',
    channel.channelNumber ?? '',
    channel.currentProgram?.name ?? '',
    channel.currentProgram?.overview ?? '',
  ].join(' ').toLowerCase();
  return haystack.contains('电台') ||
      haystack.contains('广播') ||
      haystack.contains('radio') ||
      haystack.contains('fm ') ||
      haystack.endsWith('fm') ||
      RegExp(r'\b(?:fm\s*)?\d{2,3}\.\d\s*(?:fm|mhz)?\b').hasMatch(haystack);
}

String luMediaKindLabel(LuMediaKind kind) => switch (kind) {
  LuMediaKind.live => '直播',
  LuMediaKind.music => '音乐',
  LuMediaKind.radio => '电台',
  LuMediaKind.audiobook => '有声',
};

IconData luMediaKindIcon(LuMediaKind kind) => switch (kind) {
  LuMediaKind.live => Icons.live_tv_rounded,
  LuMediaKind.music => Icons.music_note_rounded,
  LuMediaKind.radio => Icons.radio_rounded,
  LuMediaKind.audiobook => Icons.headphones_rounded,
};

/// 首页资源胶囊：首页 + 检索到的资源入口。无资源时整条不渲染。
class LuMediaCapsule extends StatelessWidget {
  const LuMediaCapsule({
    super.key,
    required this.server,
    required this.availability,
    required this.liveChannels,
  });

  final EmbyServer server;
  final LuMediaAvailability availability;
  final List<EmbyItem> liveChannels;

  @override
  Widget build(BuildContext context) {
    if (!availability.any) return const SizedBox.shrink();
    final dark = LuColors.isDark(context);
    final entries = <(IconData, String, VoidCallback?)>[
      (Icons.home_rounded, '首页', null),
      for (final kind in availability.kinds)
        (
          luMediaKindIcon(kind),
          luMediaKindLabel(kind),
          () => openLuMediaKind(
            context,
            server,
            kind,
            liveChannels: liveChannels,
          ),
        ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(LuSpace.page, 14, LuSpace.page, 2),
      child: LuGlassBuilder(
        builder: (context, glass) {
          final capsule = Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: glass.enabled
                  ? (dark
                        ? Colors.black.withValues(alpha: 0.42)
                        : LuSurfacePalette.lightGlassTop.withValues(
                            alpha: 0.72,
                          ))
                  : LuColors.card(context),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: dark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.white.withValues(
                        alpha: glass.enabled ? 0.85 : 0.6,
                      ),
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
            child: Row(
              children: [
                for (var i = 0; i < entries.length; i++)
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: entries[i].$3 == null
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              entries[i].$3!();
                            },
                      child: Container(
                        height: 34,
                        decoration: i == 0
                            ? BoxDecoration(
                                gradient: glass.enabled
                                    ? LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: dark
                                            ? [
                                                Colors.white.withValues(
                                                  alpha: 0.30,
                                                ),
                                                Colors.white.withValues(
                                                  alpha: 0.14,
                                                ),
                                              ]
                                            : [
                                                Colors.white.withValues(
                                                  alpha: 0.95,
                                                ),
                                                const Color(
                                                  0xFFBFD4EE,
                                                ).withValues(alpha: 0.82),
                                              ],
                                      )
                                    : null,
                                color: glass.enabled
                                    ? null
                                    : LuColors.subCap(context),
                                borderRadius: BorderRadius.circular(999),
                              )
                            : null,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              entries[i].$1,
                              size: 14,
                              color: i == 0
                                  ? LuColors.subInk(context)
                                  : LuColors.ink2(context),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              entries[i].$2,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: i == 0
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: i == 0
                                    ? LuColors.subInk(context)
                                    : LuColors.ink2(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
          if (!glass.enabled) return capsule;
          return ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: capsule,
            ),
          );
        },
      ),
    );
  }
}

Future<void> openLuMediaKind(
  BuildContext context,
  EmbyServer server,
  LuMediaKind kind, {
  List<EmbyItem> liveChannels = const [],
}) {
  final page = switch (kind) {
    LuMediaKind.live => LuLivePage(
      server: server,
      initialChannels: liveChannels,
    ),
    LuMediaKind.music => LuMusicPage(server: server),
    LuMediaKind.radio => LuRadioPage(
      server: server,
      initialChannels: liveChannels,
    ),
    LuMediaKind.audiobook => LuAudiobookShelfPage(server: server),
  };
  return Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => page));
}

Widget _miniPlayerSlot() =>
    const Positioned(left: 0, right: 0, bottom: 12, child: LuMiniPlayer());

Widget _pageWithMiniPlayer(Widget body) =>
    Stack(children: [body, _miniPlayerSlot()]);

// ------------------------------------------------------------------ 直播

/// 直播专用页：搜索 + 数量、分类 chips、频道行
/// （台标 / 当前节目 / 下一档 / 收藏星）、EPG 节目单。
class LuLivePage extends StatefulWidget {
  const LuLivePage({
    super.key,
    required this.server,
    this.initialChannels = const [],
  });

  final EmbyServer server;
  final List<EmbyItem> initialChannels;

  @override
  State<LuLivePage> createState() => _LuLivePageState();
}

class _LuLivePageState extends State<LuLivePage> {
  bool _loading = true;
  String _error = '';
  List<EmbyItem> _channels = const [];
  Map<String, (EmbyProgram?, EmbyProgram?)> _guide = const {};
  Map<String, List<EmbyProgram>> _programs = const {};
  String _query = '';
  String _category = '全部';
  final Set<String> _favorites = {};

  static const _favKey = SettingKey<List<dynamic>>(
    'lu.live.favoriteChannelIds',
    <dynamic>[],
    group: SettingGroup.misc,
  );

  @override
  void initState() {
    super.initState();
    final saved = GStorage.getSetting(_favKey);
    _favorites.addAll(saved.map((e) => e.toString()));
    _channels = widget.initialChannels
        .where((c) => !luIsRadioChannel(c))
        .toList();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = _channels.isEmpty;
      _error = '';
    });
    try {
      final client = EmbyService.instance.clientFor(widget.server);
      final all = await client.fetchLiveChannels(userId: widget.server.userId);
      final channels = all.where((c) => !luIsRadioChannel(c)).toList();
      var guide = <String, (EmbyProgram?, EmbyProgram?)>{};
      var programs = <String, List<EmbyProgram>>{};
      if (channels.isNotEmpty) {
        try {
          final now = DateTime.now();
          final list = await client.fetchPrograms(
            userId: widget.server.userId,
            channelIds: [for (final c in channels) c.id],
            from: now.subtract(const Duration(hours: 6)),
            to: now.add(const Duration(hours: 24)),
          );
          programs = _groupPrograms(list);
          guide = _buildGuide(channels, programs, now);
        } catch (e) {
          KazumiLogger().w('LU live guide failed', error: e);
        }
      }
      if (!mounted) return;
      setState(() {
        _channels = channels;
        _guide = guide;
        _programs = programs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = embyErrorMessage(e);
      });
    }
  }

  Map<String, List<EmbyProgram>> _groupPrograms(List<EmbyProgram> list) {
    final map = <String, List<EmbyProgram>>{};
    for (final program in list) {
      final id = program.channelId;
      if (id == null || id.isEmpty) continue;
      map.putIfAbsent(id, () => []).add(program);
    }
    for (final programs in map.values) {
      programs.sort(
        (a, b) => (a.startDate ?? DateTime(2100)).compareTo(
          b.startDate ?? DateTime(2100),
        ),
      );
    }
    return map;
  }

  Map<String, (EmbyProgram?, EmbyProgram?)> _buildGuide(
    List<EmbyItem> channels,
    Map<String, List<EmbyProgram>> programs,
    DateTime now,
  ) {
    final guide = <String, (EmbyProgram?, EmbyProgram?)>{};
    for (final channel in channels) {
      EmbyProgram? current;
      EmbyProgram? next;
      for (final program in programs[channel.id] ?? const <EmbyProgram>[]) {
        if (program.isOnAir) {
          current = program;
        } else if (program.startDate != null &&
            program.startDate!.isAfter(now) &&
            next == null) {
          next = program;
        }
      }
      guide[channel.id] = (current ?? channel.currentProgram, next);
    }
    return guide;
  }

  List<String> get _categories {
    final genres = <String>{};
    for (final channel in _channels) {
      genres.addAll(channel.genres.where((g) => g.trim().isNotEmpty));
    }
    return ['全部', '收藏', ...genres.take(12)];
  }

  List<EmbyItem> get _visible {
    return _channels.where((channel) {
      if (_category == '收藏' && !_favorites.contains(channel.id)) {
        return false;
      }
      if (_category != '全部' &&
          _category != '收藏' &&
          !channel.genres.contains(_category)) {
        return false;
      }
      if (_query.isNotEmpty &&
          !channel.name.toLowerCase().contains(_query.toLowerCase())) {
        return false;
      }
      return true;
    }).toList();
  }

  void _toggleFavorite(EmbyItem channel) {
    setState(() {
      if (!_favorites.remove(channel.id)) _favorites.add(channel.id);
    });
    unawaited(GStorage.putSetting(_favKey, _favorites.toList()));
  }

  void _showGuide(EmbyItem channel) {
    final programs = _programs[channel.id] ?? const <EmbyProgram>[];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        final p = RexPalette.of(sheetContext);
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(
              LuSpace.page,
              4,
              LuSpace.page,
              LuSpace.sheetBottom,
            ),
            children: [
              Text(
                '${channel.name} · 节目单',
                style: RexText.headline.copyWith(color: p.inkPrimary),
              ),
              const SizedBox(height: 10),
              if (programs.isEmpty)
                Text(
                  '服务端没有返回节目单',
                  style: RexText.body.copyWith(color: p.inkSecondary),
                ),
              for (final program in programs)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    program.isOnAir
                        ? Icons.play_circle_fill_rounded
                        : Icons.schedule_rounded,
                    size: 20,
                    color: program.isOnAir ? p.accent : p.inkTertiary,
                  ),
                  title: Text(
                    program.name,
                    style: RexText.body.copyWith(
                      color: program.isOnAir ? p.accent : p.inkPrimary,
                      fontWeight: program.isOnAir
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                  trailing: Text(
                    program.timeLabel,
                    style: RexText.caption.copyWith(color: p.inkTertiary),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    final visible = _visible;
    return EmbyPageShell(
      title: '直播',
      subtitle: _channels.isEmpty ? null : '${_channels.length} 台',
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
      body: _pageWithMiniPlayer(
        _loading
            ? const Center(child: CircularProgressIndicator())
            : _error.isNotEmpty && _channels.isEmpty
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: GeneralErrorWidget(
                  title: '直播加载失败',
                  errMsg: '$_error\n\n直播需要 Emby Premiere，并在服务端配置好直播源与节目单。',
                  icon: Icons.live_tv_rounded,
                  onRetry: _reload,
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      LuSpace.page,
                      8,
                      LuSpace.page,
                      0,
                    ),
                    child: TextField(
                      onChanged: (v) => setState(() => _query = v.trim()),
                      decoration: InputDecoration(
                        hintText: '搜索频道名',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixText: '${visible.length} 台',
                        filled: true,
                        fillColor: p.surfaceSunken,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(LuRadius.field),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: LuSpace.page,
                        vertical: 8,
                      ),
                      children: [
                        for (final category in _categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(category),
                              selected: _category == category,
                              onSelected: (_) =>
                                  setState(() => _category = category),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _reload,
                      child: ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(bottom: 110),
                        itemCount: visible.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, indent: 84, color: p.hairline),
                        itemBuilder: (context, index) {
                          final channel = visible[index];
                          final (current, next) =
                              _guide[channel.id] ??
                              (channel.currentProgram, null);
                          final subtitle = [
                            if (current != null && current.name.isNotEmpty)
                              '${current.timeLabel} ${current.name}',
                            if (next != null && next.name.isNotEmpty)
                              '下档 ${next.timeLabel} ${next.name}',
                          ].join(' · ');
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: LuSpace.page,
                              vertical: 4,
                            ),
                            leading: LuAudioCover(
                              server: widget.server,
                              item: channel,
                              size: 52,
                            ),
                            title: Text(
                              channel.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: RexText.bodyStrong.copyWith(
                                color: p.inkPrimary,
                              ),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  subtitle.isEmpty ? '直播频道' : subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: RexText.caption.copyWith(
                                    color: p.inkSecondary,
                                  ),
                                ),
                                if (current != null &&
                                    current.progress > 0) ...[
                                  const SizedBox(height: 6),
                                  LinearProgressIndicator(
                                    value: current.progress,
                                    minHeight: 3,
                                    backgroundColor: p.surfaceSunken,
                                    color: p.accent,
                                  ),
                                ],
                              ],
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: '节目单',
                                  onPressed: () => _showGuide(channel),
                                  icon: const Icon(Icons.list_alt_rounded),
                                ),
                                IconButton(
                                  tooltip: '收藏',
                                  onPressed: () => _toggleFavorite(channel),
                                  icon: Icon(
                                    _favorites.contains(channel.id)
                                        ? Icons.star_rounded
                                        : Icons.star_border_rounded,
                                    color: _favorites.contains(channel.id)
                                        ? Colors.amber
                                        : p.inkTertiary,
                                  ),
                                ),
                              ],
                            ),
                            onTap: () => playLiveChannel(
                              context,
                              widget.server,
                              channel,
                              channels: _channels,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 音乐

/// 音乐专用页：我喜欢 / 最近收听 / 随机漫游、我的歌单、
/// 分组横滑专辑墙（按歌手分组）、全部专辑/歌手入口。
class LuMusicPage extends StatefulWidget {
  const LuMusicPage({super.key, required this.server});

  final EmbyServer server;

  @override
  State<LuMusicPage> createState() => _LuMusicPageState();
}

class _LuMusicPageState extends State<LuMusicPage> {
  bool _loading = true;
  String _error = '';
  List<EmbyItem> _albums = const [];
  List<EmbyItem> _songs = const [];
  List<EmbyItem> _favorites = const [];
  List<EmbyItem> _recent = const [];
  List<EmbyItem> _playlists = const [];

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
    final client = EmbyService.instance.clientFor(widget.server);
    final userId = widget.server.userId;
    try {
      final results = await Future.wait([
        client.fetchTypedItems(userId: userId, includeItemTypes: 'MusicAlbum'),
        client.fetchSongs(userId: userId, parentId: ''),
        client.fetchPlaylists(userId: userId),
      ]);
      var favorites = <EmbyItem>[];
      var recent = <EmbyItem>[];
      try {
        favorites = await client.fetchFavoriteSongs(userId: userId);
      } catch (e) {
        KazumiLogger().w('LU music favorites failed', error: e);
      }
      try {
        recent = await client.fetchRecentSongs(userId: userId);
      } catch (e) {
        KazumiLogger().w('LU music recent failed', error: e);
      }
      if (!mounted) return;
      setState(() {
        _albums = results[0].where((album) => !album.isAudioBook).toList();
        _songs = results[1];
        _playlists = results[2];
        _favorites = favorites;
        _recent = recent;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = embyErrorMessage(e);
      });
    }
  }

  Map<String, List<EmbyItem>> get _albumGroups {
    final groups = <String, List<EmbyItem>>{};
    for (final album in _albums) {
      final artist = album.artistLine.trim();
      groups.putIfAbsent(artist.isEmpty ? '未知歌手' : artist, () => []).add(album);
    }
    final entries = groups.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    return Map.fromEntries(entries.take(8));
  }

  Future<void> _playSongs(List<EmbyItem> songs, {bool shuffle = false}) async {
    if (songs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('这里还没有歌曲'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    await LuAudioEngine.instance.playQueue(
      widget.server,
      songs,
      0,
      mode: LuAudioMode.music,
      shuffleStart: shuffle,
    );
    if (mounted) await openLuAudioPlayer(context);
  }

  Future<void> _createPlaylist() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('新建歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '歌单名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await EmbyService.instance
          .clientFor(widget.server)
          .createPlaylist(userId: widget.server.userId, name: name);
      await _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('创建歌单失败：${embyErrorMessage(e)}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _addToPlaylist(EmbyItem song) async {
    if (_playlists.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('先新建一个歌单'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    final playlist = await showModalBottomSheet<EmbyItem>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('加入歌单')),
            for (final playlist in _playlists)
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(playlist.name),
                onTap: () => Navigator.of(sheetContext).pop(playlist),
              ),
          ],
        ),
      ),
    );
    if (playlist == null || !mounted) return;
    try {
      await EmbyService.instance
          .clientFor(widget.server)
          .addToPlaylist(
            userId: widget.server.userId,
            playlistId: playlist.id,
            itemIds: [song.id],
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('已加入「${playlist.name}」'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('加入失败：${embyErrorMessage(e)}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return EmbyPageShell(
      title: '音乐',
      subtitle: _albums.isEmpty ? null : '${_albums.length} 张专辑',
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
      body: _pageWithMiniPlayer(
        _loading
            ? const Center(child: CircularProgressIndicator())
            : _error.isNotEmpty
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: GeneralErrorWidget(
                  title: '音乐加载失败',
                  errMsg: _error,
                  icon: Icons.music_off_rounded,
                  onRetry: _reload,
                ),
              )
            : RefreshIndicator(
                onRefresh: _reload,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 110),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        LuSpace.page,
                        10,
                        LuSpace.page,
                        0,
                      ),
                      child: Row(
                        children: [
                          _MusicQuickCard(
                            icon: Icons.favorite_rounded,
                            title: '我喜欢',
                            subtitle: '${_favorites.length} 首红心',
                            colors: const [
                              Color(0xFFD6336C),
                              Color(0xFF8E244D),
                            ],
                            onTap: () => _playSongs(_favorites),
                          ),
                          const SizedBox(width: 10),
                          _MusicQuickCard(
                            icon: Icons.history_rounded,
                            title: '最近收听',
                            subtitle: '${_recent.length} 首最近',
                            colors: const [
                              Color(0xFF2B6CB0),
                              Color(0xFF1A365D),
                            ],
                            onTap: () => _playSongs(_recent),
                          ),
                          const SizedBox(width: 10),
                          _MusicQuickCard(
                            icon: Icons.shuffle_rounded,
                            title: '随机漫游',
                            subtitle: '全库随心连播',
                            colors: const [
                              Color(0xFF0E7C66),
                              Color(0xFF064E3B),
                            ],
                            onTap: () => _playSongs(_songs, shuffle: true),
                          ),
                        ],
                      ),
                    ),
                    _sectionHead(
                      p,
                      '我的歌单',
                      actionLabel: '+ 新建歌单',
                      onAction: _createPlaylist,
                    ),
                    if (_playlists.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: LuSpace.page,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: luGroupDecoration(
                            context,
                            card: LuColors.card(context),
                            hair: p.hairline,
                            glassEnabled: LuLiquidGlass.state.value.enabled,
                            frostEnabled:
                                LuLiquidGlass.state.value.frostEnabled,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.library_music_rounded,
                                color: p.accent,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '创建你的第一个歌单',
                                      style: RexText.bodyStrong.copyWith(
                                        color: p.inkPrimary,
                                      ),
                                    ),
                                    Text(
                                      '在任意单曲点「+」即可收藏至自建歌单',
                                      style: RexText.caption.copyWith(
                                        color: p.inkSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      for (final playlist in _playlists)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: LuSpace.page,
                          ),
                          leading: LuAudioCover(
                            server: widget.server,
                            item: playlist,
                            size: 48,
                          ),
                          title: Text(
                            playlist.name,
                            style: RexText.bodyStrong.copyWith(
                              color: p.inkPrimary,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () => openEmbyMediaItem(
                            context,
                            playlist,
                            server: widget.server,
                          ),
                        ),
                    for (final group in _albumGroups.entries) ...[
                      _sectionHead(p, group.key),
                      SizedBox(
                        height: 178,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                            horizontal: LuSpace.page,
                          ),
                          itemCount: group.value.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
                          itemBuilder: (context, index) {
                            final album = group.value[index];
                            return SizedBox(
                              width: 128,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Stack(
                                    children: [
                                      GestureDetector(
                                        onTap: () => openEmbyMediaItem(
                                          context,
                                          album,
                                          server: widget.server,
                                        ),
                                        child: LuAudioCover(
                                          server: widget.server,
                                          item: album,
                                          size: 128,
                                          radius: 14,
                                        ),
                                      ),
                                      Positioned(
                                        top: 6,
                                        right: 6,
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _CoverIconButton(
                                              icon: album.isFavorite
                                                  ? Icons.favorite_rounded
                                                  : Icons
                                                        .favorite_border_rounded,
                                              color: album.isFavorite
                                                  ? Colors.redAccent
                                                  : Colors.white,
                                              onTap: () async {
                                                await EmbyService.instance
                                                    .clientFor(widget.server)
                                                    .setFavorite(
                                                      album.id,
                                                      !album.isFavorite,
                                                      userId:
                                                          widget.server.userId,
                                                    );
                                                await _reload();
                                              },
                                            ),
                                            const SizedBox(width: 6),
                                            _CoverIconButton(
                                              icon: Icons.add_rounded,
                                              color: Colors.white,
                                              onTap: () async {
                                                final tracks = await EmbyService
                                                    .instance
                                                    .clientFor(widget.server)
                                                    .fetchAudioChildren(
                                                      userId:
                                                          widget.server.userId,
                                                      parentId: album.id,
                                                    );
                                                if (tracks.isNotEmpty &&
                                                    mounted) {
                                                  await _addToPlaylist(
                                                    tracks.first,
                                                  );
                                                }
                                              },
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    album.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: RexText.bodyStrong.copyWith(
                                      color: p.inkPrimary,
                                    ),
                                  ),
                                  Text(
                                    album.artistLine,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: RexText.caption.copyWith(
                                      color: p.inkSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                    if (_songs.isNotEmpty) ...[
                      _sectionHead(p, '全部歌曲'),
                      for (var i = 0; i < _songs.length; i++)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: LuSpace.page,
                          ),
                          leading: LuAudioCover(
                            server: widget.server,
                            item: _songs[i],
                            size: 48,
                          ),
                          title: Text(
                            _songs[i].name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RexText.bodyStrong.copyWith(
                              color: p.inkPrimary,
                            ),
                          ),
                          subtitle: Text(
                            _songs[i].cardSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                luDurationLabel(_songs[i].runTime),
                                style: RexText.caption.copyWith(
                                  color: p.inkTertiary,
                                ),
                              ),
                              IconButton(
                                tooltip: '加入歌单',
                                onPressed: () => _addToPlaylist(_songs[i]),
                                icon: const Icon(Icons.add_rounded),
                              ),
                            ],
                          ),
                          onTap: () async {
                            await LuAudioEngine.instance.playQueue(
                              widget.server,
                              _songs,
                              i,
                              mode: LuAudioMode.music,
                            );
                            if (mounted) {
                              await openLuAudioPlayer(context);
                            }
                          },
                        ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  Widget _sectionHead(
    RexPalette p,
    String title, {
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(LuSpace.page, 20, LuSpace.page, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: RexText.headline.copyWith(color: p.inkPrimary),
            ),
          ),
          if (actionLabel != null)
            TextButton(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    );
  }
}

class _MusicQuickCard extends StatelessWidget {
  const _MusicQuickCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Color> colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 104,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
            borderRadius: BorderRadius.circular(LuRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: Colors.white, size: 24),
              const Spacer(),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CoverIconButton extends StatelessWidget {
  const _CoverIconButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 28,
        height: 28,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 16, color: color),
      ),
    );
  }
}

// ------------------------------------------------------------------ 电台

/// 电台专用页：分组双列卡。电台来自直播频道中的音频台，
/// 与有声书共用播放器。
class LuRadioPage extends StatefulWidget {
  const LuRadioPage({
    super.key,
    required this.server,
    this.initialChannels = const [],
  });

  final EmbyServer server;
  final List<EmbyItem> initialChannels;

  @override
  State<LuRadioPage> createState() => _LuRadioPageState();
}

class _LuRadioPageState extends State<LuRadioPage> {
  bool _loading = true;
  String _error = '';
  List<EmbyItem> _stations = const [];
  String _category = '全部';
  final Set<String> _favorites = {};
  static const _favKey = SettingKey<List<dynamic>>(
    'lu.radio.favoriteStationIds',
    <dynamic>[],
    group: SettingGroup.misc,
  );

  @override
  void initState() {
    super.initState();
    final saved = GStorage.getSetting(_favKey);
    _favorites.addAll(saved.map((e) => e.toString()));
    _stations = widget.initialChannels.where(luIsRadioChannel).toList();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = _stations.isEmpty;
      _error = '';
    });
    try {
      final all = await EmbyService.instance
          .clientFor(widget.server)
          .fetchLiveChannels(userId: widget.server.userId);
      if (!mounted) return;
      setState(() {
        _stations = all.where(luIsRadioChannel).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = embyErrorMessage(e);
      });
    }
  }

  List<String> get _categories {
    final genres = <String>{};
    for (final station in _stations) {
      genres.addAll(station.genres.where((g) => g.trim().isNotEmpty));
    }
    return ['全部', ...genres.take(10)];
  }

  Map<String, List<EmbyItem>> get _groups {
    final groups = <String, List<EmbyItem>>{};
    for (final station in _stations) {
      if (_category != '全部' && !station.genres.contains(_category)) {
        continue;
      }
      final genre = station.genres.isEmpty ? '电台' : station.genres.first;
      groups.putIfAbsent(genre, () => []).add(station);
    }
    return groups;
  }

  Future<void> _play(EmbyItem station) async {
    await LuAudioEngine.instance.playQueue(
      widget.server,
      _stations,
      _stations.indexWhere((s) => s.id == station.id),
      mode: LuAudioMode.radio,
    );
    if (mounted) await openLuAudioPlayer(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return EmbyPageShell(
      title: '电台',
      subtitle: _stations.isEmpty ? null : '${_stations.length} 个电台',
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
      body: _pageWithMiniPlayer(
        _loading
            ? const Center(child: CircularProgressIndicator())
            : _error.isNotEmpty && _stations.isEmpty
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: GeneralErrorWidget(
                  title: '电台加载失败',
                  errMsg: _error,
                  icon: Icons.radio_rounded,
                  onRetry: _reload,
                ),
              )
            : _stations.isEmpty
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: GeneralErrorWidget(
                  title: '没有检索到电台',
                  errMsg:
                      '这台服务器的直播频道里没有识别到电台。已按音频频道、广播/电台分类、标签和 FM 频率识别；如果电台和电视混在同一组且没有任何标记，仍会保留在直播页播放。',
                  icon: Icons.radio_outlined,
                  onRetry: _reload,
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 48,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: LuSpace.page,
                        vertical: 8,
                      ),
                      children: [
                        for (final category in _categories)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(category),
                              selected: _category == category,
                              onSelected: (_) =>
                                  setState(() => _category = category),
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: RefreshIndicator(
                      onRefresh: _reload,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(bottom: 110),
                        children: [
                          for (final group in _groups.entries) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                LuSpace.page,
                                16,
                                LuSpace.page,
                                10,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      group.key,
                                      style: RexText.headline.copyWith(
                                        color: p.inkPrimary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '全部 ›',
                                    style: RexText.caption.copyWith(
                                      color: p.accent,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: LuSpace.page,
                              ),
                              child: GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 2,
                                      mainAxisExtent: 72,
                                      crossAxisSpacing: 10,
                                      mainAxisSpacing: 10,
                                    ),
                                itemCount: group.value.length,
                                itemBuilder: (context, index) {
                                  final station = group.value[index];
                                  return GestureDetector(
                                    onTap: () => _play(station),
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: luGroupDecoration(
                                        context,
                                        card: LuColors.card(context),
                                        hair: p.hairline,
                                        glassEnabled:
                                            LuLiquidGlass.state.value.enabled,
                                        frostEnabled: LuLiquidGlass
                                            .state
                                            .value
                                            .frostEnabled,
                                        radius: LuRadius.card,
                                      ),
                                      child: Row(
                                        children: [
                                          LuAudioCover(
                                            server: widget.server,
                                            item: station,
                                            size: 48,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  station.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: RexText.bodyStrong
                                                      .copyWith(
                                                        color: p.inkPrimary,
                                                      ),
                                                ),
                                                Text(
                                                  station
                                                          .currentProgram
                                                          ?.name ??
                                                      group.key,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: RexText.caption
                                                      .copyWith(
                                                        color: p.inkSecondary,
                                                      ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: '收藏',
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () {
                                              setState(() {
                                                if (!_favorites.remove(
                                                  station.id,
                                                )) {
                                                  _favorites.add(station.id);
                                                }
                                              });
                                              unawaited(
                                                GStorage.putSetting(
                                                  _favKey,
                                                  _favorites.toList(),
                                                ),
                                              );
                                            },
                                            icon: Icon(
                                              _favorites.contains(station.id)
                                                  ? Icons.star_rounded
                                                  : Icons.star_border_rounded,
                                              size: 20,
                                              color:
                                                  _favorites.contains(
                                                    station.id,
                                                  )
                                                  ? Colors.amber
                                                  : p.inkTertiary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 有声

/// 有声书架：封面网格 + 进度 + 剩余时长，点进章节详情。
class LuAudiobookShelfPage extends StatefulWidget {
  const LuAudiobookShelfPage({super.key, required this.server});

  final EmbyServer server;

  @override
  State<LuAudiobookShelfPage> createState() => _LuAudiobookShelfPageState();
}

class _LuAudiobookShelfPageState extends State<LuAudiobookShelfPage> {
  bool _loading = true;
  String _error = '';
  List<EmbyItem> _books = const [];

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
      final books = await EmbyService.instance
          .clientFor(widget.server)
          .fetchAudiobooks(
            userId: widget.server.userId,
            parentId: '',
            includeBooks: true,
          );
      if (!mounted) return;
      setState(() {
        _books = books;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = embyErrorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = RexPalette.of(context);
    return EmbyPageShell(
      title: '有声书',
      subtitle: _books.isEmpty ? null : '共 ${_books.length} 本',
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
      body: _pageWithMiniPlayer(
        _loading
            ? const Center(child: CircularProgressIndicator())
            : _error.isNotEmpty
            ? SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: GeneralErrorWidget(
                  title: '有声书加载失败',
                  errMsg: _error,
                  icon: Icons.headphones_rounded,
                  onRetry: _reload,
                ),
              )
            : RefreshIndicator(
                onRefresh: _reload,
                child: GridView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(
                    LuSpace.page,
                    12,
                    LuSpace.page,
                    110,
                  ),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 16,
                    childAspectRatio: 0.58,
                  ),
                  itemCount: _books.length,
                  itemBuilder: (context, index) {
                    final book = _books[index];
                    final remaining =
                        book.runTime != null && book.resumePosition != null
                        ? book.runTime! - book.resumePosition!
                        : null;
                    return GestureDetector(
                      onTap: () => openEmbyMediaItem(
                        context,
                        book,
                        server: widget.server,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AspectRatio(
                            aspectRatio: 1,
                            child: LayoutBuilder(
                              builder: (context, constraints) => LuAudioCover(
                                server: widget.server,
                                item: book,
                                size: constraints.maxWidth,
                                radius: 14,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            book.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: RexText.bodyStrong.copyWith(
                              color: p.inkPrimary,
                            ),
                          ),
                          Text(
                            [
                              if (book.isBook) '电子书',
                              if (book.artistLine.isNotEmpty) book.artistLine,
                              if (remaining != null && book.isInProgress)
                                '剩 ${luDurationLabel(remaining)}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: RexText.caption.copyWith(
                              color: p.inkSecondary,
                            ),
                          ),
                          if (book.isInProgress) ...[
                            const SizedBox(height: 5),
                            LinearProgressIndicator(
                              value: book.watchedRatio,
                              minHeight: 3,
                              backgroundColor: p.surfaceSunken,
                              color: p.accent,
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}
