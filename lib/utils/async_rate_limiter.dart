import 'dart:async';

/// Ensures asynchronous operations are spaced apart by at least a minimum interval.
///
/// [now] and [delay] are injectable so tests can drive the limiter with a
/// fake clock instead of relying on real timers (flutter_test's fake-async
/// zone makes wall-clock timing assertions flaky).
class AsyncRateLimiter {
  AsyncRateLimiter(
    this.period, {
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
  })  : _now = now ?? DateTime.now,
        _delay = delay ?? Future.delayed {
    _nextAllowedTime = _now();
  }

  final Duration period;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  late DateTime _nextAllowedTime;

  /// Waits until the next allowed time slot and reserves the following slot.
  Future<void> acquire() async {
    final now = _now();
    final scheduledTime =
        _nextAllowedTime.isAfter(now) ? _nextAllowedTime : now;
    _nextAllowedTime = scheduledTime.add(period);
    final waitDuration = scheduledTime.difference(now);
    if (waitDuration > Duration.zero) {
      await _delay(waitDuration);
    }
  }

  /// Runs [action] after acquiring a rate-limited time slot.
  Future<T> run<T>(Future<T> Function() action) async {
    await acquire();
    return await action();
  }
}
