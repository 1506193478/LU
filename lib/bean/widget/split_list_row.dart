import 'package:flutter/material.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/utils/motion.dart';

const double splitListOuterRadius = 20;
const double splitListInnerRadius = 4;
const double splitListRowGap = 4;

const Duration splitListMotionDuration = Duration(milliseconds: 250);
const Curve splitListMotionCurve = Curves.easeInOutCubic;

/// 分组列表里的一行。
///
/// 视觉上是"一块粘土砖"：左上受光、右下背光的渐变 + 0.5px 高光边。
/// 按下时渐变方向翻过来并下沉 1px —— 和 [ClayButton] 同一套受压逻辑，
/// 所以整块砖看起来是被按进页面里的，而不是换了个颜色。
///
/// 行与行之间留 4px 缝隙、只有首尾行用大圆角，所以一列读起来是一条
/// 被切成若干块的板子。这个结构全项目都在用（设置、来源检索、弹幕选择），
/// 改这里等于一起改。
class SplitListRow extends StatefulWidget {
  const SplitListRow({
    super.key,
    required this.child,
    this.topRadius = splitListInnerRadius,
    this.bottomRadius = splitListInnerRadius,
    this.pressedRadius = splitListOuterRadius,
    this.onTap,
    this.surface = true,
  });

  final Widget child;

  final double topRadius;
  final double bottomRadius;

  /// 保留参数以兼容旧调用点；粘土按压靠渐变反向表达，不再改圆角
  /// （圆角突变在粘土材质上会显得像"跳了一下"）。
  final double pressedRadius;
  final VoidCallback? onTap;

  /// 是否自带卡片底。分组内由分组卡统一画材质面，传 false 透出。
  final bool surface;

  /// Forward a child InkWell's onHighlightChanged here.
  static ValueChanged<bool>? pressReporterOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_SplitRowScope>()
        ?.onPressChanged;
  }

  @override
  State<SplitListRow> createState() => _SplitListRowState();
}

class _SplitListRowState extends State<SplitListRow> {
  bool _pressed = false;

  void _reportPress(bool pressed) {
    if (_pressed == pressed) return;
    setState(() => _pressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final child = widget.onTap == null
        ? widget.child
        : InkWell(
            onTap: widget.onTap,
            onHighlightChanged: _reportPress,
            child: widget.child,
          );

    final BorderRadius radius = BorderRadius.vertical(
      top: Radius.circular(widget.topRadius),
      bottom: Radius.circular(widget.bottomRadius),
    );

    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : KazumiMotion.fast,
      curve: splitListMotionCurve,
      clipBehavior: Clip.antiAlias,
      // 按下只做 1px 下沉 + 底色压深，不再翻渐变、不再有粘土的高光边。
      transform: Matrix4.translationValues(0, _pressed ? 1 : 0, 0),
      transformAlignment: Alignment.center,
      decoration: BoxDecoration(
        // 未按下透明，透出分组卡的双材质面；按下压深 + 1px 下沉。
        color: _pressed
            ? PvColors.searchFill(context)
            : (widget.surface ? PvColors.card(context) : Colors.transparent),
        borderRadius: radius,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: ListTileTheme(
          data: theme.listTileTheme.copyWith(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            titleTextStyle: theme.textTheme.bodyLarge
                ?.copyWith(color: PvColors.ink(context)),
            subtitleTextStyle: theme.textTheme.bodyMedium
                ?.copyWith(color: PvColors.ink3(context)),
          ),
          child: _SplitRowScope(onPressChanged: _reportPress, child: child),
        ),
      ),
    );
  }
}

class _SplitRowScope extends InheritedWidget {
  const _SplitRowScope({required this.onPressChanged, required super.child});

  final ValueChanged<bool> onPressChanged;

  // The callback always targets the same state.
  @override
  bool updateShouldNotify(_SplitRowScope oldWidget) => false;
}

class SplitListGroup extends StatelessWidget {
  const SplitListGroup({
    super.key,
    required this.children,
    this.outerRadius = splitListOuterRadius,
  });

  final List<Widget> children;

  final double outerRadius;

  @override
  Widget build(BuildContext context) {
    // 双材质分组卡：同圆角、同行高、同发丝线，只换材质。
    // 玻璃开 = 半透明毛玻璃面 + 高光描边；关 = 优化实色面 + 描边 + 投影。
    // 不把玻璃控件塞进 GlassContainer（包文档的反模式，会降折射并裁动画），
    // 所以这里用材质色面承载，开关/底栏等控件各自用真玻璃。
    return LuGlassBuilder(
      builder: (context, state) {
        final dark = PvColors.isDark(context);
        final card = PvColors.card(context);
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: state.enabled
                ? card.withValues(alpha: state.frostEnabled ? 0.78 : 0.88)
                : card,
            borderRadius: BorderRadius.circular(outerRadius),
            border: Border.all(
              color: state.enabled
                  ? (dark
                      ? Colors.white.withValues(alpha: 0.14)
                      : Colors.white.withValues(alpha: 0.65))
                  : PvColors.hair(context),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.24 : 0.06),
                blurRadius: state.enabled ? 18 : 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < children.length; i++) ...[
            if (i > 0)
              Container(
                height: 0.8,
                margin: const EdgeInsets.only(left: 16),
                color: PvColors.hair(context),
              ),
            SplitListRow(
              topRadius: 0,
              bottomRadius: 0,
              pressedRadius: outerRadius,
              surface: false,
              child: children[i],
            ),
          ],
          ],
          ),
        );
      },
    );
  }
}
