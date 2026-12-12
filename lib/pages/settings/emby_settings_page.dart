import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:XL/pages/emby/emby_stream_settings_page.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';

/// Emby 设置枢纽：设置首页「Emby」分区的唯一入口。
///
/// 设置分离（Batch E）后，Emby 专属项只从这里进：服务器/媒体库管理、
/// 转码与串流、资源库与云盘。番剧的播放/弹幕/下载设置不在这里出现，
/// 全局的外观/网络/备份也不在这里重复。
///
/// 本页不新增任何持久化键：服务器走 `EmbyService`，串流走
/// `EmbyStreamPrefs`，与 Emby 页签「设置」里的是同一份数据、同一页面。
class EmbySettingsPage extends StatefulWidget {
  const EmbySettingsPage({super.key});

  @override
  State<EmbySettingsPage> createState() => _EmbySettingsPageState();
}

class _EmbySettingsPageState extends State<EmbySettingsPage> {
  @override
  void initState() {
    super.initState();
    EmbyService.instance.revision.addListener(_onRevisionChanged);
  }

  @override
  void dispose() {
    EmbyService.instance.revision.removeListener(_onRevisionChanged);
    super.dispose();
  }

  void _onRevisionChanged() {
    if (mounted) setState(() {});
  }

  String get _streamValue {
    final mode = EmbyStreamPrefs.mode;
    if (mode == EmbyStreamMode.auto) return mode.label;
    final bitrate = EmbyStreamPrefs.bitrateMbps;
    return bitrate > 0 ? '${mode.label} · ${bitrate}M' : mode.label;
  }

  @override
  Widget build(BuildContext context) {
    final server = EmbyService.instance.activeServer;
    return SettingsDetailScaffold(
      title: const Text('Emby 设置'),
      body: SettingsList(
        sections: [
          SettingsSection(
            title: const Text('服务器与媒体库'),
            tiles: [
              SettingsTile(
                leading: Icons.dns_rounded,
                title: const Text('服务器管理'),
                description: Text(
                  server == null
                      ? '添加 Emby / Jellyfin 服务器'
                      : '当前：${server.name}',
                ),
                onPressed: (_) async {
                  await context.pushNamed('/emby/servers');
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile(
                leading: Icons.grid_view_rounded,
                title: const Text('资源库与云盘'),
                description: const Text('在 Emby 页签的「资源库」里管理来源'),
                onPressed: (_) => context.navigate('/tab/emby/'),
              ),
              SettingsTile(
                leading: Icons.open_in_browser_rounded,
                title: const Text('浏览器授权登录'),
                description: const Text(
                    'Plex / Jellyfin Quick Connect / 阿里·百度·OneDrive·Dropbox '
                    '在资源库「添加来源」里点选，应用内打开官网授权后自动返回；'
                    'Emby 保持手动登录'),
                onPressed: (_) => context.navigate('/tab/emby/'),
              ),
            ],
          ),
          SettingsSection(
            title: const Text('Emby 播放'),
            tiles: [
              SettingsTile(
                leading: Icons.swap_vert_rounded,
                title: const Text('转码与串流'),
                description: const Text('原盘直连或服务器转码、转码画质上限'),
                value: Text(_streamValue),
                onPressed: (_) async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const EmbyStreamSettingsPage(),
                    ),
                  );
                  if (mounted) setState(() {});
                },
              ),
              const SettingsTile(
                leading: Icons.picture_in_picture_alt_rounded,
                title: Text('画中画'),
                description: Text('在 Emby 播放器顶栏开启，mkv 自动走服务端 HLS'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
