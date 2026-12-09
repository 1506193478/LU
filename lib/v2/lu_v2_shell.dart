import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';

import 'package:XL/pages/collect/collect_controller.dart';
import 'package:XL/theme/glass/lu_glass_kit.dart';
import 'package:XL/theme/glass/lu_glass_tokens.dart';
import 'package:XL/theme/lu_glass.dart';
import 'package:XL/v2/pages/lu_v2_media_page.dart';
import 'package:XL/v2/pages/lu_v2_resources_page.dart';
import 'package:XL/v2/pages/lu_v2_settings_page.dart';
import 'package:XL/v2/pages/lu_v2_watching_page.dart';

/// v2 导航壳。
///
/// 结构照 CapyPlayer 1.1.9（App Store 截图 + ipa 反查确认）：
///
///   底栏 = 4 个页签的玻璃胶囊 + 右侧一颗独立的圆形搜索钮
///     Media      媒体库（海报网格）
///     Watching   在看（继续观看）
///     Resources  媒体服务器
///     Settings   设置
///
/// 跟老壳（[KazumiTabBar] 的 5 页签）不是同一个东西，也不共用路由：
/// v2 挂在 `/v2`，老页面原样保留。这样新 UI 能装上看，旧功能不丢，
/// 一个页签迁完就换一个，不用一次性推倒。
class LuV2Shell extends StatefulWidget {
  const LuV2Shell({super.key});

  static const String routePath = '/v2';

  @override
  State<LuV2Shell> createState() => _LuV2ShellState();
}

