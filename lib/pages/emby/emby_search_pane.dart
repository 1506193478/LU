import 'dart:async';

import 'package:flutter/material.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/modules/emby/emby_urls.dart';
import 'package:XL/pages/emby/emby_badges.dart';
import 'package:XL/pages/emby/emby_media_pages.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/emby_style.dart';
import 'package:XL/services/emby/emby_service.dart';

/// Emby「搜索」页签。
///
/// 大标题「搜索」→ 灰色圆角搜索框 → 结果列表。空态是居中的大放大镜 +
/// 「搜索「XX」中的内容」。
///
/// 原来右上角有「媒体库 / 网盘」分段，但网盘侧（lu_cloud_drive）只有
/// 逐目录 list、没有任何搜索接口，「网盘搜索」只能弹一句暂未开放——
/// 死入口直接撤掉，等哪家网盘有真搜索 API 再加回来。
///
/// 这个页只搜 Emby 库里的资源，跟首页番剧的搜索是两套逻辑，互不相干。
class EmbySearchPane extends StatefulWidget {
  const EmbySearchPane({
    super.key,
    required this.onOpenDetail,
    required this.onPlay,
  });

  final void Function(EmbyItem item) onOpenDetail;
  final void Function(EmbyItem item) onPlay;

  @override
  State<EmbySearchPane> createState() => _EmbySearchPaneState();
}

