import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../data/models/music_models.dart';

enum FakeDownloadStatus { notDownloaded, queued, downloading, downloaded }

@immutable
class FakeDownloadEntry {
  const FakeDownloadEntry({
    required this.track,
    required this.status,
    required this.progress,
    required this.simulatedSizeBytes,
  });

  final TrackSummary track;
  final FakeDownloadStatus status;
  final double progress;
  final int simulatedSizeBytes;

  String get formattedSize {
    final double mb = simulatedSizeBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

/// Simulated offline download manager persisted in SQLite (`fake_downloads`).
///
/// Models realistic queued/progress/completed download UX (including bulk album
/// downloads, concurrency capping, cancel, and simulated storage accounting)
/// strictly as local metadata—no audio files are downloaded or stored on disk.
class FakeDownloadManager {
  FakeDownloadManager({
    required Database database,
    this.maxConcurrent = 2,
    this.stepInterval = const Duration(milliseconds: 120),
    this.stepsPerTrack = 10,
    DateTime Function()? clock,
  })  : _db = database,
        _clock = clock ?? DateTime.now;

  final Database _db;
  final int maxConcurrent;
  final Duration stepInterval;
  final int stepsPerTrack;
  final DateTime Function() _clock;

  final Map<int, FakeDownloadEntry> _entries = <int, FakeDownloadEntry>{};
  final List<int> _queue = <int>[];
  final Map<int, Timer> _activeTimers = <int, Timer>{};

  final StreamController<Map<int, FakeDownloadEntry>> _controller =
      StreamController<Map<int, FakeDownloadEntry>>.broadcast();

  bool _disposed = false;

  /// Hydrates previously completed simulated downloads from SQLite on launch.
  Future<void> init() async {
    if (!_db.isOpen) {
      return;
    }
    final List<Map<String, Object?>> rows =
        await _db.query('fake_downloads', orderBy: 'downloaded_at DESC');
    _entries.clear();
    for (final Map<String, Object?> row in rows) {
      final TrackSummary track = TrackSummary.fromStorageJson(
        jsonDecode(row['track_json']! as String) as Map<String, dynamic>,
      );
      _entries[track.trackId] = FakeDownloadEntry(
        track: track,
        status: FakeDownloadStatus.downloaded,
        progress: 1.0,
        simulatedSizeBytes: (row['size_bytes']! as num).toInt(),
      );
    }
    _emit();
  }

  /// Synchronous status lookup for 0 ms UI rendering.
  FakeDownloadEntry? entryOf(int trackId) => _entries[trackId];

  FakeDownloadStatus statusOf(int trackId) =>
      _entries[trackId]?.status ?? FakeDownloadStatus.notDownloaded;

  bool isDownloaded(int trackId) =>
      statusOf(trackId) == FakeDownloadStatus.downloaded;

  Map<int, FakeDownloadEntry> get entriesSnapshot =>
      Map<int, FakeDownloadEntry>.unmodifiable(_entries);

  List<FakeDownloadEntry> get downloadedEntries => _entries.values
      .where((FakeDownloadEntry e) => e.status == FakeDownloadStatus.downloaded)
      .toList();

  int get totalSimulatedBytes => downloadedEntries.fold<int>(
        0,
        (int acc, FakeDownloadEntry e) => acc + e.simulatedSizeBytes,
      );

  Stream<Map<int, FakeDownloadEntry>> watchEntries() => _controller.stream;

  /// Queues a simulated download for [track] (0 ms instant UI feedback).
  void downloadTrack(TrackSummary track) {
    if (_disposed) {
      return;
    }
    final FakeDownloadEntry? existing = _entries[track.trackId];
    if (existing != null &&
        existing.status != FakeDownloadStatus.notDownloaded) {
      return;
    }

    // Realistic simulated size (~128 kbps => ~16 KB/s, minimum 1.2 MB).
    final int sizeBytes = math.max(1200000, track.durationSeconds * 16000);
    _entries[track.trackId] = FakeDownloadEntry(
      track: track,
      status: FakeDownloadStatus.queued,
      progress: 0.0,
      simulatedSizeBytes: sizeBytes,
    );
    _queue.add(track.trackId);
    _emit();
    _pump();
  }

  /// Queues all tracks in an album/playlist cleanly.
  void downloadTracks(Iterable<TrackSummary> tracks) {
    for (final TrackSummary t in tracks) {
      downloadTrack(t);
    }
  }

  /// Cancels an active/queued download or removes a completed one.
  Future<void> removeOrCancel(int trackId) async {
    _activeTimers.remove(trackId)?.cancel();
    _queue.remove(trackId);
    _entries.remove(trackId);
    _emit();

    if (_db.isOpen) {
      await _db.delete(
        'fake_downloads',
        where: 'track_id = ?',
        whereArgs: <Object?>[trackId],
      );
    }
    _pump();
  }

  /// Clears all simulated downloads.
  Future<void> clearAll() async {
    for (final Timer t in _activeTimers.values) {
      t.cancel();
    }
    _activeTimers.clear();
    _queue.clear();
    _entries.clear();
    _emit();

    if (_db.isOpen) {
      await _db.delete('fake_downloads');
    }
  }

  void _pump() {
    if (_disposed) {
      return;
    }
    while (_activeTimers.length < maxConcurrent && _queue.isNotEmpty) {
      final int trackId = _queue.removeAt(0);
      final FakeDownloadEntry? entry = _entries[trackId];
      if (entry == null) {
        continue;
      }
      _startSimulatedTransfer(entry);
    }
  }

  void _startSimulatedTransfer(FakeDownloadEntry initial) {
    final int trackId = initial.track.trackId;
    int step = 0;

    _entries[trackId] = FakeDownloadEntry(
      track: initial.track,
      status: FakeDownloadStatus.downloading,
      progress: 0.05,
      simulatedSizeBytes: initial.simulatedSizeBytes,
    );
    _emit();

    _activeTimers[trackId] = Timer.periodic(stepInterval, (Timer timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      step++;
      if (step >= stepsPerTrack) {
        timer.cancel();
        _activeTimers.remove(trackId);
        final FakeDownloadEntry done = FakeDownloadEntry(
          track: initial.track,
          status: FakeDownloadStatus.downloaded,
          progress: 1.0,
          simulatedSizeBytes: initial.simulatedSizeBytes,
        );
        _entries[trackId] = done;
        _emit();
        unawaited(_persistCompleted(done));
        _pump();
      } else {
        _entries[trackId] = FakeDownloadEntry(
          track: initial.track,
          status: FakeDownloadStatus.downloading,
          progress: (step / stepsPerTrack).clamp(0.05, 0.98),
          simulatedSizeBytes: initial.simulatedSizeBytes,
        );
        _emit();
      }
    });
  }

  Future<void> _persistCompleted(FakeDownloadEntry entry) async {
    if (_disposed || !_db.isOpen) {
      return;
    }
    try {
      await _db.insert(
        'fake_downloads',
        <String, Object?>{
          'track_id': entry.track.trackId,
          'track_json': jsonEncode(entry.track.toJson()),
          'size_bytes': entry.simulatedSizeBytes,
          'downloaded_at': _clock().millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {
      // Ignore close race during app shutdown.
    }
  }

  void _emit() {
    if (!_controller.isClosed) {
      _controller.add(entriesSnapshot);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final Timer t in _activeTimers.values) {
      t.cancel();
    }
    _activeTimers.clear();
    _queue.clear();
    await _controller.close();
  }
}