class _LuV2ShellState extends State<LuV2Shell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    // 追番库是懒加载的：老收藏页在自己的 initState 里 loadCollectibles()。
    // v2 的媒体库和「在看」都读同一份数据，在壳这里拉一次，
    // 两个页签都拿得到；放在单个页里的话另一个页签就是空的。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      inject<CollectController>().loadCollectibles();
    });
  }

  static const List<_V2Tab> _tabs = <_V2Tab>[
    _V2Tab(
      icon: Icons.grid_view_rounded,
      activeIcon: Icons.grid_view_rounded,
      label: '媒体库',
    ),
    _V2Tab(
      icon: Icons.play_circle_outline_rounded,
      activeIcon: Icons.play_circle_fill_rounded,
      label: '在看',
    ),
    _V2Tab(
      icon: Icons.dns_outlined,
      activeIcon: Icons.dns_rounded,
      label: '服务器',
    ),
    _V2Tab(
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings_rounded,
      label: '设置',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final bool dark = LuGlassTokens.isDark(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBody: true,
      body: Stack(
        children: [
          // 背景：沿用全局 [LuBackdrop] 的预设系统（含新增的「油画」），
          // 玻璃的折射素材全来自这一层。
          Positioned.fill(child: LuBackdrop(child: const SizedBox.shrink())),
          // 底部压一层暗角：内容滚到底时不会和底栏糊在一起。
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 170,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      (dark ? Colors.black : Colors.white)
                          .withValues(alpha: 0.22),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: SafeArea(
              bottom: false,
              child: IndexedStack(
                index: _index,
                children: const [
                  LuV2MediaPage(),
                  LuV2WatchingPage(),
                  LuV2ResourcesPage(),
                  LuV2SettingsPage(),
                ],
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildDock(context),
          ),
        ],
      ),
    );
  }

  // ── 底栏 ────────────────────────────────────────────────────────────

  Widget _buildDock(BuildContext context) {
    final double safe = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        LuGlassTokens.navInset,
        0,
        LuGlassTokens.navInset,
        safe + LuGlassTokens.navBottom,
      ),
      child: Row(
        children: [
          Expanded(child: _buildTabBar(context)),
          const SizedBox(width: LuGlassTokens.s10),
          _buildSearchButton(context),
        ],
      ),
    );
  }

  Widget _buildTabBar(BuildContext context) {
    return SizedBox(
      height: LuGlassTokens.navHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final double slot = constraints.maxWidth / _tabs.length;
          return Stack(
            children: [
              // 玻璃底
              Positioned.fill(
                child: LuGlassKit.nav(
                  context: context,
                  radius: LuGlassTokens.navRadius,
                  child: const SizedBox.expand(),
                ),
              ),
              // 选中指示：一块更亮的玻璃，跟着 tab 滑。
              AnimatedPositioned(
                duration: LuGlassTokens.dNormal,
                curve: LuGlassTokens.cSpring,
                left: slot * _index + 6,
                top: 6,
                bottom: 6,
                width: slot - 12,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: (LuGlassTokens.isDark(context)
                            ? Colors.white
                            : Colors.black)
                        .withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(
                      LuGlassTokens.navRadius - 8,
                    ),
                  ),
                ),
              ),
              // tab 内容
              Row(
                children: [
                  for (int i = 0; i < _tabs.length; i++)
                    Expanded(
                      child: _V2TabButton(
                        tab: _tabs[i],
                        selected: i == _index,
                        onTap: () => setState(() => _index = i),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSearchButton(BuildContext context) {
    return SizedBox(
      height: LuGlassTokens.navHeight,
      width: LuGlassTokens.navHeight,
      child: LuGlassKit.nav(
        context: context,
        radius: LuGlassTokens.navHeight / 2,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(LuGlassTokens.navHeight / 2),
            onTap: _openSearch,
            child: Center(
              child: Icon(
                Icons.search_rounded,
                size: 22,
                color: LuGlassTokens.ink(context),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openSearch() {
    context.pushNamed('/v2/search');
  }
}

class _V2Tab {
  const _V2Tab({
    required this.icon,
    required this.activeIcon,
    required this.label,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
}

class _V2TabButton extends StatelessWidget {
  const _V2TabButton({
    required this.tab,
    required this.selected,
    required this.onTap,
  });

  final _V2Tab tab;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color fg = selected
        ? LuGlassTokens.ink(context)
        : LuGlassTokens.ink3(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(selected ? tab.activeIcon : tab.icon, size: 21, color: fg),
          const SizedBox(height: 3),
          Text(
            tab.label,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// v2 页面共用的顶栏：左侧大标题 + 右侧动作。
///
/// 不做 iOS 那种"滚动收进小标题"的两段式 —— 那需要每个页面都接滚动控制器，
/// 收益不抵复杂度。这里用固定大标题，滚到顶就停住。
class LuV2AppBar extends StatelessWidget {
  const LuV2AppBar({
    super.key,
    required this.title,
    this.actions = const <Widget>[],
    this.leading,
  });

  final String title;
  final List<Widget> actions;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        LuGlassTokens.pageH,
        LuGlassTokens.s8,
        LuGlassTokens.s8,
        0,
      ),
      child: Row(
        children: [
          ?leading,
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LuGlassTokens.fLarge,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.6,
                color: LuGlassTokens.ink(context),
              ),
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// v2 页面里常用的圆形玻璃动作按钮（顶栏右侧那一排）。
class LuV2GlassAction extends StatelessWidget {
  const LuV2GlassAction({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: LuGlassTokens.s6),
      child: LuGlassKit.iconButton(
        context: context,
        icon: icon,
        onTap: onTap,
        size: LuGlassTokens.iconButton,
        tooltip: tooltip,
      ),
    );
  }
}

/// v2 页面的通用骨架：背景透明 + 可滚动内容 + 底部给 dock 留白。
class LuV2PageScaffold extends StatelessWidget {
  const LuV2PageScaffold({
    super.key,
    required this.title,
    required this.slivers,
    this.actions = const <Widget>[],
    this.leading,
    this.header,
  });

  final String title;
  final List<Widget> slivers;
  final List<Widget> actions;
  final Widget? leading;

  /// 顶栏下方、列表上方的额外内容（比如分段控件）。
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final double safe = MediaQuery.paddingOf(context).bottom;
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: LuV2AppBar(
            title: title,
            actions: actions,
            leading: leading,
          ),
        ),
        if (header != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                LuGlassTokens.pageH,
                LuGlassTokens.s12,
                LuGlassTokens.pageH,
                0,
              ),
              child: header,
            ),
          ),
        ...slivers,
        // 底部留白：dock 62 + 下边距 22 + 安全区 + 呼吸
        SliverToBoxAdapter(
          child: SizedBox(
            height: LuGlassTokens.pageBottom + safe,
          ),
        ),
      ],
    );
  }
}
