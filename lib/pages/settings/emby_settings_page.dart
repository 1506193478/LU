import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:XL/pages/emby/emby_orientation_settings.dart';
import 'package:XL/pages/emby/emby_stream_settings_page.dart';
import 'package:XL/services/emby/emby_orientation_prefs.dart';
import 'package:XL/services/emby/emby_auto_scrape.dart';
import 'package:XL/services/emby/emby_home_prefs.dart';
import 'package:XL/services/emby/emby_service.dart';
import 'package:XL/services/emby/emby_stream_prefs.dart';
import 'package:XL/pages/discover/discover_widgets.dart';
import 'package:XL/pages/emby/emby_badges.dart';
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
                  'Emby 保持手动登录',
                ),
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
                title: const Text('TMDB 连接设置'),
                description: Text(
                  TmdbClient.instance.customApiKey.isEmpty
                      ? '内置 Key 已启用 · 接口/代理/Key 均可自定义'
                      : '已使用自定义 Key · 接口/代理均可自定义',
                ),
                onPressed: (_) async {
                  await showTmdbApiKeyDialog(context);
                  if (mounted) setState(() {});
                },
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
            title: const Text('屏幕方向'),
            tiles: [
              SettingsTile(
                leading: Icons.screen_rotation_rounded,
                title: const Text('进入播放器屏幕方向'),
                value: Text(EmbyOrientationPrefs.enterMode.label),
                trailing: const Icon(Icons.unfold_more_rounded),
                onPressed: (_) async {
                  if (await EmbyOrientationSettingActions.pickEnterMode(
                        context,
                      ) &&
                      mounted) {
                    setState(() {});
                  }
                },
              ),
              SettingsTile(
                leading: Icons.swap_horiz_rounded,
                title: const Text('切换视频后屏幕方向'),
                value: Text(EmbyOrientationPrefs.switchMode.label),
                trailing: const Icon(Icons.unfold_more_rounded),
                onPressed: (_) async {
                  if (await EmbyOrientationSettingActions.pickSwitchMode(
                        context,
                      ) &&
                      mounted) {
                    setState(() {});
                  }
                },
              ),
              SettingsTile(
                leading: Icons.stay_current_landscape_rounded,
                title: const Text('设备横屏方向'),
                value: Text(EmbyOrientationPrefs.landscapeSide.label),
                trailing: const Icon(Icons.unfold_more_rounded),
                onPressed: (_) async {
                  if (await EmbyOrientationSettingActions.pickLandscapeSide(
                        context,
                      ) &&
                      mounted) {
                    setState(() {});
                  }
                },
              ),
            ],
          ),
          SettingsSection(
            title: const Text('首页轨道'),
            tiles: [
              for (final entry in EmbyHomePrefs.rails.entries)
                SettingsTile.switchTile(
                  leading: Icons.view_carousel_outlined,
                  title: Text(entry.value),
                  description: const Text('在 Emby 首页显示这条轨道'),
                  initialValue: EmbyHomePrefs.visible(entry.key),
                  onToggle: (value) async {
                    await EmbyHomePrefs.setVisible(
                      entry.key,
                      value ?? !EmbyHomePrefs.visible(entry.key),
                    );
                    if (mounted) setState(() {});
                  },
                ),
            ],
          ),
          SettingsSection(
            title: const Text('媒体徽章'),
            tiles: [
              // 透明水印字标预览：深色底模拟海报，改设置即时变。
              SettingsTile(
                leading: Icons.workspace_premium_outlined,
                title: const Text('徽章预览'),
                description: const Text('透明字标，不遮海报；金=最高规格，蓝=高清，红=直播'),
                value: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1B2436),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const EmbyBadgeRow(
                    badges: [
                      EmbyBadge('4K', EmbyBadgeKind.resolution),
                      EmbyBadge('Dolby Vision', EmbyBadgeKind.hdr),
                      EmbyBadge('Dolby Atmos', EmbyBadgeKind.audio),
                      EmbyBadge('直播', EmbyBadgeKind.type),
                    ],
                    alignment: WrapAlignment.start,
                    onDark: true,
                  ),
                ),
              ),
              for (final category in EmbyBadgeCategory.values)
                SettingsTile.switchTile(
                  leading: Icons.label_outline_rounded,
                  title: Text('${category.label}徽章'),
                  description: Text(category.description),
                  initialValue: EmbyBadgePrefs.isEnabled(category),
                  onToggle: (value) async {
                    await EmbyBadgePrefs.setCategoryEnabled(
                      category,
                      value ?? !EmbyBadgePrefs.isEnabled(category),
                    );
                    if (mounted) setState(() {});
                  },
                ),
              SettingsSliderTile(
                leading: Icons.format_size_rounded,
                title: const Text('徽章大小'),
                value: EmbyBadgePrefs.sizeScale,
                valueLabel: '${(EmbyBadgePrefs.sizeScale * 100).round()}%',
                min: 0.8,
                max: 1.3,
                divisions: 10,
                onChanged: (value) async {
                  await EmbyBadgePrefs.setSizeScale(value);
                  if (mounted) setState(() {});
                },
              ),
              SettingsSliderTile(
                leading: Icons.opacity_rounded,
                title: const Text('底衬浓度'),
                description: const Text('0% 为全透明；亮海报上看不清时拉一点暗衬'),
                value: EmbyBadgePrefs.backdropAlpha,
                valueLabel: '${(EmbyBadgePrefs.backdropAlpha * 100).round()}%',
                min: 0,
                max: 0.45,
                divisions: 45,
                onChanged: (value) async {
                  await EmbyBadgePrefs.setBackdropAlpha(value);
                  if (mounted) setState(() {});
                },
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
