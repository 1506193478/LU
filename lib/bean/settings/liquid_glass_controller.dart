import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:XL/services/storage/storage.dart';

/// LU 的双材质状态：液态玻璃 / 优化实色·毛玻璃。
///
/// 总开关关闭时**不回退旧 Pv 界面**：布局、间距、圆角、字号与玻璃模式
/// 完全一致，只把材质换成优化过的实色/毛玻璃表面（更高对比、发丝描边、
/// 柔和投影、统一按压反馈）。切换的是材质，不是版式。
@immutable
class LuGlassState {
  const LuGlassState({
    required this.enabled,
    required this.frostEnabled,
    required this.frostedCarousel,
  });

  /// `liquid_glass_enabled` 总开关。
  final bool enabled;

  /// `frostEnabled` 毛玻璃强度开关。
  final bool frostEnabled;

  /// `frostedCarousel` 轮播图作毛玻璃背景。
  final bool frostedCarousel;

  LuGlassState copyWith({
    bool? enabled,
    bool? frostEnabled,
    bool? frostedCarousel,
  }) {
    return LuGlassState(
      enabled: enabled ?? this.enabled,
      frostEnabled: frostEnabled ?? this.frostEnabled,
      frostedCarousel: frostedCarousel ?? this.frostedCarousel,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LuGlassState &&
      other.enabled == enabled &&
      other.frostEnabled == frostEnabled &&
      other.frostedCarousel == frostedCarousel;

  @override
  int get hashCode => Object.hash(enabled, frostEnabled, frostedCarousel);
}

/// 按提取指南复刻的毛玻璃参数映射。
LiquidGlassSettings luBuildSettings({required bool frostEnabled}) {
  return LiquidGlassSettings(
    thickness: 24,
    blur: frostEnabled ? 10 : 5,
    frost: frostEnabled ? 14 : 0,
    frostOpacity: 0.82,
    frostClamp: 0.44,
    frostWeight: 2.0,
    lensModel: GlassLensModel.paraxial,
  );
}

class LuLiquidGlass {
  LuLiquidGlass._();

  static final ValueNotifier<LuGlassState> state =
      ValueNotifier<LuGlassState>(
    const LuGlassState(
      enabled: true,
      frostEnabled: false,
      frostedCarousel: false,
    ),
  );

  static bool get enabled => state.value.enabled;

  static LiquidGlassSettings get settings =>
      luBuildSettings(frostEnabled: state.value.frostEnabled);

  /// GStorage 初始化后调用一次，把持久化值读进内存并同步全局玻璃参数。
  static void loadFromStorage() {
    state.value = LuGlassState(
      enabled: GStorage.getSetting(SettingsKeys.liquidGlassEnabled),
      frostEnabled: GStorage.getSetting(SettingsKeys.frostEnabled),
      frostedCarousel: GStorage.getSetting(SettingsKeys.frostedCarousel),
    );
    _syncGlobalSettings();
  }

  static void _syncGlobalSettings() {
    LiquidGlassWidgets.globalSettings =
        state.value.enabled ? settings : null;
  }

  static Future<void> setEnabled(bool value) async {
    state.value = state.value.copyWith(enabled: value);
    _syncGlobalSettings();
    try {
      await GStorage.putSetting(SettingsKeys.liquidGlassEnabled, value);
    } catch (e) {
      debugPrint('Error saving liquid glass setting: $e');
    }
  }

  static Future<void> setFrostEnabled(bool value) async {
    state.value = state.value.copyWith(frostEnabled: value);
    _syncGlobalSettings();
    try {
      await GStorage.putSetting(SettingsKeys.frostEnabled, value);
    } catch (e) {
      debugPrint('Error saving liquid glass setting: $e');
    }
  }

  static Future<void> setFrostedCarousel(bool value) async {
    state.value = state.value.copyWith(frostedCarousel: value);
    try {
      await GStorage.putSetting(SettingsKeys.frostedCarousel, value);
    } catch (e) {
      debugPrint('Error saving liquid glass setting: $e');
    }
  }
}

/// 随双材质状态重建的子树。底栏、开关、分组卡、弹层都经它切换材质，
/// 保证总开关一拨，整页立即换材质而不是等重启。
class LuGlassBuilder extends StatelessWidget {
  const LuGlassBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, LuGlassState state) builder;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<LuGlassState>(
      valueListenable: LuLiquidGlass.state,
      builder: (context, state, _) => builder(context, state),
    );
  }
}

/// 双材质开关：开 = [GlassSwitch]，关 = 优化实色开关（同尺寸、同位置，
/// 只是材质不同，不回旧 Pv 开关）。
class LuAdaptiveSwitch extends StatelessWidget {
  const LuAdaptiveSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) {
        if (state.enabled) {
          return GlassSwitch(
            value: value,
            onChanged: onChanged,
            width: 51,
            height: 31,
            settings: luBuildSettings(frostEnabled: state.frostEnabled),
          );
        }
        return _SolidSwitch(value: value, onChanged: onChanged);
      },
    );
  }
}

