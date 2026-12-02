import 'dart:async';

import 'rate_limiter.dart';

/// Priority lanes for background network sync.
enum SyncPriority {
  /// Cold cache miss blocking the active screen (preempts lower lanes).
  p0Critical,

  /// Predictive prefetch (touch-down intent, viewport lookahead).
  p1Prefetch,

  /// Periodic/foreground stale revalidation (paused when app is backgrounded).
  p2Background,
}

class SyncStats {
  const SyncStats({
    required this.queuedCount,
    required this.inFlightCount,
    required this.completedCount,
    required this.dedupedCount,
    required this.failedCount,
    required this.backgroundPaused,
  });

  final int queuedCount;
  final int inFlightCount;
  final int completedCount;
  final int dedupedCount;
  final int failedCount;
  final bool backgroundPaused;
}

class _SyncJob {
  _SyncJob({
    required this.key,
    required this.priority,
    required this.work,
    required this.completer,
  });

  final String key;
  SyncPriority priority;
  final Future<void> Function() work;
  final Completer<void> completer;
}

/// Priority-driven, single-flight, rate-limited background sync pool.
///
/// - Deduplicates concurrent requests for the same [key].
/// - Promotes queued low-priority jobs immediately if requested at a higher priority.
/// - Respects [maxConcurrency] and [rateLimiter] to avoid 429s and UI jank.
/// - Supports pausing [SyncPriority.p2Background] when the phone app is backgrounded.
class PrioritySyncEngine {
  PrioritySyncEngine({
    this.maxConcurrency = 3,
    TokenBucketRateLimiter? rateLimiter,
  }) : _rateLimiter = rateLimiter ??
            TokenBucketRateLimiter(capacity: 8, refillPerSecond: 6.0);

  final int maxConcurrency;
  final TokenBucketRateLimiter _rateLimiter;

  final List<_SyncJob> _queue = <_SyncJob>[];
  final Map<String, _SyncJob> _queuedByKey = <String, _SyncJob>{};
  final Map<String, Future<void>> _inFlightByKey = <String, Future<void>>{};

  final StreamController<SyncStats> _statsController =
      StreamController<SyncStats>.broadcast();

  int _completedCount = 0;
  int _dedupedCount = 0;
  int _failedCount = 0;
  bool _backgroundPaused = false;
  bool _disposed = false;

  Stream<SyncStats> get statsStream => _statsController.stream;

  SyncStats get currentStats => SyncStats(
        queuedCount: _queue.length,
        inFlightCount: _inFlightByKey.length,
        completedCount: _completedCount,
        dedupedCount: _dedupedCount,
        failedCount: _failedCount,
        backgroundPaused: _backgroundPaused,
      );

  /// Enqueues [work] under a canonical [key] at [priority].
  ///
  /// If [key] is already in-flight or queued, returns the existing Future
  /// (and promotes its priority if the new caller has higher urgency).
  Future<void> enqueue({
    required String key,
    required SyncPriority priority,
    required Future<void> Function() work,
  }) {
    if (_disposed) {
      return Future<void>.value();
    }

    // Single-flight deduplication: already running.
    final Future<void>? running = _inFlightByKey[key];
    if (running != null) {
      _dedupedCount++;
      _emitStats();
      return running;
    }

    // Already queued: promote priority if needed.
    final _SyncJob? existing = _queuedByKey[key];
    if (existing != null) {
      _dedupedCount++;
      if (priority.index < existing.priority.index) {
        existing.priority = priority;
      }
      _emitStats();
      return existing.completer.future;
    }

    final _SyncJob job = _SyncJob(
      key: key,
      priority: priority,
      work: work,
      completer: Completer<void>(),
    );
    _queue.add(job);
    _queuedByKey[key] = job;
    _emitStats();
    _pump();
    return job.completer.future;
  }

  /// Pauses P2 background revalidation (e.g., when app goes to background or metered).
  void pauseBackground() {
    _backgroundPaused = true;
    _emitStats();
  }

  /// Resumes P2 background revalidation (e.g., when app returns to foreground).
  void resumeBackground() {
    _backgroundPaused = false;
    _emitStats();
    _pump();
  }

  void _pump() {
    if (_disposed) {
      return;
    }
    while (_inFlightByKey.length < maxConcurrency) {
      final _SyncJob? next = _dequeueNext();
      if (next == null) {
        break;
      }
      _startJob(next);
    }
  }

  _SyncJob? _dequeueNext() {
    int bestIndex = -1;
    for (int i = 0; i < _queue.length; i++) {
      final _SyncJob candidate = _queue[i];
      if (_backgroundPaused && candidate.priority == SyncPriority.p2Background) {
        continue;
      }
      if (bestIndex == -1 ||
          candidate.priority.index < _queue[bestIndex].priority.index) {
        bestIndex = i;
        if (candidate.priority == SyncPriority.p0Critical) {
          break;
        }
      }
    }
    if (bestIndex == -1) {
      return null;
    }
    final _SyncJob job = _queue.removeAt(bestIndex);
    _queuedByKey.remove(job.key);
    return job;
  }

  void _startJob(_SyncJob job) {
    final Future<void> runFuture = () async {
      try {
        await _rateLimiter.acquire();
        await job.work();
        _completedCount++;
        if (!job.completer.isCompleted) {
          job.completer.complete();
        }
      } catch (err, st) {
        _failedCount++;
        if (!job.completer.isCompleted) {
          job.completer.completeError(err, st);
        }
      } finally {
        _inFlightByKey.remove(job.key);
        _emitStats();
        _pump();
      }
    }();

    _inFlightByKey[job.key] = runFuture;
    _emitStats();
  }

  void _emitStats() {
    if (!_statsController.isClosed) {
      _statsController.add(currentStats);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final _SyncJob job in _queue) {
      if (!job.completer.isCompleted) {
        job.completer.complete();
      }
    }
    _queue.clear();
    _queuedByKey.clear();
    await _statsController.close();
  }
}
