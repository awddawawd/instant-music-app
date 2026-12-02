import 'dart:async';

/// Token-bucket rate limiter to keep background sync well under API quotas
/// (e.g., Deezer's documented 50 requests / 5 seconds public REST API quota).
class TokenBucketRateLimiter {
  TokenBucketRateLimiter({
    required this.capacity,
    required this.refillPerSecond,
    DateTime Function()? clock,
  })  : assert(capacity > 0),
        assert(refillPerSecond > 0),
        _tokens = capacity.toDouble(),
        _clock = clock ?? DateTime.now,
        _lastRefill = (clock ?? DateTime.now)();

  final int capacity;
  final double refillPerSecond;
  final DateTime Function() _clock;

  double _tokens;
  DateTime _lastRefill;

  /// Waits until a token is available, then consumes 1 token.
  Future<void> acquire() async {
    while (true) {
      _refill();
      if (_tokens >= 1.0) {
        _tokens -= 1.0;
        return;
      }
      final double deficit = 1.0 - _tokens;
      final int waitMs = ((deficit / refillPerSecond) * 1000).ceil().clamp(1, 5000);
      await Future<void>.delayed(Duration(milliseconds: waitMs));
    }
  }

  void _refill() {
    final DateTime now = _clock();
    final double elapsedSeconds =
        now.difference(_lastRefill).inMicroseconds / 1e6;
    if (elapsedSeconds <= 0) {
      return;
    }
    _tokens = (_tokens + elapsedSeconds * refillPerSecond)
        .clamp(0.0, capacity.toDouble());
    _lastRefill = now;
  }
}
