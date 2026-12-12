import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:XL/pages/emby/emby_stream_settings_page.dart';
import 'package:XL/services/emby/emby_auto_scrape.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/request/clients/tmdb_client.dart';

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
  /// 当前账号是不是服务器管理员（null = 还没查到）。自动刮削只有
  /// 管理员能触发，说明文字要把这件事讲清楚。
  bool? _isAdmin;

  @override
  void initState() {
    super.initState();
    EmbyService.instance.revision.addListener(_onRevisionChanged);
    _checkAdmin();
  }

  Future<void> _checkAdmin() async {
    await EmbyService.instance.load();
    final server = EmbyService.instance.activeServer;
    if (server == null) return;
    final admin = await EmbyAutoScrape.instance.checkAdmin(
      server: server,
      client: EmbyService.instance.clientFor(server),
    );
    if (mounted) setState(() => _isAdmin = admin);
  }

  String get _autoScrapeDescription {
    if (_isAdmin == false) {
      return '当前账号不是服务器管理员，自动刮削不会触发；'
          '请用管理员账号登录，或在服务端手动刷新元数据';
    }
    return '进入 Emby 首页时，后台补全缺失的海报、Logo 与简介；'
        '只补缺、不覆盖手动修改，同一条目一天最多刷一次';
  }

  @override
  void dispose() {
    EmbyService.instance.revision.removeListener(_onRevisionChanged);
    super.dispose();
  }

  void _onRevisionChanged() {
    if (mounted) setState(() {});
    _checkAdmin();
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
          // —— TASK D：发现与 TMDB（API Key 入口 + 发现/票根/日历/
          // 统计/重新认识 LU）。TMDB 是 Emby 库的发现层，归 Emby 区，
          // 不进番剧/全局设置。
          SettingsSection(
            title: const Text('发现与 TMDB'),
            tiles: [
              SettingsTile(
                leading: Icons.key_rounded,
                title: const Text('TMDB API Key'),
                description: Text(
                  TmdbClient.instance.isConfigured
                      ? '已配置 · 发现页与更新日历可用'
                      : '未配置 · 填免费凭据后启用发现页',
                ),
                onPressed: (_) async {
                  await showTmdbApiKeyDialog(context);
                  if (mounted) setState(() {});
                },
              ),
              SettingsTile(
                leading: Icons.explore_rounded,
                title: const Text('发现'),
                description: const Text('趋势、热门与为你推荐，已在库的直接能播'),
                onPressed: (_) => context.pushNamed('/emby/discover'),
              ),
              SettingsTile(
                leading: Icons.confirmation_number_outlined,
                title: const Text('想看票根'),
                description: const Text('一张票收好想看的'),
                onPressed: (_) => context.pushNamed('/emby/watchlist'),
              ),
              SettingsTile(
                leading: Icons.calendar_month_outlined,
                title: const Text('更新日历'),
                description: const Text('本周哪天更新、看到第几集'),
                onPressed: (_) => context.pushNamed('/emby/calendar'),
              ),
              SettingsTile(
                leading: Icons.bar_chart_rounded,
                title: const Text('观看统计'),
                description: const Text('今日 / 最近 7 天 / 本週（时长为估算）'),
                onPressed: (_) => context.pushNamed('/emby/stats'),
              ),
              SettingsTile(
                leading: Icons.auto_awesome_rounded,
                title: const Text('重新认识 LU'),
                description: const Text('六页导览：海报云、票根、日历与统计'),
                onPressed: (_) => context.pushNamed('/emby/rediscover'),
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
          SettingsSection(
            title: const Text('元数据'),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.auto_fix_high_rounded,
                title: const Text('自动刮削'),
                description: Text(_autoScrapeDescription),
                initialValue: EmbyAutoScrapePrefs.enabled,
                onToggle: (value) async {
                  await EmbyAutoScrapePrefs.setEnabled(
                    value ?? !EmbyAutoScrapePrefs.enabled,
                  );
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
