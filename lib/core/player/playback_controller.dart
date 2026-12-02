import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import 'audio_backend.dart';

enum PlayerRepeatMode { off, all, one }

enum PlaybackSourceMode { none, preview, simulated }

@immutable
class PlaybackState {
  const PlaybackState({
    required this.currentTrack,
    required this.isPlaying,
    required this.position,
    required this.duration,
    required this.shuffleEnabled,
    required this.repeatMode,
    required this.upNext,
    required this.historyCount,
    required this.sourceMode,
  });

  static const PlaybackState idle = PlaybackState(
    currentTrack: null,
    isPlaying: false,
    position: Duration.zero,
    duration: Duration.zero,
    shuffleEnabled: false,
    repeatMode: PlayerRepeatMode.off,
    upNext: <TrackSummary>[],
    historyCount: 0,
    sourceMode: PlaybackSourceMode.none,
  );

  final TrackSummary? currentTrack;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final bool shuffleEnabled;
  final PlayerRepeatMode repeatMode;
  final List<TrackSummary> upNext;
  final int historyCount;
  final PlaybackSourceMode sourceMode;

  bool get hasTrack => currentTrack != null;

  double get progress {
    if (duration.inMilliseconds <= 0) {
      return 0.0;
    }
    return (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }
}

/// Spotify-style playback, transport, and queue controller.
///
/// - Starts playback state updates in 0 ms (no spinner lag).
/// - Fetches fresh official public 30s preview URLs just-in-time via
///   `api.deezer.com/track/{id}` (never caches expiring signed URLs), with
///   seamless fallback to [SimulatedAudioBackend] when offline.
/// - Maintains explicit user-added Up Next tracks ahead of remaining context
///   tracks, plus full history, shuffle, repeat, reorder, and seek support.
class PlaybackController {
  PlaybackController({
    required this.repository,
    AudioOutputBackend? backend,
    math.Random? random,
  })  : _backend = backend ?? HybridAudioOutputBackend(),
        _random = random ?? math.Random() {
    _posSub = _backend.positionStream.listen((Duration pos) {
      _position = pos;
      _emit();
    });
    _durSub = _backend.durationStream.listen((Duration? dur) {
      if (dur != null && dur > Duration.zero) {
        _duration = dur;
        _emit();
      }
    });
    _playingSub = _backend.playingStream.listen((bool playing) {
      _isPlaying = playing;
      _emit();
    });
    _completedSub = _backend.completedStream.listen((_) {
      unawaited(_handleTrackCompleted());
    });
  }

  final MusicRepository repository;
  final AudioOutputBackend _backend;
  final math.Random _random;

  late final StreamSubscription<Duration> _posSub;
  late final StreamSubscription<Duration?> _durSub;
  late final StreamSubscription<bool> _playingSub;
  late final StreamSubscription<void> _completedSub;

  final StreamController<PlaybackState> _stateController =
      StreamController<PlaybackState>.broadcast();

  TrackSummary? _currentTrack;
  final List<TrackSummary> _history = <TrackSummary>[];
  final List<TrackSummary> _upNext = <TrackSummary>[];
  List<TrackSummary> _unshuffledContextBackup = <TrackSummary>[];
  List<TrackSummary> _contextOrigin = <TrackSummary>[];

  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _shuffleEnabled = false;
  PlayerRepeatMode _repeatMode = PlayerRepeatMode.off;
  PlaybackSourceMode _sourceMode = PlaybackSourceMode.none;
  int _loadSeq = 0;
  bool _disposed = false;

  PlaybackState get state => PlaybackState(
        currentTrack: _currentTrack,
        isPlaying: _isPlaying,
        position: _position,
        duration: _duration,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
        upNext: List<TrackSummary>.unmodifiable(_upNext),
        historyCount: _history.length,
        sourceMode: _sourceMode,
      );

  Stream<PlaybackState> get stateStream => _stateController.stream;

