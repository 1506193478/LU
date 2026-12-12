import 'package:flutter_test/flutter_test.dart';
import 'package:XL/pages/emby/player/emby_scrub_math.dart';

void main() {
  group('EmbyScrubSession 相对拖动', () {
    // 2 小时电影、800px 轨道：1:1 映射下 1px = 9 秒。
    const duration = Duration(hours: 2);
    const trackWidth = 800.0;

    test('抓取不跳变：锚点就是起始位置，与抓在哪无关', () {
      final session = EmbyScrubSession(
        startPosition: const Duration(minutes: 30),
        duration: duration,
        trackWidth: trackWidth,
      );
      expect(session.position, const Duration(minutes: 30));
      expect(session.delta, Duration.zero);
    });

    test('小拖严格 1:1：10px = 90 秒，不带任何倍率', () {
      final session = EmbyScrubSession(
        startPosition: const Duration(minutes: 30),
        duration: duration,
        trackWidth: trackWidth,
      );
      session.add(10, 0);
      expect(session.position, const Duration(minutes: 31, seconds: 30));
      expect(session.delta, const Duration(seconds: 90));
    });

    test('增量累积与一次到位一致', () {
      final a = EmbyScrubSession(
        startPosition: const Duration(minutes: 30),
        duration: duration,
        trackWidth: trackWidth,
      );
      final b = EmbyScrubSession(
        startPosition: const Duration(minutes: 30),
        duration: duration,
        trackWidth: trackWidth,
      );
      a.add(40, 0);
      for (var i = 0; i < 8; i++) {
        b.add(5, 0);
      }
      expect(a.position, b.position);
    });

    test('夹在 0 ~ duration 内', () {
      final session = EmbyScrubSession(
        startPosition: const Duration(seconds: 5),
        duration: duration,
        trackWidth: trackWidth,
      );
      session.add(-1000, 0);
      expect(session.position, Duration.zero);
      session.add(100000, 0);
      expect(session.position, duration);
    });

    test('duration 为零或轨道无宽度时不动', () {
      final session = EmbyScrubSession(
        startPosition: Duration.zero,
        duration: Duration.zero,
        trackWidth: trackWidth,
      );
      session.add(100, 0);
      expect(session.position, Duration.zero);
    });
  });

  group('精细拖动', () {
    test('轨道附近保持 1:1，离开越远越慢，有下限', () {
      expect(fineScrubSensitivity(0), 1);
      expect(fineScrubSensitivity(24), 1);
      expect(fineScrubSensitivity(-24), 1);
      expect(fineScrubSensitivity(62), closeTo(0.5, 0.001));
      expect(fineScrubSensitivity(140), lessThan(0.3));
      expect(fineScrubSensitivity(10000), 0.08);
    });

    test('纵向拉开后同样的横向位移走得更少，且不漂移', () {
      const duration = Duration(hours: 2);
      final coarse = EmbyScrubSession(
        startPosition: const Duration(minutes: 30),
        duration: duration,
        trackWidth: 800,
      );
      final fine = EmbyScrubSession(
        startPosition: const Duration(minutes: 30),
        duration: duration,
        trackWidth: 800,
      );
      coarse.add(20, 0);
      fine.add(20, 140);
      expect(fine.delta, lessThan(coarse.delta));
      expect(fine.sensitivity, lessThan(0.3));
      // 只上下移动、不横向移动，位置不该自己漂。
      final before = fine.position;
      fine.add(0, 0);
      fine.add(0, 200);
      expect(fine.position, before);
      expect(fine.sensitivity, lessThan(0.2));
    });
  });

  group('点按绝对定位', () {
    test('点哪去哪，越界夹住', () {
      const duration = Duration(minutes: 40);
      expect(positionForTrackX(0, 400, duration), Duration.zero);
      expect(positionForTrackX(200, 400, duration),
          const Duration(minutes: 20));
      expect(positionForTrackX(9999, 400, duration), duration);
      expect(positionForTrackX(-50, 400, duration), Duration.zero);
      expect(positionForTrackX(100, 0, duration), Duration.zero);
    });
  });

  group('画面横向手势 seek（与进度条分开的灵敏度）', () {
    test('长片划满整屏封顶 2 分钟，小划只有几秒', () {
      const duration = Duration(hours: 2);
      expect(gestureSeekSpan(duration), const Duration(minutes: 2));
      // 800px 屏宽小划 20px = 3 秒，不再是旧映射的 3 分钟。
      expect(gestureSeekDelta(20, 800, duration),
          const Duration(seconds: 3));
      expect(gestureSeekDelta(-20, 800, duration),
          const Duration(seconds: -3));
    });

    test('短片划满为全片 1/4，下限 30 秒但不超过全片', () {
      expect(gestureSeekSpan(const Duration(minutes: 24)),
          const Duration(minutes: 2));
      expect(gestureSeekSpan(const Duration(minutes: 4)),
          const Duration(minutes: 1));
      expect(gestureSeekSpan(const Duration(seconds: 90)),
          const Duration(seconds: 30));
      expect(gestureSeekSpan(const Duration(seconds: 20)),
          const Duration(seconds: 20));
      expect(gestureSeekSpan(Duration.zero), Duration.zero);
    });
  });

  group('formatScrubDelta', () {
    test('带符号的偏移文案', () {
      expect(formatScrubDelta(Duration.zero), '+0:00');
      expect(formatScrubDelta(const Duration(seconds: 45)), '+0:45');
      expect(formatScrubDelta(const Duration(seconds: -723)), '-12:03');
      expect(
          formatScrubDelta(const Duration(hours: 1, minutes: 2, seconds: 3)),
          '+1:02:03');
    });
  });
}
