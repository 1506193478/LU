import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:XL/theme/glass/lu_glass_tokens.dart';

/// 液态玻璃组件库。
///
/// 分三档，跟 [LuGlassTokens] 对齐：
///   - [LuGlassKit.nav] / [LuGlassKit.appBar] —— 导航层，薄玻璃
///   - [LuGlassKit.sheet] / [LuGlassKit.menu] —— 浮层，厚玻璃
///   - [LuGlassKit.card] / [LuGlassKit.group] —— 内容层，重玻璃（压得住字）
///
/// 所有组件在 `LuLiquidGlass.enabled == false` 或设备不支持 shader 时，
/// 会自动退回 `BackdropFilter` 或实色底 —— 由包内部的 `AdaptiveGlass` 负责，
/// 调用点不用判断平台。
class LuGlassKit {
  LuGlassKit._();

  // ── 导航层 ────────────────────────────────────────────────────────────

  /// 悬浮导航胶囊（底栏、二级 dock、工具条）。
  ///
  /// 用 [useOwnLayer] 让它单独占一个合成层：这样内部按钮的玻璃不会和
  /// 外部内容卡的玻璃叠在一起变成双层模糊。
  static Widget nav({
    required BuildContext context,
    required Widget child,
    double? height,
    double radius = LuGlassTokens.navRadius,
    EdgeInsetsGeometry? padding,
    Key? key,
  }) {
    if (!LuLiquidGlassCompat.enabled) {
      return _opaqueFallback(
        context: context,
        radius: radius,
        child: child,
      );
    }
    return AdaptiveGlass(
      key: key,
      shape: LuGlassTokens.shape(radius),
      settings: LuGlassTokens.chrome(context),
      quality: GlassQuality.premium,
      useOwnLayer: true,
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: padding ?? EdgeInsets.zero,
          child: child,
        ),
      ),
    );
  }

  /// 顶栏玻璃条。
  ///
  /// 不整块铺满：用渐变 mask 让下沿化开，滚动内容从玻璃里「浮上来」。
  static Widget appBar({
    required BuildContext context,
    required Widget child,
    double height = LuGlassTokens.appBarHeight,
    bool fade = true,
  }) {
    final Widget bar = Container(
      height: height,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: child,
    );
    if (!LuLiquidGlassCompat.enabled) {
      return ColoredBox(
        color: LuGlassTokens.page(context).withValues(alpha: 0.94),
        child: bar,
      );
    }
    final Widget glass = AdaptiveGlass(
      shape: const LiquidRoundedRectangle(borderRadius: 0),
      settings: LuGlassTokens.chrome(context),
      quality: GlassQuality.premium,
      useOwnLayer: true,
      child: bar,
    );
    if (!fade) return glass;
    // 下沿 26% 化开，避免一条硬边横在内容上。
    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0, 0.74, 1],
      ).createShader(rect),
      blendMode: BlendMode.dstIn,
      child: glass,
    );
  }

  // ── 内容层 ────────────────────────────────────────────────────────────

  /// 内容卡：重玻璃。
  ///
  /// 这一层必须压得住字。参数见 [LuGlassTokens.content] —— 白高光 + 深底
  /// 两层叠，视觉上仍是玻璃（边缘折射、高光都在），但背后海报不会把
  /// 房号、标题冲穿。
  static Widget card({
    required BuildContext context,
    required Widget child,
    double radius = LuGlassTokens.rCard,
    EdgeInsetsGeometry padding = const EdgeInsets.all(LuGlassTokens.s16),
    bool clip = false,
    Key? key,
  }) {
    if (!LuLiquidGlassCompat.enabled) {
      return Container(
        key: key,
        padding: padding,
        decoration: BoxDecoration(
          color: LuGlassTokens.isDark(context)
              ? const Color(0xFF1C1C22)
              : Colors.white,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: child,
      );
    }
    return AdaptiveGlass(
      key: key,
      shape: LuGlassTokens.shape(radius),
      settings: LuGlassTokens.content(context),
      quality: GlassQuality.standard,
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      child: Padding(padding: padding, child: child),
    );
  }

  /// 分组列表：一张卡里若干行，行间一条发丝线。
  ///
  /// [LuGlassTokens.rowHeight] 是固定行高 —— 行高统一是"扫读快"的前提，
  /// 参差不齐的列表看起来永远像半成品。
  static Widget group({
    required BuildContext context,
    String? header,
    required List<Widget> children,
    double radius = LuGlassTokens.rCard,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.only(
              left: LuGlassTokens.s4,
              bottom: LuGlassTokens.s8,
            ),
            child: Text(
              header,
              style: TextStyle(
                fontSize: LuGlassTokens.fFoot,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.2,
                color: LuGlassTokens.ink3(context),
              ),
            ),
          ),
        card(
          context: context,
          padding: EdgeInsets.zero,
          radius: radius,
          clip: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 0.5,
                    thickness: 0.5,
                    indent: LuGlassTokens.s14,
                    endIndent: LuGlassTokens.s14,
                    color: LuGlassTokens.hair(context),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 列表行：图标 + 标题 + 右侧值 + 箭头。
  static Widget row({
    required BuildContext context,
    required String title,
    IconData? icon,
    Color? iconColor,
    String? subtitle,
    String? value,
    Widget? trailing,
    VoidCallback? onTap,
    bool showChevron = true,
    double height = LuGlassTokens.rowHeight,
  }) {
    final Color ink = LuGlassTokens.ink(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: LuGlassTokens.s14),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: 19, color: iconColor ?? LuGlassTokens.blue),
              const SizedBox(width: LuGlassTokens.s10),
            ],
            Expanded(
              child: subtitle == null
                  ? Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LuGlassTokens.fRow,
                        color: ink,
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: LuGlassTokens.fRow,
                            color: ink,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: LuGlassTokens.fCaption,
                            color: LuGlassTokens.ink3(context),
                          ),
                        ),
                      ],
                    ),
            ),
            if (value != null)
              Text(
                value,
                style: TextStyle(
                  fontSize: LuGlassTokens.fFoot,
                  color: LuGlassTokens.ink3(context),
                ),
              ),
            ?trailing,
            if (onTap != null && showChevron) ...[
              const SizedBox(width: LuGlassTokens.s6),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: LuGlassTokens.ink3(context),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── 按钮 ──────────────────────────────────────────────────────────────

  /// 主按钮（蓝色实心）/ 次按钮（玻璃）。
  ///
  /// [GlassButton.custom] 带的是 `LiquidStretch` 物理：按下时整块玻璃被
  /// 手指"吸"出一点形变，松开弹回。这就是 CapyPlayer 那套按压手感，
  /// 不要自己用 `AnimatedScale` 仿 —— 仿出来的只有缩放，没有形变。
  static Widget button({
    required BuildContext context,
    required String label,
    required VoidCallback? onTap,
    bool primary = false,
    IconData? icon,
    double height = LuGlassTokens.buttonHeight,
    bool busy = false,
  }) {
    final bool enabled = onTap != null && !busy;
    final Color fg = primary ? Colors.white : LuGlassTokens.ink(context);

    final Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy) ...[
          SizedBox(
            width: 15,
            height: 15,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(fg),
            ),
          ),
          const SizedBox(width: LuGlassTokens.s8),
        ] else if (icon != null) ...[
          Icon(icon, size: 17, color: fg),
          const SizedBox(width: LuGlassTokens.s6),
        ],
        Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: LuGlassTokens.fBody,
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      ],
    );

    if (!LuLiquidGlassCompat.enabled) {
      return Opacity(
        opacity: enabled ? 1 : 0.45,
        child: GestureDetector(
          onTap: enabled ? onTap : null,
          child: Container(
            height: height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: primary
                  ? LuGlassTokens.blue
                  : (LuGlassTokens.isDark(context)
                      ? const Color(0xFF2A2A31)
                      : const Color(0xFFEFEFF3)),
              borderRadius: BorderRadius.circular(LuGlassTokens.rButton),
            ),
            child: content,
          ),
        ),
      );
    }

    // GlassButton.custom 的 onTap 是非空的（包内部直接调用），
    // 禁用态用外层 IgnorePointer 拦掉点击，再压一档透明度。
    return IgnorePointer(
      ignoring: !enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: GlassButton.custom(
          width: double.infinity,
          height: height,
          shape: LuGlassTokens.shape(LuGlassTokens.rButton),
          settings: primary
              ? LuGlassTokens.overlay(context)
              : LuGlassTokens.content(context),
          color: primary ? LuGlassTokens.blue : null,
          tintColor: primary ? LuGlassTokens.blue : null,
          onTap: onTap ?? () {},
          interactionScale: 0.97,
          stretch: 0.32,
          child: Center(child: content),
        ),
      ),
    );
  }

  /// 圆形图标按钮（顶栏那种）。
  static Widget iconButton({
    required BuildContext context,
    required IconData icon,
    required VoidCallback? onTap,
    double size = LuGlassTokens.iconButton,
    double iconSize = 17,
    Color? iconColor,
    String? tooltip,
  }) {
    final Widget btn = GlassIconButton(
      icon: Icon(
        icon,
        size: iconSize,
        color: iconColor ?? LuGlassTokens.ink(context),
      ),
      onPressed: onTap,
      size: size,
      shape: GlassIconButtonShape.circle,
      settings: LuGlassTokens.chrome(context),
      style: GlassButtonStyle.filled,
      interactionScale: 0.92,
      anchorStretch: true,
    );
    if (tooltip == null) return btn;
    return Tooltip(message: tooltip, child: btn);
  }

  /// 分段控件（在看 / 想看 / 看过 那种）。
  static Widget segmented({
    required BuildContext context,
    required List<String> segments,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
  }) {
    return GlassSegmentedControl(
      segments: [for (final s in segments) GlassSegment(label: s)],
      selectedIndex: selectedIndex,
      onSegmentSelected: onSelected,
      settings: LuGlassTokens.content(context),
      quality: GlassQuality.standard,
    );
  }

  // ── 浮层 ──────────────────────────────────────────────────────────────

  /// 弹层外壳：顶部 26 圆角 + 抓手 + 标题 + 右上关闭。
  static Widget sheet({
    required BuildContext context,
    required Widget child,
    String? title,
    String? subtitle,
    VoidCallback? onClose,
    EdgeInsetsGeometry padding = const EdgeInsets.fromLTRB(
      LuGlassTokens.s16,
      0,
      LuGlassTokens.s16,
      LuGlassTokens.s20,
    ),
  }) {
    final bool dark = LuGlassTokens.isDark(context);
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(LuGlassTokens.rSheet),
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 32, sigmaY: 32),
        child: ColoredBox(
          color: dark
              ? const Color(0xFF17181D).withValues(alpha: 0.92)
              : Colors.white.withValues(alpha: 0.94),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 抓手
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 10),
                  child: Center(
                    child: Container(
                      width: 34,
                      height: 4.5,
                      decoration: BoxDecoration(
                        color: LuGlassTokens.ink3(context)
                            .withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      LuGlassTokens.s16,
                      0,
                      LuGlassTokens.s16,
                      LuGlassTokens.s14,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  fontSize: LuGlassTokens.fSubtitle,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                  color: LuGlassTokens.ink(context),
                                ),
                              ),
                              if (subtitle != null) ...[
                                const SizedBox(height: 3),
                                Text(
                                  subtitle,
                                  style: TextStyle(
                                    fontSize: LuGlassTokens.fFoot,
                                    height: 1.35,
                                    color: LuGlassTokens.ink3(context),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (onClose != null)
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: onClose,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: Icon(
                                Icons.close_rounded,
                                size: 20,
                                color: LuGlassTokens.ink3(context),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                Padding(padding: padding, child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── 内部 ──────────────────────────────────────────────────────────────

  static Widget _opaqueFallback({
    required BuildContext context,
    required double radius,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: LuGlassTokens.isDark(context)
            ? const Color(0xE61A1A20)
            : const Color(0xF2FFFFFF),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: LuGlassTokens.hair(context), width: 0.5),
      ),
      child: child,
    );
  }
}

/// 总开关。与旧的 `LuLiquidGlass.enabled` 保持同一个值，
/// 避免两处开关互相打架。
class LuLiquidGlassCompat {
  LuLiquidGlassCompat._();

  static bool enabled = true;
}
