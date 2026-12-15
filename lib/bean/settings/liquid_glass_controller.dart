import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import 'package:XL/bean/widget/lu_tokens.dart';
import 'package:XL/services/storage/storage.dart';

/// LU 的双材质状态：液态玻璃 / 优化实色·毛玻璃。
///
/// 总开关关闭时**不回退旧界面**：布局、间距、圆角、字号与玻璃模式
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
    // 包内 iOS 27 浅色预设是近白玻璃；LU 明确改成蓝灰玻璃，
    // 避免底栏/分段/弹层在浅色页面上重新合成白卡。
    glassColor: LuSurfacePalette.lightSunken.withValues(alpha: 0.34),
    whitenStrength: 0,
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

  static final ValueNotifier<LuGlassState> state = ValueNotifier<LuGlassState>(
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
    LiquidGlassWidgets.globalSettings = state.value.enabled ? settings : null;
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
/// 只是材质不同，不回旧开关）。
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
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: 51,
          height: 31,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value
                ? const Color(0xFF34C759)
                : (dark
                      ? Colors.white.withValues(alpha: 0.16)
                      : LuSurfacePalette.lightSunken),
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
                color: const Color(0xFFDCE7F3),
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
              inactiveColor: Theme.of(context).brightness == Brightness.dark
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
              thumbColor: const Color(0xFFDCE7F3),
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
    final int selected = labels.isEmpty
        ? 0
        : selectedIndex.clamp(0, labels.length - 1);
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
                        color: isDark
                            ? const Color(0xFF3A3D46)
                            : LuSurfacePalette.lightRaised,
                        borderRadius: BorderRadius.circular((height - 6) / 2),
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
                                      ? (isDark
                                            ? Colors.white
                                            : LuSurfacePalette.lightInk)
                                      : (isDark
                                            ? Colors.white
                                            : LuSurfacePalette.lightInk2),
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

/// 双材质主按钮：开 = GlassButton（锚点拉伸 + 高光辉光 + 按压形变），
/// 关 = 同尺寸优化实色（弹簧按压缩放）。番剧/一起看/设置/导入等
/// 全 app 主操作统一走它，不再用 Material FilledButton。
enum LuGlassButtonTone { primary, secondary, danger }

class LuGlassButton extends StatelessWidget {
  const LuGlassButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.enabled = true,
    this.busy = false,
    this.height = 50,
    this.tone = LuGlassButtonTone.primary,
    this.expand = true,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool enabled;
  final bool busy;
  final double height;
  final LuGlassButtonTone tone;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final tappable = enabled && !busy && onTap != null;
    final accent = switch (tone) {
      LuGlassButtonTone.primary => const Color(0xFF0A84FF),
      LuGlassButtonTone.danger => const Color(0xFFFF453A),
      LuGlassButtonTone.secondary => LuSurfacePalette.lightRaised,
    };
    final fg = tone == LuGlassButtonTone.secondary
        ? (Theme.of(context).brightness == Brightness.dark
              ? Colors.white
              : LuSurfacePalette.lightInk)
        : Colors.white;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy) ...[
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(fg),
            ),
          ),
          const SizedBox(width: 8),
        ] else if (icon != null) ...[
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 7),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ],
    );
    void handleTap() {
      HapticFeedback.selectionClick();
      onTap?.call();
    }

    return LuGlassBuilder(
      builder: (context, state) {
        if (state.enabled) {
          return LayoutBuilder(
            builder: (context, constraints) {
              final width = expand && constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : null;
              return Opacity(
                opacity: tappable ? 1 : 0.45,
                child: GlassButton.custom(
                  onTap: tappable ? handleTap : () {},
                  width: width,
                  height: height,
                  // 默认 LiquidOval 会把宽按钮拉成椭圆；用胶囊超椭圆。
                  shape: LiquidRoundedSuperellipse(borderRadius: height / 2),
                  enabled: tappable,
                  tintColor: accent,
                  color: accent.withValues(
                    alpha: tone == LuGlassButtonTone.secondary ? 0.45 : 0.42,
                  ),
                  settings: luBuildSettings(frostEnabled: state.frostEnabled),
                  useOwnLayer: true,
                  stretch: 0.45,
                  glowColor: accent,
                  glowOpacity: 0.35,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    child: content,
                  ),
                ),
              );
            },
          );
        }
        return _LuPressScale(
          onTap: tappable ? handleTap : null,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: tappable ? 1 : 0.45,
            child: Container(
              height: height,
              width: expand ? double.infinity : null,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone == LuGlassButtonTone.secondary
                    ? (Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF2C2C30)
                          : LuSurfacePalette.lightCard)
                    : accent,
                borderRadius: BorderRadius.circular(height / 2),
                border: Border.all(
                  color: Colors.black.withValues(alpha: 0.05),
                  width: 0.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.28),
                    blurRadius: 14,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: content,
            ),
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
                  : (isDark
                        ? const Color(0xFF2C2C30)
                        : LuSurfacePalette.lightCard),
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
                color:
                    (dark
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

/// 双材质表面：弹层 / 菜单 / 长按面板共用的一块底板。
///
/// 玻璃开 = BackdropFilter 真模糊 + 半透明渐变 + 高光描边（透镜感）；
/// 玻璃关 = 同圆角、同内边距的优化实色（不透明、发丝描边、柔和投影）。
/// 切换总开关时已打开的弹层也会跟着换材质（经 [LuGlassBuilder] 重建），
/// 版式一动不动，只换材质——这是双材质系统的核心约定。
class LuAdaptiveSurface extends StatelessWidget {
  const LuAdaptiveSurface({
    super.key,
    required this.child,
    this.radius = 22,
    this.padding,
    this.dark = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  /// 深色环境（视频上 / 扫码页）强制高对比，不跟主题走。
  final bool dark;

  @override
  Widget build(BuildContext context) {
    return LuGlassBuilder(
      builder: (context, state) {
        final bool isDark =
            dark || Theme.of(context).brightness == Brightness.dark;
        final borderRadius = BorderRadius.circular(radius);
        final Widget content = padding == null
            ? child
            : Padding(padding: padding!, child: child);
        if (state.enabled) {
          return ClipRRect(
            borderRadius: borderRadius,
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: state.frostEnabled ? 28 : 20,
                sigmaY: state.frostEnabled ? 28 : 20,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.16),
                            Colors.white.withValues(alpha: 0.07),
                          ]
                        : [
                            LuSurfacePalette.lightGlassTop.withValues(
                              alpha: 0.84,
                            ),
                            LuSurfacePalette.lightGlassBottom.withValues(
                              alpha: 0.68,
                            ),
                          ],
                  ),
                  borderRadius: borderRadius,
                  border: Border.all(
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.22)
                        : Colors.white.withValues(alpha: 0.38),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.45 : 0.18,
                      ),
                      blurRadius: 32,
                      offset: const Offset(0, 12),
                    ),
                  ],
                ),
                child: content,
              ),
            ),
          );
        }
        return DecoratedBox(
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF26262C)
                : LuSurfacePalette.lightCard,
            borderRadius: borderRadius,
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.06),
              width: 0.5,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.16),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(borderRadius: borderRadius, child: content),
        );
      },
    );
  }
}

