import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/utils/immersive_theme.dart';
import 'package:XL/utils/motion.dart';

/// 一个导航目标。
class KazumiTabItem {
  const KazumiTabItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// 悬浮胶囊导航条，双材质：
/// - 液态玻璃开：`liquid_glass_widgets` 的 [GlassTabBar.bottom]
///   （真折射 + 果冻指示器，参数走指南的 frost 映射）。
/// - 液态玻璃关：优化实色胶囊——同高度、同边距、同圆角、同标签，
///   实色底 + 发丝描边 + 柔和投影 + 选中胶囊 + 按压缩放。
///   切换的是材质，不是版式，更不回退旧底栏。
class KazumiTabBar extends StatelessWidget {
  const KazumiTabBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<KazumiTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  static const double height = immersiveTabBarHeight;
  static const double _sideMargin = 14;
  static const double _bottomGap = immersiveTabBarGap;

  /// 内容区需要给导航条留出的高度，页面底部留白可以直接引用。
  static double reservedHeight(BuildContext context) =>
      immersiveTabBarInset(context);

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return LuGlassBuilder(
      builder: (context, state) {
        if (state.enabled) {
          final dark = Theme.of(context).brightness == Brightness.dark;
          final active =
              dark ? const Color(0xFF9DB4D8) : const Color(0xFF3A5680);
          return Padding(
            padding: EdgeInsets.only(bottom: _bottomGap + bottomInset),
            child: GlassTabBar.bottom(
              tabs: [
                for (final item in items)
                  GlassTab(
                    icon: Icon(item.icon),
                    activeIcon: Icon(item.selectedIcon),
                    label: item.label,
                    semanticLabel: item.label,
                  ),
              ],
              selectedIndex: selectedIndex,
              onTabSelected: (index) {
                if (index == selectedIndex) return;
                KazumiHaptics.select();
                onSelected(index);
              },
              barHeight: height,
              barBorderRadius: height / 2,
              horizontalPadding: _sideMargin,
              verticalPadding: 0,
              iconSize: 21,
              labelFontSize: 10.5,
              selectedIconColor: active,
              selectedLabelColor: active,
              unselectedIconColor: const Color(0xFF8E8E93),
              unselectedLabelColor: const Color(0xFF8E8E93),
              settings: luBuildSettings(frostEnabled: state.frostEnabled),
            ),
          );
        }
        return _SolidTabBar(
          items: items,
          selectedIndex: selectedIndex,
          onSelected: onSelected,
          bottomInset: bottomInset,
        );
      },
    );
  }
}

/// 优化实色胶囊：与玻璃版同布局，材质换成实色 + 描边 + 投影。
class _SolidTabBar extends StatelessWidget {
  const _SolidTabBar({
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    required this.bottomInset,
  });

  final List<KazumiTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = KazumiMotion.reduceMotion(context);
    final active = dark ? const Color(0xFF9DB4D8) : const Color(0xFF3A5680);
    final radius = KazumiTabBar.height / 2;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        KazumiTabBar._sideMargin,
        0,
        KazumiTabBar._sideMargin,
        KazumiTabBar._bottomGap + bottomInset,
      ),
      child: RepaintBoundary(
        child: Container(
          height: KazumiTabBar.height,
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF232228) : LuSurfacePalette.lightCard,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: dark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.06),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.42 : 0.14),
                blurRadius: 26,
                offset: const Offset(0, 8),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.22 : 0.06),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slot = constraints.maxWidth / items.length;
              const inset = 7.0;
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration:
                        reduceMotion ? Duration.zero : KazumiMotion.slow,
                    curve: KazumiMotion.spring,
                    left: slot * selectedIndex + inset,
                    top: 6,
                    bottom: 6,
                    width: slot - inset * 2,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: active.withValues(alpha: dark ? 0.20 : 0.14),
                        borderRadius: BorderRadius.circular(radius - 6),
                        border: Border.all(
                          color: active.withValues(alpha: 0.16),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var index = 0; index < items.length; index++)
                        Expanded(
                          child: _SolidTabButton(
                            item: items[index],
                            selected: index == selectedIndex,
                            activeColor: active,
                            onTap: () {
                              if (index == selectedIndex) return;
                              KazumiHaptics.select();
                              onSelected(index);
                            },
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SolidTabButton extends StatefulWidget {
  const _SolidTabButton({
    required this.item,
    required this.selected,
    required this.activeColor,
    required this.onTap,
  });

  final KazumiTabItem item;
  final bool selected;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  State<_SolidTabButton> createState() => _SolidTabButtonState();
}

class _SolidTabButtonState extends State<_SolidTabButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    const inactive = Color(0xFF8E8E93);
    final color = widget.selected ? widget.activeColor : inactive;
    final duration = KazumiMotion.scale(context, KazumiMotion.base);
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.item.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          duration: duration,
          curve: KazumiMotion.spring,
          scale: _pressed ? 0.94 : (widget.selected ? 1.04 : 1.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                widget.selected
                    ? widget.item.selectedIcon
                    : widget.item.icon,
                size: 21,
                color: color,
              ),
              const SizedBox(height: 3),
              Text(
                widget.item.label,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.05,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
