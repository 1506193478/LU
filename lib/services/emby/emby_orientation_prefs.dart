import 'package:flutter/services.dart';

import 'package:XL/services/storage/storage.dart';

/// 进入播放器 / 切换视频后，屏幕方向怎么处理。
///
/// 规格照 Clara 给的截图（「界面偏好 → 屏幕方向」三项）：
/// 进入播放器默认强制横屏，切换视频默认无变化。
enum EmbyOrientationMode {
  /// 按视频宽高：宽>高横屏，高>宽竖屏。尺寸还没拿到时先不动，
  /// 等首帧尺寸出来再转（见播放器页的 pending 逻辑）。
  fitAspect('fit', '适应宽高'),

  /// 不改当前方向（也不锁定，用户自己转）。
  unchanged('unchanged', '无变化'),

  /// 强制横屏，具体朝哪边由 [EmbyLandscapeSide] 决定。
  forceLandscape('landscape', '强制横屏'),

  /// 强制竖屏。
  forcePortrait('portrait', '强制竖屏');

  const EmbyOrientationMode(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static EmbyOrientationMode parse(
    String? raw, {
    required EmbyOrientationMode fallback,
  }) {
    for (final mode in values) {
      if (mode.storageValue == raw) return mode;
    }
    return fallback;
  }
}

/// 设备横屏时朝哪边（摄像头在左还是右）。
enum EmbyLandscapeSide {
  /// 双向都允许，跟随设备怎么转。
  auto('auto', '自动'),

  /// 固定摄像头在左边（DeviceOrientation.landscapeLeft：
  /// 设备顶部——摄像头那一侧——指向左边）。
  cameraLeft('cameraLeft', '摄像头在左边'),

  /// 固定摄像头在右边。
  cameraRight('cameraRight', '摄像头在右边');

  const EmbyLandscapeSide(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static EmbyLandscapeSide parse(String? raw) {
    for (final side in values) {
      if (side.storageValue == raw) return side;
    }
    return EmbyLandscapeSide.auto;
  }
}

/// 把一组方向设置解析成要下发给系统的方向列表。
///
/// 返回 null 表示「这次不要动方向」：无变化模式，或者适应宽高但
/// 视频尺寸还不知道/宽高相等。调用方拿到 null 就什么都不做，
/// 尺寸出来后再重新解析。
List<DeviceOrientation>? resolveEmbyOrientations({
  required EmbyOrientationMode mode,
  required EmbyLandscapeSide side,
  int? videoWidth,
  int? videoHeight,
}) {
  List<DeviceOrientation> landscape() => switch (side) {
    EmbyLandscapeSide.auto => const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ],
    EmbyLandscapeSide.cameraLeft => const [DeviceOrientation.landscapeLeft],
    EmbyLandscapeSide.cameraRight => const [DeviceOrientation.landscapeRight],
  };

  return switch (mode) {
    EmbyOrientationMode.unchanged => null,
    EmbyOrientationMode.forceLandscape => landscape(),
    EmbyOrientationMode.forcePortrait => const [DeviceOrientation.portraitUp],
    EmbyOrientationMode.fitAspect => _fitAspect(
      landscape,
      videoWidth,
      videoHeight,
    ),
  };
}

List<DeviceOrientation>? _fitAspect(
  List<DeviceOrientation> Function() landscape,
  int? videoWidth,
  int? videoHeight,
) {
  final w = videoWidth ?? 0;
  final h = videoHeight ?? 0;
  if (w <= 0 || h <= 0 || w == h) return null;
  return w > h ? landscape() : const [DeviceOrientation.portraitUp];
}

/// 屏幕方向三设置项的读写。值落在设置盒，键见 [SettingsKeys]。
class EmbyOrientationPrefs {
  EmbyOrientationPrefs._();

  /// 进入播放器屏幕方向，默认强制横屏。
  static EmbyOrientationMode get enterMode => EmbyOrientationMode.parse(
    GStorage.getSetting(SettingsKeys.embyEnterOrientation),
    fallback: EmbyOrientationMode.forceLandscape,
  );

  static Future<void> setEnterMode(EmbyOrientationMode value) =>
      GStorage.putSetting(
        SettingsKeys.embyEnterOrientation,
        value.storageValue,
      );

  /// 切换视频后屏幕方向，默认无变化。
  static EmbyOrientationMode get switchMode => EmbyOrientationMode.parse(
    GStorage.getSetting(SettingsKeys.embySwitchOrientation),
    fallback: EmbyOrientationMode.unchanged,
  );

  static Future<void> setSwitchMode(EmbyOrientationMode value) =>
      GStorage.putSetting(
        SettingsKeys.embySwitchOrientation,
        value.storageValue,
      );

  /// 设备横屏方向，默认自动。
  static EmbyLandscapeSide get landscapeSide => EmbyLandscapeSide.parse(
    GStorage.getSetting(SettingsKeys.embyLandscapeSide),
  );

  static Future<void> setLandscapeSide(EmbyLandscapeSide value) =>
      GStorage.putSetting(SettingsKeys.embyLandscapeSide, value.storageValue);
}
