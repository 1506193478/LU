import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/bean/appbar/sys_app_bar.dart';
import 'package:XL/bean/settings/settings_detail_scaffold.dart';
import 'package:XL/bean/settings/settings_list.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/pages/settings/player_settings.dart';
import 'package:XL/utils/constants.dart';

class _SettingsCategory {
  const _SettingsCategory({
    required this.label,
    required this.description,
    required this.icon,
    required this.path,
  });

  final String label;
  final String description;
  final IconData icon;
  final String path;
}

class _SettingsGroup {
  const _SettingsGroup({required this.title, required this.categories});

  final String title;
  final List<_SettingsCategory> categories;
}

/// 设置首页按模块分离（Batch E）：番剧 / Emby / 全局。
///
/// 归属判定按「设置项实际被哪个模块读取」，不是按名字猜：
/// - 番剧：番剧播放器、弹幕（Emby 播放器不读弹幕键）、规则源、番剧下载、
///   追番提醒、Bangumi/WebDAV 同步（同步的是追番/历史/弹幕屏蔽词）。
/// - Emby：服务器、媒体库、转码串流、资源库/云盘，只经 Emby 设置枢纽页
///   一个入口进，不在番剧/全局区出现。
/// - 全局：外观（含液态玻璃）、界面、网络（代理/不安全证书两边都用；
///   页内的番剧访问加速已单独标注）、更新、备份、存储、关于。
/// 持久化键一律不变，只动 UI 分组与入口。
const List<_SettingsGroup> _settingsGroups = [
  _SettingsGroup(
    title: '番剧',
    categories: [
      _SettingsCategory(
        label: '番剧播放设置',
        description: '番剧播放器的解码、渲染与播放行为',
        icon: Icons.display_settings_rounded,
        path: '/settings/player',
      ),
      _SettingsCategory(
        label: '弹幕设置',
        description: '番剧弹幕来源与显示效果',
        icon: Icons.subtitles_rounded,
        path: '/settings/danmaku',
      ),
      _SettingsCategory(
        label: '操作设置',
        description: '番剧播放器按键映射',
        icon: Icons.keyboard_rounded,
        path: '/settings/keyboard',
      ),
      _SettingsCategory(
        label: '规则管理',
        description: '番剧资源规则',
        icon: Icons.extension_rounded,
        path: '/settings/plugin',
      ),
      _SettingsCategory(
        label: '下载设置',
        description: '番剧下载并发数与弹幕缓存',
        icon: Icons.downloading_rounded,
        path: '/settings/download-settings',
      ),
      _SettingsCategory(
        label: '追番更新提醒',
        description: '放送日本地通知提醒',
        icon: Icons.notifications_active_rounded,
        path: '/settings/anime-reminders',
      ),
      _SettingsCategory(
        label: '同步设置',
        description: 'Bangumi 追番同步与 WebDAV 多设备同步',
        icon: Icons.cloud_rounded,
        path: '/settings/sync',
      ),
    ],
  ),
  _SettingsGroup(
    title: 'Emby',
    categories: [
      _SettingsCategory(
        label: 'Emby 设置',
        description: '服务器、媒体库、转码串流与资源库',
        icon: Icons.dns_rounded,
        path: '/settings/emby',
      ),
    ],
  ),
  _SettingsGroup(
    title: '全局',
    categories: [
      _SettingsCategory(
        label: '外观设置',
        description: '主题、配色、字体与液态玻璃',
        icon: Icons.palette_rounded,
        path: '/settings/theme',
      ),
      _SettingsCategory(
        label: '界面设置',
        description: '启动、窗口行为与番剧展示信息',
        icon: Icons.pages_rounded,
        path: '/settings/interface',
      ),
      _SettingsCategory(
        label: '网络设置',
        description: '代理、不安全证书与番剧访问加速',
        icon: Icons.language_rounded,
        path: '/settings/proxy',
      ),
      _SettingsCategory(
        label: '更新设置',
        description: '应用与番剧规则更新',
        icon: Icons.update_rounded,
        path: '/settings/update',
      ),
      _SettingsCategory(
        label: '备份与迁移',
        description: '导出/导入全量配置包',
        icon: Icons.backup_rounded,
        path: '/settings/backup',
      ),
      _SettingsCategory(
        label: '存储与日志',
        description: '图片缓存与错误日志',
        icon: Icons.storage_rounded,
        path: '/settings/storage',
      ),
      _SettingsCategory(
        label: '关于',
        description: '版本与开源信息',
        icon: Icons.info_outline_rounded,
        path: '/settings/about',
      ),
    ],
  ),
];

String _normalizePath(String path) =>
    path.endsWith('/') ? path.substring(0, path.length - 1) : path;

bool _isWithinPath(String location, String path) =>
    location == path || location.startsWith('$path/');

String _categoryPath(String location) {
  if (location == '/settings') {
    return '/settings/player';
  }
  if (_isWithinPath(location, '/settings/bangumi') ||
      _isWithinPath(location, '/settings/webdav')) {
    return '/settings/sync';
  }
  for (final group in _settingsGroups) {
    for (final category in group.categories) {
      if (_isWithinPath(location, category.path)) {
        return category.path;
      }
    }
  }
  return location;
}

class _SettingsCategorySelected extends Notification {
  const _SettingsCategorySelected(this.path);