/// 按压形变（公开版）：卡片 / 按钮按下缩放下沉，松开弹簧回弹。
/// 带语义按钮标注，裸 GestureDetector 不再是无障碍黑洞。
class LuPressScale extends StatefulWidget {
  const LuPressScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.96,
    this.semanticLabel,
    this.semanticHint,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;
  final String? semanticLabel;
  final String? semanticHint;

  @override
  State<LuPressScale> createState() => _LuPressScalePublicState();
}

class _LuPressScalePublicState extends State<LuPressScale> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final bool reduce = MediaQuery.disableAnimationsOf(context);
    final Widget body = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null
          ? null
          : (_) => setState(() => _down = true),
      onTapCancel: widget.onTap == null
          ? null
          : () => setState(() => _down = false),
      onTapUp: widget.onTap == null
          ? null
          : (_) => setState(() => _down = false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: AnimatedScale(
        scale: _down && !reduce ? widget.scale : 1,
        duration: Duration(milliseconds: reduce ? 0 : 180),
        curve: const Cubic(0.34, 1.42, 0.44, 1.0),
        child: widget.child,
      ),
    );
    if (widget.semanticLabel == null) return body;
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      hint: widget.semanticHint,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: ExcludeSemantics(child: body),
    );
  }
}

/// 底部弹层统一进出动画：弹簧感曲线，减弱动态效果时无动画。
AnimationStyle luSheetAnimationStyle(BuildContext context) {
  if (MediaQuery.disableAnimationsOf(context)) {
    return AnimationStyle.noAnimation;
  }
  return const AnimationStyle(
    duration: Duration(milliseconds: 380),
    reverseDuration: Duration(milliseconds: 260),
    curve: Cubic(0.34, 1.20, 0.44, 1.0),
    reverseCurve: Curves.easeInCubic,
  );
}

/// 底部弹层双材质外壳：玻璃开 = 模糊透底，关 = 优化实色，
/// 圆角/布局一致，开着弹层拨总开关也即时换材质。
class LuSheetSurface extends StatelessWidget {
  const LuSheetSurface({
    super.key,
    required this.child,
    required this.solidColor,
  });

  final Widget child;

  /// 实色模式底色（通常是页面底色）；玻璃模式取它带透明度。
  final Color solidColor;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return LuGlassBuilder(
      builder: (context, glass) => Material(
        color: glass.enabled
            ? solidColor.withValues(alpha: dark ? 0.55 : 0.62)
            : solidColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        clipBehavior: Clip.antiAlias,
        child: BackdropFilter(
          filter: glass.enabled
              ? ImageFilter.blur(sigmaX: 24, sigmaY: 24)
              : ImageFilter.blur(sigmaX: 0, sigmaY: 0),
          child: child,
        ),
      ),
    );
  }
}
