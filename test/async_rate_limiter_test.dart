import 'package:flutter_test/flutter_test.dart';
import 'package:XL/utils/async_rate_limiter.dart';

/// Deterministic fake clock: delaying advances [now] instantly and records
/// every requested wait, so spacing assertions don't depend on real timers
/// (flutter_test's fake-async zone makes wall-clock timing flaky in CI).
class _FakeClock {
  _FakeClock() : start = DateTime(2026, 1, 1) {
    now = start;
  }

  final DateTime start;
  late DateTime now;
  final List<Duration> waits = [];

  int get elapsedMilliseconds => now.difference(start).inMilliseconds;

  AsyncRateLimiter limiter(Duration period, {bool advanceClock = true}) =>
      AsyncRateLimiter(
        period,
        now: () => now,
        delay: (duration) async {
          waits.add(duration);
          if (advanceClock) now = now.add(duration);
        },
      );
}

void main() {
  group('AsyncRateLimiter', () {
    test('first acquire completes immediately without unnecessary delay',
        () async {
      final clock = _FakeClock();
      final limiter = clock.limiter(const Duration(milliseconds: 50));
      await limiter.acquire();

      expect(clock.waits, isEmpty);
      expect(clock.elapsedMilliseconds, lessThan(30));
    });

    test('serial sequential calls maintain at least period spacing', () async {
      const period = Duration(milliseconds: 40);
      final clock = _FakeClock();
      final limiter = clock.limiter(period);

      final timestamps = <int>[];
      for (var i = 0; i < 3; i++) {
        await limiter.acquire();
        timestamps.add(clock.elapsedMilliseconds);
      }

      expect(timestamps.length, 3);
      for (var i = 1; i < timestamps.length; i++) {
        final diff = timestamps[i] - timestamps[i - 1];
        expect(diff, greaterThanOrEqualTo(35));
      }
    });

    test('concurrent callers are spaced apart into sequential time slots',
        () async {
      const period = Duration(milliseconds: 40);
      final clock = _FakeClock();
      // Don't advance the clock: concurrent callers all reserve their
      // slots against the same instant, like real simultaneous calls.
      final limiter = clock.limiter(period, advanceClock: false);

      await Future.wait(
        List.generate(4, (_) => limiter.acquire()),
      );

      // First caller takes the immediate slot; the rest reserve slots one
      // period apart, so their requested waits grow by one period each.
      expect(clock.waits.length, 3);
      final slots = [0, ...clock.waits.map((w) => w.inMilliseconds)];
      for (var i = 1; i < slots.length; i++) {
        expect(slots[i] - slots[i - 1], greaterThanOrEqualTo(35));
      }
    });

    test('run passes return value and preserves rate limit on failure',
        () async {
      const period = Duration(milliseconds: 40);
      final clock = _FakeClock();
      final limiter = clock.limiter(period);

      final firstResult = await limiter.run(() async => 'success');
      expect(firstResult, 'success');

      await expectLater(
        limiter.run(() async => throw StateError('action error')),
        throwsStateError,
      );

      final secondResult = await limiter.run(() async => 'recovered');
      expect(secondResult, 'recovered');

      expect(clock.elapsedMilliseconds, greaterThanOrEqualTo(70));
    });
  });
}
