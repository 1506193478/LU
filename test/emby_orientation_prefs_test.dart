import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:XL/services/emby/emby_orientation_prefs.dart';
import 'package:XL/services/storage/settings_keys.dart';

void main() {
  group('resolveEmbyOrientations', () {
    test('强制横屏 + 自动 = 双向横屏', () {
      expect(
        resolveEmbyOrientations(
          mode: EmbyOrientationMode.forceLandscape,
          side: EmbyLandscapeSide.auto,
        ),
        [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
      );
    });

    test('强制横屏 + 摄像头在左边/右边 = 固定单向', () {
      expect(
        resolveEmbyOrientations(
          mode: EmbyOrientationMode.forceLandscape,
          side: EmbyLandscapeSide.cameraLeft,
        ),
        [DeviceOrientation.landscapeLeft],
      );
      expect(
        resolveEmbyOrientations(
          mode: EmbyOrientationMode.forceLandscape,
          side: EmbyLandscapeSide.cameraRight,
        ),
        [DeviceOrientation.landscapeRight],
      );
    });

    test('强制竖屏不受横屏朝向影响', () {
      for (final side in EmbyLandscapeSide.values) {
        expect(
          resolveEmbyOrientations(
            mode: EmbyOrientationMode.forcePortrait,
            side: side,
          ),
          [DeviceOrientation.portraitUp],
        );
      }
    });

    test('无变化 = 不动方向', () {
      expect(
        resolveEmbyOrientations(
          mode: EmbyOrientationMode.unchanged,
          side: EmbyLandscapeSide.auto,
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        isNull,
      );
    });

    test('适应宽高：宽>高横屏（带朝向），高>宽竖屏', () {
      expect(
        resolveEmbyOrientations(
          mode: EmbyOrientationMode.fitAspect,
          side: EmbyLandscapeSide.cameraRight,
          videoWidth: 1920,
          videoHeight: 1080,
        ),
        [DeviceOrientation.landscapeRight],
      );
      expect(
        resolveEmbyOrientations(
          mode: EmbyOrientationMode.fitAspect,
          side: EmbyLandscapeSide.auto,
          videoWidth: 1080,
          videoHeight: 1920,
        ),
        [DeviceOrientation.portraitUp],
      );
    });

    test('适应宽高：尺寸未知/相等时不动，等尺寸出来再解析', () {
      for (final (w, h) in [(null, null), (0, 1080), (1920, 0), (100, 100)]) {
        expect(
          resolveEmbyOrientations(
            mode: EmbyOrientationMode.fitAspect,
            side: EmbyLandscapeSide.auto,
            videoWidth: w,
            videoHeight: h,
          ),
          isNull,
        );
      }
    });
  });

  group('解析与默认值', () {
    test('模式解析：合法值命中，非法/空走 fallback', () {
      expect(
        EmbyOrientationMode.parse(
          'fit',
          fallback: EmbyOrientationMode.forceLandscape,
        ),
        EmbyOrientationMode.fitAspect,
      );
      expect(
        EmbyOrientationMode.parse(
          'bogus',
          fallback: EmbyOrientationMode.forceLandscape,
        ),
        EmbyOrientationMode.forceLandscape,
      );
      expect(
        EmbyOrientationMode.parse(
          null,
          fallback: EmbyOrientationMode.unchanged,
        ),
        EmbyOrientationMode.unchanged,
      );
    });

    test('横屏朝向解析：非法走自动', () {
      expect(
        EmbyLandscapeSide.parse('cameraLeft'),
        EmbyLandscapeSide.cameraLeft,
      );
      expect(EmbyLandscapeSide.parse('bogus'), EmbyLandscapeSide.auto);
      expect(EmbyLandscapeSide.parse(null), EmbyLandscapeSide.auto);
    });

    test('设置键默认值与截图一致且在 all 列表里', () {
      expect(SettingsKeys.embyEnterOrientation.defaultValue, 'landscape');
      expect(SettingsKeys.embySwitchOrientation.defaultValue, 'unchanged');
      expect(SettingsKeys.embyLandscapeSide.defaultValue, 'auto');
      expect(SettingsKeys.all, contains(SettingsKeys.embyEnterOrientation));
      expect(SettingsKeys.all, contains(SettingsKeys.embySwitchOrientation));
      expect(SettingsKeys.all, contains(SettingsKeys.embyLandscapeSide));
    });

    test('选项文案与截图一致', () {
      expect(EmbyOrientationMode.values.map((m) => m.label), [
        '适应宽高',
        '无变化',
        '强制横屏',
        '强制竖屏',
      ]);
      expect(EmbyLandscapeSide.values.map((s) => s.label), [
        '自动',
        '摄像头在左边',
        '摄像头在右边',
      ]);
    });
  });
}