class _SolidSwitch extends StatelessWidget {
  const _SolidSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      toggled: value,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(!value),
        child: AnimatedContainer(
          duration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: 51,
          height: 31,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value
                ? const Color(0xFF34C759)
                : (dark
                    ? Colors.white.withValues(alpha: 0.16)
                    : const Color(0xFFE3E3E8)),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: dark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.05),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.28 : 0.08),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: AnimatedAlign(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 240),
            curve: Curves.easeOutBack,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 27,
              height: 27,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 轮播毛玻璃覆层：取当前页图片作背景时叠在图片底部。
///
/// 玻璃模式用包内的 [ProgressiveBlur]（指南的 `maxSigma: 18`）；
/// 实色模式用同位置、同高度的 BackdropFilter 毛玻璃 + 渐变，
/// 版式不变，只换材质。开关未开时不渲染。
class FrostedCarouselOverlay extends StatelessWidget {
  const FrostedCarouselOverlay({super.key, this.height = 180});

  final double height;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) {
        if (!state.frostedCarousel) return const SizedBox.shrink();
        return IgnorePointer(
          child: SizedBox(
            height: height,
            child: state.enabled
                ? const ProgressiveBlur(maxSigma: 18)
                : ClipRect(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.white.withValues(alpha: 0.02),
                              Colors.white.withValues(alpha: 0.14),
                            ],
                          ),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// 双材质滑杆：开 = GlassSlider（按压透镜隆起、拖动高光跟随），
/// 关 = 优化实色滑杆（大拇指、柔和投影、按压光晕）。同高度同位置。
class LuAdaptiveSlider extends StatelessWidget {
  const LuAdaptiveSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.activeColor,
    this.onChangeStart,
    this.onChangeEnd,
  });

  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final int? divisions;
  final Color? activeColor;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;

  @override
  Widget build(BuildContext context) {
    final Color active = activeColor ?? const Color(0xFF0A84FF);
    return LuGlassBuilder(
      builder: (context, state) {
        if (state.enabled) {
          return SizedBox(
            height: 44,
            child: GlassSlider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
              onChangeStart: onChangeStart,
              onChangeEnd: onChangeEnd,
              activeColor: active,
              inactiveColor:
                  Theme.of(context).brightness == Brightness.dark
                      ? Colors.white.withValues(alpha: 0.22)
                      : Colors.black.withValues(alpha: 0.12),
              trackHeight: 6,
              thumbRadius: 14,
              settings: luBuildSettings(frostEnabled: state.frostEnabled),
              useOwnLayer: true,
            ),
          );
        }
        final bool dark = Theme.of(context).brightness == Brightness.dark;
        return SizedBox(
          height: 44,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 6,
              activeTrackColor: active,
              inactiveTrackColor: dark
                  ? Colors.white.withValues(alpha: 0.22)
                  : Colors.black.withValues(alpha: 0.12),
              thumbColor: Colors.white,
              overlayColor: active.withValues(alpha: 0.14),
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 14,
                elevation: 3,
                pressedElevation: 6,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 22),
              showValueIndicator: ShowValueIndicator.never,
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
              onChangeStart: onChangeStart,
              onChangeEnd: onChangeEnd,
            ),
          ),
        );
      },
    );
  }
}

