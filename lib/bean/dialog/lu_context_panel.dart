import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:XL/bean/settings/liquid_glass_controller.dart';

/// 长按上下文面板的一个动作。动作只能来自已有功能，不在这里发明入口。
class LuContextAction {
  const LuContextAction({
    required this.label,
    required this.icon,
    this.subtitle,
    this.destructive = false,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final String? subtitle;

  /// 破坏性动作（删除等）：红色、与普通动作之间有分隔，排在最后。
  final bool destructive;
  final bool enabled;
}

/// 长按卡片弹出的上下文面板：背景变暗 + 模糊，面板锚定在卡片附近
/// （下方放得下就贴下方，否则翻到上方），条目错峰滑入，关闭时反向
/// 收缩回锚点。材质跟随液态玻璃总开关（开=玻璃，关=优化实色）。
///
/// 返回被点动作的下标，点背景 / 返回键关闭返回 null。
Future<int?> showLuContextPanel({
  required BuildContext context,
  required Rect anchor,
  String? title,
  String? subtitle,
  Widget? header,
  required List<LuContextAction> actions,
}) {
  HapticFeedback.mediumImpact();
  return Navigator.of(context).push<int>(
    _LuContextPanelRoute(
      anchor: anchor,
      title: title,
      subtitle: subtitle,
      header: header,
      actions: actions,
    ),
  );
}

class _LuContextPanelRoute extends PopupRoute<int> {
  _LuContextPanelRoute({
    required this.anchor,
    required this.title,
    required this.subtitle,
    required this.header,
    required this.actions,
  });

  final Rect anchor;
  final String? title;
  final String? subtitle;
  final Widget? header;
  final List<LuContextAction> actions;

  @override
  Color? get barrierColor => Colors.transparent; // 背景由页面自己画（模糊 + 变暗动画）

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => '关闭菜单';

  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);

  @override
  Duration get reverseTransitionDuration =>
      const Duration(milliseconds: 240);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _LuContextPanelPage(
      anchor: anchor,
      title: title,
      subtitle: subtitle,
      header: header,
      actions: actions,
      animation: animation,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      child; // 进出动画在页面内部按锚点做形变
}

class _LuContextPanelPage extends StatelessWidget {
  const _LuContextPanelPage({
    required this.anchor,
    required this.title,
    required this.subtitle,
    required this.header,
    required this.actions,
    required this.animation,
  });

  final Rect anchor;
  final String? title;
  final String? subtitle;

  /// 标题下方插槽（如透明媒体徽章行）；面板材质不变，内容自带样式。
  final Widget? header;
  final List<LuContextAction> actions;
  final Animation<double> animation;

  static const double _panelWidth = 272;
  static const double _rowHeight = 52;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    final double panelHeight =
        (title == null ? 10 : 64) + (header == null ? 0 : 30) + actions.length * _rowHeight + (actions.any((a) => a.destructive) ? 9 : 0) + 10;
    // 锚定：优先贴卡片下方，空间不够翻到上方；水平方向夹在屏幕内。
    final bool below =
        anchor.bottom + 10 + panelHeight <= size.height - padding.bottom - 12;
    final double top = below
        ? anchor.bottom + 10
        : (anchor.top - 10 - panelHeight)
            .clamp(padding.top + 12, size.height - panelHeight - 12);
    final double maxLeft =
        size.width - _panelWidth - 14 < 14 ? 14 : size.width - _panelWidth - 14;
    final double left =
        (anchor.center.dx - _panelWidth / 2).clamp(14.0, maxLeft);
    // 形变原点对准卡片中心，面板像从卡片里「长」出来，关闭时缩回去。
    final Alignment origin = Alignment(
      ((anchor.center.dx - left) / _panelWidth) * 2 - 1,
      below ? -1 : 1,
    );

    final curved = CurvedAnimation(
      parent: animation,
      curve: const Cubic(0.34, 1.30, 0.44, 1.0),
      reverseCurve: Curves.easeInCubic,
    );

    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final double t = reduce ? 1 : animation.value.clamp(0.0, 1.0);
        return Stack(
          children: [
            // 背景：变暗 + 模糊随动画加深，点任意处关闭。
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: 10 * t,
                    sigmaY: 10 * t,
                  ),
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: 0.34 * t),
                  ),
                ),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: _panelWidth,
              child: Opacity(
                opacity: t,
                child: Transform.scale(
                  scale: reduce ? 1 : 0.82 + 0.18 * curved.value,
                  alignment: origin,
                  child: LuAdaptiveSurface(
                    radius: 24,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (title != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.3,
                                  color: dark
                                      ? Colors.white
                                      : const Color(0xFF17171B),
                                ),
                              ),
                              if (subtitle != null && subtitle!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    subtitle!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: dark
                                          ? Colors.white.withValues(alpha: 0.55)
                                          : const Color(0xFF8A8A8E),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (header != null)
                          Padding(
                            padding:
                                const EdgeInsets.fromLTRB(16, 0, 16, 8),
                            child: header!,
                          ),
                        for (var i = 0; i < actions.length; i++) ...[
                          if (actions[i].destructive &&
                              (i == 0 || !actions[i - 1].destructive))
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 4, 16, 4),
                              child: Container(
                                height: 0.8,
                                color: dark
                                    ? Colors.white.withValues(alpha: 0.12)
                                    : Colors.black.withValues(alpha: 0.08),
                              ),
                            ),
                          _staggered(
                            context,
                            index: i,
                            reduce: reduce,
                            child: _ActionRow(
                              action: actions[i],
                              dark: dark,
                              onTap: actions[i].enabled
                                  ? () => Navigator.of(context).pop(i)
                                  : null,
                            ),
                          ),
                        ],
                        const SizedBox(height: 8),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 条目错峰：每个动作晚 35ms 淡入上滑。
  Widget _staggered(
    BuildContext context, {
    required int index,
    required bool reduce,
    required Widget child,
  }) {
    if (reduce) return child;
    final start = (0.25 + index * 0.09).clamp(0.0, 0.85);
    final item = CurvedAnimation(
      parent: animation,
      curve: Interval(start, 1, curve: Curves.easeOutCubic),
    );
    return AnimatedBuilder(
      animation: item,
      builder: (context, child) => Opacity(
        opacity: item.value,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - item.value)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.action,
    required this.dark,
    required this.onTap,
  });

  final LuContextAction action;
  final bool dark;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final Color ink = action.destructive
        ? const Color(0xFFFF3B30)
        : (dark ? Colors.white : const Color(0xFF17171B));
    final double opacity = action.enabled ? 1 : 0.38;
    return Semantics(
      button: true,
      enabled: action.enabled,
      label: action.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Opacity(
            opacity: opacity,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Row(
                  children: [
                    Icon(action.icon, size: 20, color: ink),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            action.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w500,
                              color: ink,
                            ),
                          ),
                          if (action.subtitle != null &&
                              action.subtitle!.isNotEmpty)
                            Text(
                              action.subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: dark
                                    ? Colors.white.withValues(alpha: 0.5)
                                    : const Color(0xFF8A8A8E),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 双材质对话框：玻璃开是玻璃底板，关是优化实色；进场弹簧缩放 + 淡入，
/// 退场反向收缩，不再是瞬间蹦出来。
Future<T?> showLuGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.34),
    transitionDuration: const Duration(milliseconds: 320),
    pageBuilder: (context, animation, secondaryAnimation) {
      final reduce = MediaQuery.disableAnimationsOf(context);
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final t = reduce ? 1.0 : animation.value.clamp(0.0, 1.0);
              final spring = const Cubic(0.34, 1.30, 0.44, 1.0)
                  .transform(t);
              return Opacity(
                opacity: t,
                child: Transform.scale(
                  scale: reduce ? 1 : 0.88 + 0.12 * spring,
                  child: Transform.translate(
                    offset: Offset(0, reduce ? 0 : 14 * (1 - t)),
                    child: child,
                  ),
                ),
              );
            },
            child: Material(
              type: MaterialType.transparency,
              child: LuAdaptiveSurface(
                radius: 26,
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) =>
        child,
  );
}

/// 确认对话框（删除等）：破坏性按钮红色、与取消分隔。
Future<bool> showLuConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  String confirmLabel = '删除',
  bool destructive = true,
}) async {
  final result = await showLuGlassDialog<bool>(
    context: context,
    builder: (context) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      final ink = dark ? Colors.white : const Color(0xFF17171B);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: dark
                  ? Colors.white.withValues(alpha: 0.65)
                  : const Color(0xFF6B6B70),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: _DialogButton(
                  label: '取消',
                  dark: dark,
                  onTap: () => Navigator.of(context).pop(false),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _DialogButton(
                  label: confirmLabel,
                  dark: dark,
                  destructive: destructive,
                  primary: !destructive,
                  onTap: () => Navigator.of(context).pop(true),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
  return result ?? false;
}

class _DialogButton extends StatelessWidget {
  const _DialogButton({
    required this.label,
    required this.dark,
    required this.onTap,
    this.destructive = false,
    this.primary = false,
  });

  final String label;
  final bool dark;
  final VoidCallback onTap;
  final bool destructive;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final Color bg = destructive
        ? const Color(0xFFFF3B30)
        : primary
            ? const Color(0xFF0A84FF)
            : (dark
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.06));
    final Color fg = (destructive || primary)
        ? Colors.white
        : (dark ? Colors.white : const Color(0xFF17171B));
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            height: 46,
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
