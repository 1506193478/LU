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