/// 双材质分段控件：开 = GlassSegmentedControl（果冻指示器、可拖动选择、
/// 挤压形变），关 = 实色轨道 + 弹簧滑动指示器。同高度同圆角。
/// [dark] 用于播放器等深色环境（高对比白字）。
class LuAdaptiveSegmented extends StatelessWidget {
  const LuAdaptiveSegmented({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelect,
    this.height = 38,
    this.dark = false,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final double height;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final int selected =
        labels.isEmpty ? 0 : selectedIndex.clamp(0, labels.length - 1);
    return LuGlassBuilder(
      builder: (context, state) {
        if (state.enabled && labels.length >= 2 && labels.length <= 6) {
          return GlassSegmentedControl(
            segments: [for (final l in labels) GlassSegment(label: l)],
            selectedIndex: selected,
            onSegmentSelected: onSelect,
            height: height,
            settings: luBuildSettings(frostEnabled: state.frostEnabled),
            useOwnLayer: true,
            selectedTextStyle: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: dark ? Colors.black : null,
            ),
            unselectedTextStyle: TextStyle(
              fontSize: 13,
              color: dark ? Colors.white : null,
            ),
          );
        }
        final bool isDark =
            dark || Theme.of(context).brightness == Brightness.dark;
        return Container(
          height: height,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.14)
                : Colors.black.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(height / 2),
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.05),
              width: 0.5,
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final double itemWidth = labels.isEmpty
                  ? constraints.maxWidth
                  : constraints.maxWidth / labels.length;
              final bool reduce = MediaQuery.disableAnimationsOf(context);
              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: reduce
                        ? Duration.zero
                        : const Duration(milliseconds: 320),
                    curve: const Cubic(0.34, 1.42, 0.44, 1.0),
                    left: itemWidth * selected,
                    top: 0,
                    bottom: 0,
                    width: itemWidth,
                    child: Container(
                      decoration: BoxDecoration(
                        color: isDark ? Colors.white : Colors.white,
                        borderRadius:
                            BorderRadius.circular((height - 6) / 2),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.14),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (int i = 0; i < labels.length; i++)
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onSelect(i),
                            child: Center(
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 200),
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: i == selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: i == selected
                                      ? Colors.black
                                      : (isDark
                                          ? Colors.white
                                          : const Color(0xFF3A3A3C)),
                                ),
                                child: Text(
                                  labels[i],
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// 双材质胶囊 chip（筛选、播放器工具行）：开 = GlassChip（拉伸+高光），
/// 关 = 优化实色胶囊（描边、投影、按压缩放）。[dark] 为深色环境高对比版。
class LuAdaptiveChip extends StatelessWidget {
  const LuAdaptiveChip({
    super.key,
    required this.label,
    this.icon,
    this.selected = false,
    this.onTap,
    this.dark = false,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback? onTap;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) {
        if (state.enabled) {
          return GlassChip(
            label: label,
            icon: icon == null
                ? null
                : Icon(icon, size: 15, color: dark ? Colors.white : null),
            selected: selected,
            onTap: onTap,
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: dark ? Colors.white : null,
            ),
            settings: luBuildSettings(frostEnabled: state.frostEnabled),
            useOwnLayer: true,
            platformViewBackdrop: dark,
          );
        }
        return _LuPressScale(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: dark
                  ? Colors.white.withValues(alpha: selected ? 0.26 : 0.14)
                  : (selected
                      ? const Color(0xFF0A84FF)
                      : Colors.black.withValues(alpha: 0.06)),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: dark
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.black.withValues(alpha: 0.05),
                width: 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.25 : 0.08),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(
                    icon,
                    size: 15,
                    color: dark || selected
                        ? Colors.white
                        : const Color(0xFF3A3A3C),
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: dark || selected
                        ? Colors.white
                        : const Color(0xFF3A3A3C),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 双材质圆形图标按钮：开 = GlassIconButton（锚点拉伸+辉光），
/// 关 = 实色圆（描边、投影、按压缩放）。[dark] 用于视频上高对比。
class LuAdaptiveIconButton extends StatelessWidget {
  const LuAdaptiveIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 38,
    this.iconSize = 18,
    this.dark = false,
    this.enabled = true,
    this.semanticLabel,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final bool dark;
  final bool enabled;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) {
        if (state.enabled) {
          return GlassIconButton(
            icon: Icon(icon, size: iconSize),
            onPressed: enabled ? onTap : null,
            size: size,
            iconSize: iconSize,
            iconColor: dark
                ? Colors.white.withValues(alpha: enabled ? 1 : 0.35)
                : null,
            color: dark ? Colors.white.withValues(alpha: 0.14) : null,
            settings: luBuildSettings(frostEnabled: state.frostEnabled),
            useOwnLayer: true,
            platformViewBackdrop: dark,
            semanticLabel: semanticLabel,
          );
        }
        final bool isDark =
            dark || Theme.of(context).brightness == Brightness.dark;
        return _LuPressScale(
          onTap: enabled ? onTap : null,
          scale: 0.9,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: dark
                  ? Colors.white.withValues(alpha: 0.16)
                  : (isDark ? const Color(0xFF2C2C30) : Colors.white),
              shape: BoxShape.circle,
              border: Border.all(
                color: dark
                    ? Colors.white.withValues(alpha: 0.18)
                    : Colors.black.withValues(alpha: isDark ? 0.3 : 0.06),
                width: 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.3 : 0.10),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Center(
              child: Icon(
                icon,
                size: iconSize,
                color: (dark
                        ? Colors.white
                        : (isDark ? Colors.white : const Color(0xFF1C1C1E)))
                    .withValues(alpha: enabled ? 1 : 0.35),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 实色模式的按压形变：缩放 + 轻微下沉，弹簧曲线回弹。
class _LuPressScale extends StatefulWidget {
  const _LuPressScale({required this.child, this.onTap, this.scale = 0.95});

  final Widget child;
  final VoidCallback? onTap;
  final double scale;

  @override
  State<_LuPressScale> createState() => _LuPressScaleState();
}

class _LuPressScaleState extends State<_LuPressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onTap != null;
    final bool reduce = MediaQuery.disableAnimationsOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapCancel: enabled ? () => setState(() => _down = false) : null,
      onTapUp: enabled ? (_) => setState(() => _down = false) : null,
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down && !reduce ? widget.scale : 1,
        duration: Duration(milliseconds: reduce ? 0 : 160),
        curve: const Cubic(0.34, 1.42, 0.44, 1.0),
        child: widget.child,
      ),
    );
  }
}