class _EmbySearchPaneState extends State<EmbySearchPane> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// 搜哪台服务器：null = 聚合搜索（所有已添加的都搜）。
  String? _serverId;

  bool _loading = false;
  String _error = '';

  /// 部分服务器失败时的提示（有结果但不全），与真空/全失败区分。
  String _partialError = '';

  /// 结果带来源服务器：不同服务器可能有相同 itemId，
  /// 只按 itemId 去重/记来源会串台。
  List<({EmbyItem item, EmbyServer server})> _results = const [];

  /// 已经真正发出去的关键词（用来避免防抖连发重复请求）。
  String _sent = '';

  /// 请求令牌：只认最后一次发出的请求的结果，防止慢请求把新结果覆盖回去。
  int _runToken = 0;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _run(String keyword, {bool force = false}) async {
    final String text = _normalizeKeyword(keyword);
    // 同一个词不重复发请求（防抖会连发），但 `force` 时无条件重来 ——
    // 这是原来「有时搜不到」的根因：`_sent` 一旦记下就再也不清，第一次
    // 请求失败（切服务器、token 刷新、网络抖动）之后，同样的词再也不会
    // 重新发，页面就一直空着。
    if (!force && text == _sent) return;
    _sent = text;

    if (text.isEmpty) {
      ++_runToken;
      if (!mounted) return;
      setState(() {
        _results = const [];
        _loading = false;
        _error = '';
        _partialError = '';
      });
      return;
    }

    final service = EmbyService.instance;
    // 聚合搜索 = 所有已添加的服务器都搜一遍；否则只搜选中的那台。
    final targets = _serverId == null
        ? service.servers
        : service.servers.where((s) => s.id == _serverId).toList();
    if (targets.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '还没有添加 Emby 服务器';
        _results = const [];
      });
      return;
    }

    final int token = ++_runToken;
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = '';
    });

    try {
      var (merged, failures) = await _searchAll(targets, text);
      // 第二轮：库里如果存的是「单集」或者「家庭视频」（网盘同步进来的
      // 往往是 Video），第一轮的类型过滤会把它们全挡掉，看起来就是「搜不到」。
      // 这里放开类型再捞一遍，把单集折回它所属的剧。
      if (merged.isEmpty && failures < targets.length) {
        (merged, failures) = await _searchAll(
          targets,
          text,
          includeEpisodes: true,
        );
      }
      if (!mounted || token != _runToken) return;
      // 全部服务器都失败 = 搜索失败，不是「没有找到」。
      if (merged.isEmpty && failures >= targets.length) {
        _sent = '';
        setState(() {
          _results = const [];
          _loading = false;
          _error = '搜索失败：服务器连不上，检查网络后重试';
        });
        return;
      }
      setState(() {
        _results = merged;
        _loading = false;
        _error = '';
        _partialError = failures > 0 ? '$failures 台服务器搜索失败，结果可能不全' : '';
      });
    } catch (e) {
      if (!mounted || token != _runToken) return;
      // 失败后清掉去重标记，按回车/重新输入同一个词还能再试。
      _sent = '';
      setState(() {
        _loading = false;
        _error = '搜索失败：${e.toString().split('\n').first}';
        _results = const [];
      });
    }
  }

  /// 去掉全角空格、首尾空白 —— 从别处复制过来的关键词常带这些，Emby 的
  /// `SearchTerm` 会当成内容的一部分，于是搜不到。
  static String _normalizeKeyword(String value) =>
      value.replaceAll('\u3000', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  /// 对每台服务器发一次搜索请求，合并结果并记下来源服务器。
  Future<(List<({EmbyItem item, EmbyServer server})>, int)> _searchAll(
    List<EmbyServer> targets,
    String keyword, {
    bool includeEpisodes = false,
  }) async {
    final service = EmbyService.instance;
    var failures = 0;
    final lists = await Future.wait(
      targets.map((s) async {
        try {
          final client = service.clientFor(s);
          final items = await client.search(
            userId: s.userId,
            keyword: keyword,
            includeItemTypes: includeEpisodes
                ? 'Movie,Series,BoxSet,Video,Episode,TvChannel,Person,MusicAlbum,'
                      'MusicArtist,Audio,AudioBook,Playlist'
                : 'Movie,Series,BoxSet,Video,TvChannel,Person,MusicAlbum,'
                      'MusicArtist,Audio,AudioBook,Playlist',
          );
          // Items 搜索在不少服务端上搜不到直播频道（频道不在媒体库树里），
          // 单独拉频道表按名字过滤补上。没开直播时这里回空，不报错。
          var channels = <EmbyItem>[];
          try {
            final all = await client.fetchLiveChannels(userId: s.userId);
            final needle = keyword.toLowerCase();
            channels = [
              for (final channel in all)
                if (channel.name.toLowerCase().contains(needle)) channel,
            ];
          } catch (_) {}
          final seen = {for (final item in items) item.id};
          return [
            ...items,
            for (final channel in channels)
              if (!seen.contains(channel.id)) channel,
          ];
        } catch (_) {
          // 某台挂了不影响别的，但要计数：全挂时不能装成真空结果。
          failures++;
          return <EmbyItem>[];
        }
      }),
    );

    final merged = <({EmbyItem item, EmbyServer server})>[];
    final seen = <String>{};
    for (var i = 0; i < targets.length; i++) {
      for (final item in lists[i]) {
        // 只出「剧」不出「集」：搜「仙逆」应该给一部剧，不是 194 个单集。
        if (item.isEpisode) continue;
        // 去重键带 serverId：两台服务器同 id 是两条不同结果。
        if (!seen.add('${targets[i].id}:${item.id}')) continue;
        merged.add((item: item, server: targets[i]));
      }
    }
    return (merged, failures);
  }

  void _onChanged(String value) {
    // 输入停顿 350ms 才真的去搜，避免打一个字打一次接口。
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _run(value.trim()),
    );
    if (mounted) setState(() {});
  }

  String get _scopeName {
    final id = _serverId;
    if (id == null) return '所有服务器';
    for (final s in EmbyService.instance.servers) {
      if (s.id == id) return s.name;
    }
    return '所有服务器';
  }

  /// 左上角那个蓝色图标按钮：点开选「聚合搜索」或某一台服务器。
  Widget _serverPickerButton() {
    return Semantics(
      button: true,
      label: '选择要搜索的服务器',
      onTap: _openServerMenu,
      child: ExcludeSemantics(
        child: GestureDetector(
          onTap: _openServerMenu,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFF0A84FF).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.dns_rounded,
              size: 17,
              color: Color(0xFF0A84FF),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openServerMenu() async {
    final servers = EmbyService.instance.servers;
    await showLuMenu<Object>(
      context: context,
      position: const RelativeRect.fromLTRB(18, 66, 120, 220),
      minWidth: 230,
      items: [
        LuMenuItem(
          '聚合搜索',
          checked: _serverId == null,
          onTap: () => setState(() {
            _serverId = null;
            _sent = '';
            _results = const [];
          }),
        ),
        if (servers.isNotEmpty) const LuMenuItem.divider(),
        for (final s in servers)
          LuMenuItem(
            s.name,
            checked: _serverId == s.id,
            onTap: () => setState(() {
              _serverId = s.id;
              _sent = '';
              _results = const [];
            }),
          ),
      ],
    );
    if (mounted) {
      final keyword = _controller.text.trim();
      if (keyword.isNotEmpty) _run(keyword, force: true);
    }
  }

  Future<void> _showPersonWorks(EmbyItem person, EmbyServer server) async {
    final works = await EmbyService.instance
        .clientFor(server)
        .fetchPersonWorks(userId: server.userId, personId: person.id)
        .catchError((_) => <EmbyItem>[]);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            Text(
              '${person.name} 的作品',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            if (works.isEmpty) const Text('这台服务器上没有找到相关作品'),
            for (final work in works)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(work.name),
                subtitle: Text(work.productionYear?.toString() ?? ''),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  widget.onOpenDetail(work);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    final keyword = _controller.text.trim();

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // 顶行：左边是「搜哪台服务器」的按钮，中间偏右是分段控件。
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
              child: Row(children: [_serverPickerButton(), const Spacer()]),
            ),
            // 大标题在控件下面一行，跟截图一致。
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 8, 18, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '搜索',
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                  ),
                ),
              ),
            ),
            // 搜索框
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 0),
              child: Container(
                height: 38,
                decoration: BoxDecoration(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.10)
                      : LuColors.cardRaised(context),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 11),
                    Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: dark ? Colors.white38 : const Color(0xFF9A9AA0),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        focusNode: _focus,
                        onChanged: _onChanged,
                        onSubmitted: (v) {
                          _debounce?.cancel();
                          _run(v.trim(), force: true);
                        },
                        textInputAction: TextInputAction.search,
                        style: const TextStyle(fontSize: 15),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: '搜索',
                          hintStyle: TextStyle(
                            fontSize: 15,
                            color: dark
                                ? Colors.white30
                                : const Color(0xFF9A9AA0),
                          ),
                        ),
                      ),
                    ),
                    if (_controller.text.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          // 先取消待发的 debounce，否则清空后旧词又搜回来。
                          _debounce?.cancel();
                          _controller.clear();
                          _run('');
                          setState(() {});
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: dark
                                ? Colors.white38
                                : const Color(0xFF9A9AA0),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(child: _buildBody(dark, keyword)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(bool dark, String keyword) {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error.isNotEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: dark ? Colors.white54 : const Color(0xFF8A8A90),
                ),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => _run(_controller.text.trim(), force: true),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (keyword.isEmpty) {
      return _EmptyHint(dark: dark, text: '搜索「$_scopeName」中的内容');
    }
    if (_results.isEmpty) {
      return _EmptyHint(dark: dark, text: '没有找到「$keyword」相关的内容');
    }
    final list = RefreshIndicator(
      onRefresh: () => _run(_controller.text.trim(), force: true),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 120),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: _results.length,
        separatorBuilder: (_, _) => Divider(
          height: 1,
          thickness: 1,
          indent: 118,
          color: dark ? Colors.white12 : LuColors.cardRaised(context),
        ),
        itemBuilder: (context, i) {
          final item = _results[i].item;
          final server = _results[i].server;
          return _ResultRow(
            item: item,
            imageUrl: embyImageUrl(
              serverUrl: server.url,
              itemId: item.id,
              accessToken: server.accessToken,
              maxHeight: 300,
              tag: item.primaryImageTag,
            ),
            headers: embyAuthHeaders(server),
            dark: dark,
            onTap: () async {
              // 聚合搜索可能搜到别的服务器上的东西，点进去前先切过去，
              // 否则详情页拿的还是当前服务器的图。
              if (EmbyService.instance.activeServer?.id != server.id) {
                await EmbyService.instance.setActive(server.id);
              }
              if (!mounted) return;
              if (item.type == 'Person') {
                await _showPersonWorks(item, server);
                return;
              }
              if (await openEmbyMediaItem(context, item, server: server)) {
                return;
              }
              if (!mounted) return;
              if (item.isEpisode) {
                widget.onPlay(item);
              } else {
                widget.onOpenDetail(item);
              }
            },
          );
        },
      ),
    );
    if (_partialError.isEmpty) return list;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _partialError,
              style: TextStyle(
                fontSize: 12,
                color: dark ? Colors.white54 : const Color(0xFF8A8A90),
              ),
            ),
          ),
        ),
        Expanded(child: list),
      ],
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.dark, required this.text});

  final bool dark;
  final String text;

  @override
  Widget build(BuildContext context) {
    final grey = dark ? Colors.white24 : const Color(0xFFC9C9CF);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.search_rounded, size: 66, color: grey),
          const SizedBox(height: 14),
          Text(
            text,
            style: TextStyle(
              fontSize: 14,
              color: dark ? Colors.white38 : const Color(0xFFA0A0A6),
            ),
          ),
        ],
      ),
    );
  }
}