  /// Plays [tracks] starting at [startIndex] and loads the rest into Up Next.
  Future<void> playContext(
    List<TrackSummary> tracks, {
    int startIndex = 0,
  }) async {
    if (tracks.isEmpty) {
      return;
    }
    final int safeIndex = startIndex.clamp(0, tracks.length - 1);
    final TrackSummary chosen = tracks[safeIndex];

    if (_currentTrack != null && _currentTrack!.trackId != chosen.trackId) {
      _pushHistory(_currentTrack!);
    }

    _contextOrigin = List<TrackSummary>.from(tracks);
    final List<TrackSummary> remaining = <TrackSummary>[
      ...tracks.sublist(safeIndex + 1),
    ];
    _unshuffledContextBackup = List<TrackSummary>.from(remaining);
    if (_shuffleEnabled) {
      remaining.shuffle(_random);
    }

    _upNext
      ..clear()
      ..addAll(remaining);

    await _startTrack(chosen);
  }

  /// Plays a single track immediately without clearing the rest of the queue.
  Future<void> playTrack(TrackSummary track) async {
    if (_currentTrack != null && _currentTrack!.trackId != track.trackId) {
      _pushHistory(_currentTrack!);
    }
    await _startTrack(track);
  }

  /// Inserts [track] right at the front of Up Next.
  void playNext(TrackSummary track) {
    if (_currentTrack == null) {
      unawaited(playTrack(track));
      return;
    }
    _upNext.insert(0, track);
    repository.prefetchTrackBundle(track);
    _emit();
  }

  /// Appends [track] to the end of Up Next.
  void addToQueue(TrackSummary track) {
    if (_currentTrack == null) {
      unawaited(playTrack(track));
      return;
    }
    _upNext.add(track);
    repository.prefetchTrackBundle(track);
    _emit();
  }

  /// Removes a track from Up Next by index.
  void removeUpNextAt(int index) {
    if (index < 0 || index >= _upNext.length) {
      return;
    }
    _upNext.removeAt(index);
    _emit();
  }

  /// Reorders Up Next using already-adjusted target index (matching `onReorderItem`).
  void reorderUpNext(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _upNext.length) {
      return;
    }
    final int target = newIndex.clamp(0, _upNext.length - 1);
    final TrackSummary item = _upNext.removeAt(oldIndex);
    _upNext.insert(target, item);
    _emit();
  }

  /// Jumps directly to an item in Up Next, moving skipped items into history.
  Future<void> jumpToUpNext(int index) async {
    if (index < 0 || index >= _upNext.length) {
      return;
    }
    if (_currentTrack != null) {
      _pushHistory(_currentTrack!);
    }
    for (int i = 0; i < index; i++) {
      _pushHistory(_upNext[i]);
    }
    final TrackSummary chosen = _upNext[index];
    _upNext.removeRange(0, index + 1);
    await _startTrack(chosen);
  }

  /// Clears all upcoming tracks while keeping the currently playing track.
  void clearUpNext() {
    _upNext.clear();
    _unshuffledContextBackup.clear();
    _emit();
  }

