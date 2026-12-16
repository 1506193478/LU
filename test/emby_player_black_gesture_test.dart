import 'package:flutter_test/flutter_test.dart';
import 'package:XL/modules/emby/emby_models.dart';
import 'package:XL/pages/emby/player/emby_scrub_math.dart';
import 'package:XL/pages/player/controller/player_playback_controller.dart';

void main() {
  group('resolveHwdec iOS 黑屏修复', () {
    test('iOS 默认 auto-safe/auto/videotoolbox 下发 videotoolbox-copy', () {
      for (final configured in ['auto-safe', 'auto', 'videotoolbox', '']) {
        expect(
          resolveHwdec(
            isIOS: true,
            hardwareAcceleration: true,
            configured: configured,
          ),
          'videotoolbox-copy',
          reason: configured,
        );
      }
    });

    test('用户显式选其它值尊重原值', () {
      expect(
        resolveHwdec(
          isIOS: true,
          hardwareAcceleration: true,
          configured: 'auto-copy',
        ),
        'auto-copy',
      );
      expect(
        resolveHwdec(
          isIOS: true,
          hardwareAcceleration: true,
          configured: 'videotoolbox-copy',
        ),
        'videotoolbox-copy',
      );
    });

    test('非 iOS 不改，关硬解是 no，override 优先级最高', () {
      expect(
        resolveHwdec(
          isIOS: false,
          hardwareAcceleration: true,
          configured: 'auto-safe',
        ),
        'auto-safe',
      );
      expect(
        resolveHwdec(
          isIOS: true,
          hardwareAcceleration: false,
          configured: 'auto-safe',
        ),
        'no',
      );
      // 黑屏回退软解 / 解码面板切换走 override，压过全局开关。
      expect(
        resolveHwdec(
          isIOS: true,
          hardwareAcceleration: true,
          configured: 'auto-safe',
          override: 'no',
        ),
        'no',
      );
      expect(
        resolveHwdec(
          isIOS: true,
          hardwareAcceleration: false,
          configured: 'auto-safe',
          override: 'videotoolbox-copy',
        ),
        'videotoolbox-copy',
      );
    });
  });

  group('EmbyVerticalGestureSession 总位移', () {
    test('音量：上划总位移累积，不是单帧增量', () {
      const session = EmbyVerticalGestureSession(
        isVolume: true,
        startValue: 50,
        startDy: 400,
      );
      // 屏高 800，量程行程 480px。落点 400 上划到 280 = +25。
      expect(session.valueAt(400, 800, 100), 50);
      expect(session.valueAt(340, 800, 100), closeTo(62.5, 0.001));
      expect(session.valueAt(280, 800, 100), closeTo(75, 0.001));
      // 来回划严格可逆，不漂移。
      expect(session.valueAt(400, 800, 100), 50);
    });

    test('亮度：下划减小并夹在 0~1', () {
      const session = EmbyVerticalGestureSession(
        isVolume: false,
        startValue: 0.5,
        startDy: 200,
      );
      expect(session.valueAt(440, 800, 1), closeTo(0, 0.001));
      expect(session.valueAt(800, 800, 1), 0);
      expect(session.valueAt(-400, 800, 1), 1);
    });

    test('音量夹在 0~100', () {
      const session = EmbyVerticalGestureSession(
        isVolume: true,
        startValue: 90,
        startDy: 400,
      );
      expect(session.valueAt(0, 800, 100), 100);
      expect(session.valueAt(900, 800, 100), 0);
    });
  });

  group('黑屏采样判定', () {
    List<int> frame(int r, int g, int b, {int w = 64, int h = 36}) {
      final bytes = List<int>.filled(w * h * 4, 255);
      for (var i = 0; i < w * h; i++) {
        bytes[i * 4] = r;
        bytes[i * 4 + 1] = g;
        bytes[i * 4 + 2] = b;
      }
      return bytes;
    }

    test('纯黑判黑', () {
      final stats = sampleFrameLuma(frame(0, 0, 0), 64, 36);
      expect(stats.isBlack, isTrue);
      expect(stats.meanLuma, 0);
    });

    test('暗场不误报：平均亮度 12 的夜戏不是黑屏', () {
      final stats = sampleFrameLuma(frame(12, 12, 14), 64, 36);
      expect(stats.isBlack, isFalse);
    });

    test('正常画面不判黑', () {
      final stats = sampleFrameLuma(frame(90, 70, 60), 64, 36);
      expect(stats.isBlack, isFalse);
    });

    test('信箱黑边不影响：中部有画面就不判黑', () {
      final bytes = frame(0, 0, 0);
      // 中部区域填亮色，上下黑边保持纯黑。
      for (var y = 10; y < 26; y++) {
        for (var x = 16; x < 48; x++) {
          final i = (y * 64 + x) * 4;
          bytes[i] = 120;
          bytes[i + 1] = 100;
          bytes[i + 2] = 80;
        }
      }
      expect(sampleFrameLuma(bytes, 64, 36).isBlack, isFalse);
    });

    test('缓冲不足不判黑（sampleCount=0）', () {
      final stats = sampleFrameLuma(const [0, 0, 0, 255], 64, 36);
      expect(stats.sampleCount, 0);
      expect(stats.isBlack, isFalse);
    });
  });

  group('EmbyMediaStream 字段解析', () {
    test('BitDepth / VideoRangeType / Profile', () {
      final stream = EmbyMediaStream.fromJson({
        'Index': 0,
        'Type': 'Video',
        'Codec': 'hevc',
        'Profile': 'Main 10',
        'VideoRange': 'HDR',
        'VideoRangeType': 'HDR10',
        'BitDepth': 10,
        'Width': 3840,
        'Height': 2160,
      });
      expect(stream.bitDepth, 10);
      expect(stream.videoRangeType, 'HDR10');
      expect(stream.profile, 'Main 10');
    });

    test('服务端没给 BitDepth 时为 null，不猜', () {
      final stream = EmbyMediaStream.fromJson({
        'Index': 0,
        'Type': 'Video',
        'Codec': 'h264',
      });
      expect(stream.bitDepth, isNull);
    });
  });
}
