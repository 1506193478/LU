import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/pages/emby/emby_lu_play.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/emby/player/emby_player_args.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/lu_media_vault.dart';
import 'package:XL/services/emby/emby_watch_log.dart';

/// 「Emby 设置 → Emby 观看记录」：在 Emby 播放器里真正播过的影片记录。
/// 原名「播放列表」与收藏易混，改名与数据来源一致。
///
/// 数据来源是本地播放记录本（[EmbyWatchLog]），不是服务端的播放列表接口，
/// 因为用户要的就是"播放过的影片记录"。
class EmbyPlaylistPage extends StatefulWidget {
  const EmbyPlaylistPage({super.key});

  @override
  State<EmbyPlaylistPage> createState() => _EmbyPlaylistPageState();
}

class _EmbyPlaylistPageState extends State<EmbyPlaylistPage> {
  List<EmbyWatchRecord> _records = const <EmbyWatchRecord>[];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    setState(() => _records = EmbyWatchLog.instance.records);
  }

  Future<void> _open(EmbyWatchRecord record) async {
    // 本地直链：直接重开。观看记录里不存凭据，WebDAV 地址重播时
    // 按 host 从资源库服务器回填账号密码。
    if (record.source.isNotEmpty) {
      luPlay(
        context,
        title: record.title,
        url: _withVaultCredentials(record.source),
      );
      return;
    }
    final server = EmbyService.instance.servers.cast<EmbyServer?>().firstWhere(
      (s) => s?.id == record.serverId,
      orElse: () => null,
    );
    if (server == null) {
      _toast('这台服务器已经不在列表里了');
      return;
    }
    if (!mounted) return;
    context.pushNamed(
      '/emby/player',
      arguments: EmbyPlaybackLaunch(
        server: server,
        title: record.title,
        episodes: [
          EmbyItem(
            id: record.itemId,
            name: record.subtitle.isEmpty ? record.title : record.subtitle,
            type: 'Movie',
          ),
        ],
      ),
    );
  }

  String _withVaultCredentials(String source) {
    final uri = Uri.tryParse(source);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      return source;
    }
    for (final server in LuMediaVault.instance.servers) {
      if (!server.isWebdav || server.user.isEmpty) continue;
      final base = Uri.tryParse(server.baseUrl);
      if (base == null || base.host.toLowerCase() != uri.host.toLowerCase()) {
        continue;
      }
      if (base.hasPort && uri.hasPort && base.port != uri.port) continue;
      return LuWebDavClient(
        baseUrl: server.baseUrl,
        user: server.user,
        password: server.password,
      ).playableUrl(WebDavEntry(name: '', href: uri.path, isDirectory: false));
    }
    return source;
  }

  void _toast(String message) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = LuColors.isDark(context);
    return Scaffold(
      backgroundColor: LuColors.page(context),
      appBar: AppBar(
        backgroundColor: LuColors.page(context),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text(
          'Emby 观看记录',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
        actions: [
          if (_records.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined, size: 20),
              onPressed: () async {
                await EmbyWatchLog.instance.clear();
                if (mounted) _reload();
              },
            ),
        ],
      ),
      body: _records.isEmpty
          ? Center(
              child: Text(
                '还没有播放记录，播一部之后这里就有了',
                style: TextStyle(
                  fontSize: 13.5,
                  color: dark ? Colors.white38 : const Color(0xFF8A8A90),
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 40),
              itemCount: _records.length,
              separatorBuilder: (_, _) => Divider(
                height: 1,
                color: dark ? Colors.white10 : LuColors.cardRaised(context),
              ),
              itemBuilder: (context, i) {
                final r = _records[i];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: const Icon(Icons.play_circle_outline_rounded),
                  title: Text(
                    r.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (r.subtitle.isNotEmpty)
                        Text(
                          r.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: dark
                                ? Colors.white38
                                : const Color(0xFF8A8A90),
                          ),
                        ),
                      const SizedBox(height: 3),
                      // 进度条：看过多少一目了然。
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: r.progress <= 0 ? null : r.progress,
                          minHeight: 3,
                          backgroundColor: dark
                              ? Colors.white12
                              : LuColors.cardRaised(context),
                          valueColor: const AlwaysStoppedAnimation(
                            Color(0xFF3A5680),
                          ),
                        ),
                      ),
                    ],
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () async {
                      await EmbyWatchLog.instance.remove(r.key);
                      if (mounted) _reload();
                    },
                  ),
                  onTap: () => _open(r),
                );
              },
            ),
    );
  }
}