  Future<void> togglePlayPause() async {
    if (_currentTrack == null) {
      return;
    }
    if (_isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() async {
    if (_currentTrack == null) {
      return;
    }
    _isPlaying = true;
    _emit();
    await _backend.play();
  }

  Future<void> pause() async {
    _isPlaying = false;
    _emit();
    await _backend.pause();
  }

  Future<void> seek(Duration position) async {
    _position = position;
    _emit();
    await _backend.seek(position);
  }

  Future<void> skipNext() async {
    if (_upNext.isNotEmpty) {
      if (_currentTrack != null) {
        _pushHistory(_currentTrack!);
      }
      final TrackSummary next = _upNext.removeAt(0);
      await _startTrack(next);
      return;
    }

    if (_repeatMode == PlayerRepeatMode.all && _contextOrigin.isNotEmpty) {
      await playContext(_contextOrigin, startIndex: 0);
      return;
    }

    // End of queue: pause at start cleanly.
    await _backend.pause();
    await _backend.seek(Duration.zero);
    _isPlaying = false;
    _position = Duration.zero;
    _emit();
  }

  Future<void> skipPrevious() async {
    if (_currentTrack == null) {
      return;
    }
    if (_position > const Duration(seconds: 3) || _history.isEmpty) {
      await seek(Duration.zero);
      if (!_isPlaying) {
        await play();
      }
      return;
    }
    final TrackSummary prev = _history.removeLast();
    _upNext.insert(0, _currentTrack!);
    await _startTrack(prev);
  }

  void toggleShuffle() {
    _shuffleEnabled = !_shuffleEnabled;
    if (_shuffleEnabled) {
      _unshuffledContextBackup = List<TrackSummary>.from(_upNext);
      _upNext.shuffle(_random);
    } else if (_unshuffledContextBackup.isNotEmpty) {
      final Set<int> remainingIds =
          _upNext.map((TrackSummary t) => t.trackId).toSet();
      final List<TrackSummary> restored = _unshuffledContextBackup
          .where((TrackSummary t) => remainingIds.contains(t.trackId))
          .toList();
      final Set<int> restoredIds =
          restored.map((TrackSummary t) => t.trackId).toSet();
      for (final TrackSummary extra in _upNext) {
        if (!restoredIds.contains(extra.trackId)) {
          restored.add(extra);
        }
      }
      _upNext
        ..clear()
        ..addAll(restored);
    }
    _emit();
  }

  void cycleRepeatMode() {
    _repeatMode = switch (_repeatMode) {
      PlayerRepeatMode.off => PlayerRepeatMode.all,
      PlayerRepeatMode.all => PlayerRepeatMode.one,
      PlayerRepeatMode.one => PlayerRepeatMode.off,
    };
    _emit();
  }

  Future<void> _handleTrackCompleted() async {
    if (_disposed || _currentTrack == null) {
      return;
    }
    if (_repeatMode == PlayerRepeatMode.one) {
      await _backend.seek(Duration.zero);
      await _backend.play();
      return;
    }
    await skipNext();
  }

  Future<void> _startTrack(TrackSummary track) async {
    final int seq = ++_loadSeq;
    _currentTrack = track;
    _position = Duration.zero;
    _duration = Duration(
      seconds: track.durationSeconds > 0 ? track.durationSeconds : 30,
    );
    _isPlaying = true;
    _sourceMode = PlaybackSourceMode.preview;
    _emit();

    // Prefetch upcoming track metadata/artwork in background.
    if (_upNext.isNotEmpty) {
      repository.prefetchTrackBundle(_upNext.first);
    }

    // Fetch a fresh official public 30s preview URL on demand (never cache signed URLs).
    String? previewUrl;
    try {
      final resp = await repository.api.fetchTrack(track.trackId);
      final Object? rawPreview = resp.json?['preview'];
      if (rawPreview is String && rawPreview.startsWith('http')) {
        previewUrl = rawPreview;
      }
    } catch (_) {
      previewUrl = null;
    }

    if (_disposed || seq != _loadSeq) {
      return;
    }

    if (previewUrl != null) {
      try {
        final Duration? loadedDur = await _backend.loadUrl(previewUrl);
        if (_disposed || seq != _loadSeq) {
          return;
        }
        _sourceMode = PlaybackSourceMode.preview;
        if (loadedDur != null && loadedDur > Duration.zero) {
          _duration = loadedDur;
        }
        _emit();
        await _backend.play();
        return;
      } catch (_) {
        // Fall through cleanly to simulated playback if audio stream cannot play.
      }
    }

    if (_disposed || seq != _loadSeq) {
      return;
    }
    _sourceMode = PlaybackSourceMode.simulated;
    final Duration simDur = Duration(
      seconds: track.durationSeconds > 0 ? track.durationSeconds : 30,
    );
    _duration = simDur;
    await _backend.loadSimulated(simDur);
    if (_disposed || seq != _loadSeq) {
      return;
    }
    _emit();
    await _backend.play();
  }

  void _pushHistory(TrackSummary track) {
    _history.add(track);
    if (_history.length > 50) {
      _history.removeAt(0);
    }
  }

  void _emit() {
    if (!_stateController.isClosed) {
      _stateController.add(state);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    await _posSub.cancel();
    await _durSub.cancel();
    await _playingSub.cancel();
    await _completedSub.cancel();
    await _backend.dispose();
    await _stateController.close();
  }
}