/// 结果行：左边 16:9 缩略图，右边标题 + 副标题。
class _ResultRow extends StatelessWidget {
  const _ResultRow({
    required this.item,
    required this.imageUrl,
    required this.headers,
    required this.dark,
    required this.onTap,
  });

  final EmbyItem item;
  final String imageUrl;
  final Map<String, String>? headers;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final sub = <String>[
      _typeName(item.type),
      if (item.cardSubtitle.isNotEmpty &&
          (item.isLiveChannel || item.isAudioPlayable || item.isMusicAlbum))
        item.cardSubtitle,
      if (item.productionYear != null) '${item.productionYear}',
      if (item.isEpisode && item.indexNumber != null) '第 ${item.indexNumber} 集',
      if (item.isSeries && item.childCount != null) '${item.childCount} 集',
    ].join(' · ');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 104,
                  height: 60,
                  child: imageUrl.isEmpty
                      ? Container(
                          color: dark
                              ? Colors.white12
                              : LuColors.cardRaised(context),
                          child: const Icon(Icons.movie_outlined, size: 22),
                        )
                      : EmbyImage(url: imageUrl, headers: headers),
                ),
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
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (sub.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: dark
                              ? Colors.white.withValues(alpha: 0.45)
                              : const Color(0xFF8A8A90),
                        ),
                      ),
                    ],
                    if (embyBadgesFor(item).isNotEmpty) ...[
                      const SizedBox(height: 4),
                      EmbyBadgeRow(
                        badges: embyBadgesFor(item),
                        alignment: WrapAlignment.start,
                        onDark: dark,
                        maxCount: 4,
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: dark ? Colors.white24 : const Color(0xFFC7C7CC),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _typeName(String type) => switch (type) {
  'Movie' => '电影',
  'Series' => '剧集',
  'Episode' => '单集',
  'BoxSet' => '合集',
  'TvChannel' => '直播频道',
  'MusicAlbum' => '专辑',
  'MusicArtist' => '歌手',
  'Audio' => '歌曲',
  'AudioBook' => '有声书',
  'Playlist' => '歌单',
  _ => '媒体',
};