  final String path;
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.location});

  final String location;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _outletKey = GlobalKey<RouterOutletState>();
  Object? _categoryNavigation;
  late String _location = _normalizePath(widget.location);

  String get _selectedCategoryPath => _categoryPath(_location);
  bool get _isSecondaryRoute =>
      _location != '/settings' && _location != _selectedCategoryPath;

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      _categoryNavigation = null;
      _location = _normalizePath(widget.location);
    }
  }

  void _replaceCategory(String path) {
    final outlet = _outletKey.currentState!;
    // Nested pushes leave _location unchanged, so check the stack as well.
    if (!outlet.canPop &&
        !_isSecondaryRoute &&
        _selectedCategoryPath == path) {
      return;
    }
    _categoryNavigation = null;
    outlet.navigate(path);
    setState(() => _location = path);
  }

  Future<void> _pushCategory(String path) async {
    if (_categoryNavigation != null) return;
    final navigation = Object();
    final previousLocation = _location;
    _categoryNavigation = navigation;
    setState(() => _location = path);
    await _outletKey.currentState!.push<void>(path);
    // Ignore completions from history replaced by a rail selection.
    if (!mounted || _categoryNavigation != navigation) return;
    setState(() {
      _categoryNavigation = null;
      _location = previousLocation;
    });
  }

  void _goBack() {
    if (_outletKey.currentState?.maybePop() ?? false) return;
    _exitSettings();
  }

  void _exitSettings() {
    if (!context.maybePop()) context.navigate('/tab/my');
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth > LayoutBreakpoint.compact['width']!;
      return NavigatorPopHandler<Object?>(
        onPopWithResult: (_) => _goBack(),
        child: Scaffold(
          appBar: wide
              ? SysAppBar(
                  title: const Text('设置'),
                  leading: BackButton(onPressed: _exitSettings),
                )
              : null,
          body: SafeArea(
            top: false,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Keep the outlet at the same tree position on resize.
                SizedBox(
                  width: wide ? 280 : 0,
                  child: Offstage(
                    offstage: !wide,
                    child: _SettingsMenu(
                      wide: true,
                      selectedPath: _selectedCategoryPath,
                      onSelect: _replaceCategory,
                    ),
                  ),
                ),
                Expanded(
                  child: SettingsPaneScope(
                    embedded: wide,
                    showBackButton: _isSecondaryRoute,
                    onBack: _goBack,
                    child: NotificationListener<_SettingsCategorySelected>(
                      onNotification: (notification) {
                        _pushCategory(notification.path);
                        return true;
                      },
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          pageTransitionsTheme: settingsPageTransitionsTheme,
                        ),
                        child: RouterOutlet(key: _outletKey),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}

class SettingsIndexPage extends StatelessWidget {
  const SettingsIndexPage({super.key});

  @override
  Widget build(BuildContext context) {
    if (SettingsPaneScope.of(context)?.embedded ?? false) {
      return const PlayerSettingsPage();
    }
    return Scaffold(
      backgroundColor: LuColors.page(context),
      appBar: SysAppBar(
        title: const Text('设置'),
        leading: BackButton(onPressed: () {
          if (!context.maybePop()) context.navigate('/tab/my');
        }),
      ),
      body: _SettingsMenu(
        wide: false,
        onSelect: (path) => _SettingsCategorySelected(path).dispatch(context),
      ),
    );
  }
}

class _SettingsMenu extends StatelessWidget {
  const _SettingsMenu({
    required this.wide,
    this.selectedPath,
    required this.onSelect,
  });

  final bool wide;
  final String? selectedPath;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: ListView(
        padding: wide
            ? const EdgeInsets.fromLTRB(4, 0, 0, 12)
            : const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          for (final group in _settingsGroups)
            if (wide) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 16, 28, 8),
                child: Text(group.title, style: LuText.groupLabel(context)),
              ),
              for (final category in group.categories)
                _RailDestination(
                  category: category,
                  selected: selectedPath == category.path,
                  onTap: () => onSelect(category.path),
                ),
            ] else ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 7),
                child: Text(group.title, style: LuText.groupLabel(context)),
              ),
              LuGroup(
                margin: EdgeInsets.zero,
                children: [
                  for (var i = 0; i < group.categories.length; i++) ...[
                    if (i > 0)
                      Container(
                        height: 0.8,
                        margin: const EdgeInsets.only(left: 15),
                        color: LuColors.hair(context),
                      ),
                    SettingsCategoryTile(
                      icon: group.categories[i].icon,
                      title: group.categories[i].label,
                      description: group.categories[i].description,
                      onTap: () => onSelect(group.categories[i].path),
                    ),
                  ],
                ],
              ),
            ],
        ],
      ),
    );
  }
}

class _RailDestination extends StatelessWidget {
  const _RailDestination({
    required this.category,
    required this.selected,
    required this.onTap,
  });

  final _SettingsCategory category;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final foreground = selected
        ? LuColors.subInk(context)
        : LuColors.ink2(context);

    final Widget row = Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              const SizedBox(width: 16),
              Icon(category.icon, size: 24, color: foreground),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  category.label,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: -0.2,
                    color: foreground,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 12),
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      // 选中项是一枚淡蓝胶囊（LU 的 `.subcap`），未选中什么都不画，只留文字。
      child: selected
          ? Container(
              decoration: BoxDecoration(
                color: LuColors.subCap(context),
                borderRadius: BorderRadius.circular(28),
              ),
              clipBehavior: Clip.antiAlias,
              child: row,
            )
          : ClipRRect(borderRadius: BorderRadius.circular(28), child: row),
    );
  }
}
