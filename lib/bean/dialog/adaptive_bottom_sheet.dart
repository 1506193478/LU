// Adapted from m3e_core 1.1.2's M3EBottomSheet (MIT).
// Copyright (c) 2026 Mudit Purohit. See licenses/m3e_core.txt.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';
import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/pages/emby/emby_preview_style.dart';
import 'package:XL/utils/motion.dart';

BoxConstraints _adaptiveBottomSheetConstraints(
  BuildContext context, {
  required double maxHeightFactor,
  required double compactLandscapeMaxHeightFactor,
}) {
  final size = MediaQuery.sizeOf(context);
  final isLandscape = size.width > size.height;
  final useFullWidth = !isLandscape && size.width < 600;
  final maxWidth =
      useFullWidth ? size.width : math.min(size.width * 0.72, 640.0);
  final useExpandedLandscapeHeight = isLandscape && size.height < 600;
  final maxHeight = size.height *
      (useExpandedLandscapeHeight
          ? compactLandscapeMaxHeightFactor
          : maxHeightFactor);

  return BoxConstraints(
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}

// Native route motion and the extra surface entrance spring are separate.
//
// 路由这一段以前是 250/200ms + Easing.legacyDecelerate，跟全局节奏表
// （240/160/320）对不上，同一个 App 里弹层的"进出速度"和页面切换、按钮
// 反馈是三种手感。现在直接取 KazumiMotion 的 token，曲线也用同一套：
// 进场用 emphasized（起步快、收尾稳），退场用 standard（不拖尾巴）。
const AnimationStyle _materialSheetAnimationStyle = AnimationStyle(
  duration: KazumiMotion.base,
  reverseDuration: KazumiMotion.fast,
  curve: KazumiMotion.emphasized,
  reverseCurve: KazumiMotion.standard,
);

Future<T?> showAdaptiveBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxHeightFactor = 0.75,
  double compactLandscapeMaxHeightFactor = 0.9,
  bool enableDrag = true,
  bool useRootNavigator = false,
  RouteSettings? routeSettings,
}) {
  // 双材质弹层：液态玻璃开走 GlassModalSheet，关走下方优化实色弹层，
  // 同高度约束、同抓手位置，只换材质。
  if (LuLiquidGlass.enabled) {
    return GlassModalSheet.show<T>(
      context: context,
      useRootNavigator: useRootNavigator,
      routeSettings: routeSettings,
      halfSize: maxHeightFactor,
      fullSize: maxHeightFactor,
      initialState: GlassSheetState.half,
      settings: LuLiquidGlass.settings,
      // 播放器弹层浮在视频 platform view 上，避免玻璃体采样不到背景变黑。
      platformViewBackdrop: true,
      topBorderRadius: LuRadius.sheet,
      horizontalMargin: 0,
      bottomMargin: 0,
      builder: (context) => Material(
        type: MaterialType.transparency,
        child: Builder(builder: builder),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    // A single surface owns the handle and background to avoid a second cap.
    backgroundColor: Colors.transparent,
    elevation: 0,
    shape: const RoundedRectangleBorder(),
    clipBehavior: Clip.none,
    constraints: _adaptiveBottomSheetConstraints(
      context,
      maxHeightFactor: maxHeightFactor,
      compactLandscapeMaxHeightFactor: compactLandscapeMaxHeightFactor,
    ),
    isScrollControlled: true,
    enableDrag: enableDrag,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    showDragHandle: false,
    useSafeArea: true,
    sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : _materialSheetAnimationStyle,
    builder: (context) => _MaterialSheetSurface(
      child: Builder(builder: builder),
    ),
  );
}

class _MaterialSheetSurface extends StatefulWidget {
  const _MaterialSheetSurface({required this.child});

  final Widget child;

  @override
  State<_MaterialSheetSurface> createState() => _MaterialSheetSurfaceState();
}

class _MaterialSheetSurfaceState extends State<_MaterialSheetSurface>
    with SingleTickerProviderStateMixin {
  late final _entrance = AnimationController.unbounded(vsync: this);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _started = true;
      _entrance.value = 1;
    } else if (!_started) {
      _started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || MediaQuery.disableAnimationsOf(context)) return;
        _entrance.animateWith(SpringSimulation(
          SpringDescription.withDampingRatio(
            mass: 1,
            stiffness: 380,
            ratio: 0.8,
          ),
          0,
          1,
          0,
          snapToEnd: false,
        ));
      });
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bool dark = theme.brightness == Brightness.dark;
    // 弹层底板与卡面同族：浅色雾面渐变（无纯白）、深色石墨渐变，
    // 与 LuColors.page/card 同一组色，弹层和页面不像两套设计。
    final Color sheetTop = LuColors.card(context);
    final Color sheetBottom = LuColors.page(context);
    // 底部补块用渐变的末端色，弹层回弹过头时不会露出另一种底色。
    final Color background = sheetBottom;
    final surface = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [sheetTop, sheetBottom],
        ),
        borderRadius:
            const BorderRadius.vertical(top: Radius.circular(LuRadius.sheet)),
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06),
          width: 0.5,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Theme(
          data: theme.copyWith(
            scaffoldBackgroundColor: Colors.transparent,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  label: MaterialLocalizations.of(context)
                      .modalBarrierDismissLabel,
                  onDismiss: () => Navigator.of(context).maybePop(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Center(
                      child: Container(
                        width: 36,
                        height: 5,
                        decoration: BoxDecoration(
                          color: colors.onSurfaceVariant.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
                Flexible(child: widget.child),
              ],
            ),
          ),
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.topCenter,
      children: [
        // Cover the bottom gap during spring overshoot.
        Positioned(
          left: 0,
          right: 0,
          bottom: -400,
          height: 450,
          child: ColoredBox(color: background),
        ),
        AnimatedBuilder(
          animation: _entrance,
          child: surface,
          builder: (context, child) => Transform.translate(
            offset: Offset(0, (1 - _entrance.value) * 200),
            child: Opacity(
              opacity: _entrance.value.clamp(0.0, 1.0),
              child: child,
            ),
          ),
        ),
      ],
    );
  }
}
