import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:XL/theme/glass/lu_glass_tokens.dart';

/// 毛玻璃底：把 [source] 虚化后当背景。
///
/// 这就是 CapyPlayer 设置里那条
/// 「Use the current page image as a frosted glass background」。
///
/// 全局背景走 `LuBackdrop`（`lib/theme/lu_glass.dart`，挂在
/// `MaterialApp.builder` 上）。本组件是**页面级**的补充：详情页、Emby 剧集页
/// 这类有大幅封面的页面，把封面虚化当底比用通用渐变更有氛围，
/// 而且封面本身的高频细节正好给玻璃提供折射素材。
///
/// 用法：
/// ```dart
/// Stack(
///   children: [
///     Positioned.fill(child: LuFrostedBackdrop(source: NetworkImgLayer(...))),
///     ListView(...),
///   ],
/// )
/// ```
class LuFrostedBackdrop extends StatelessWidget {
  const LuFrostedBackdrop({
    super.key,
    required this.source,
    this.sigma = 46,
    this.dim = 0.42,
    this.child,
  });

  /// 要被虚化的内容（通常是大封面）。
  final Widget source;

  /// 模糊半径。46 是「看得出轮廓但认不出细节」的位置。
  final double sigma;

  /// 压暗程度。不压暗的话，虚化后的亮部会把玻璃上的白字冲掉。
  final double dim;

  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final bool dark = LuGlassTokens.isDark(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // 放大 1.15 倍再裁：模糊会让边缘发虚，原尺寸铺满时四周会出现
        // 一圈半透明的"毛边"，放大后由父级裁剪掉。
        ClipRect(
          child: Transform.scale(
            scale: 1.15,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
              child: source,
            ),
          ),
        ),
        ColoredBox(
          color: (dark ? Colors.black : Colors.white).withValues(alpha: dim),
        ),
        ?child,
      ],
    );
  }
}

/// 让子页面声明自己的背景色调。
///
/// 页面里读 [LuBackdropScope.of] 拿到色，传给需要染色的组件。
/// 好处是同一个组件在不同页签自动换色，不用每页写一遍。
class LuBackdropScope extends InheritedWidget {
  const LuBackdropScope({
    super.key,
    required this.tint,
    required super.child,
  });

  final Color tint;

  static Color? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LuBackdropScope>()?.tint;

  @override
  bool updateShouldNotify(LuBackdropScope oldWidget) => tint != oldWidget.tint;
}
