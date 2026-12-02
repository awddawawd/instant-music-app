import 'dart:async';

import 'package:just_audio/just_audio.dart';

/// Abstraction over audio playback so the app can play official public 30s
/// preview streams on mobile via [JustAudioOutputBackend] and fall back to
/// [SimulatedAudioBackend] offline or in headless unit tests.
abstract class AudioOutputBackend {
  Stream<Duration> get positionStream;
  Stream<Duration?> get durationStream;
  Stream<bool> get playingStream;
  Stream<void> get completedStream;

  Future<Duration?> loadUrl(String url);
  Future<void> loadSimulated(Duration duration);
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();
  Future<void> dispose();
}

/// Real mobile audio backend using `just_audio` for official public previews,
/// with automatic fallback to simulated timer playback when offline or when a
/// track has no public preview clip.
class HybridAudioOutputBackend implements AudioOutputBackend {
  HybridAudioOutputBackend() {
    _realPosSub = _player.positionStream.listen((Duration pos) {
      if (!_usingSimulated && !_posController.isClosed) {
        _posController.add(pos);
      }
    });
    _realDurSub = _player.durationStream.listen((Duration? dur) {
      if (!_usingSimulated && !_durController.isClosed) {
        _durController.add(dur);
      }
    });
    _realPlayingSub = _player.playingStream.listen((bool playing) {
      if (!_usingSimulated && !_playingController.isClosed) {
        _playingController.add(playing);
      }
    });
    _realStateSub = _player.playerStateStream.listen((PlayerState state) {
      if (!_usingSimulated &&
          state.processingState == ProcessingState.completed &&
          !_completedController.isClosed) {
        _completedController.add(null);
      }
    });
  }

  final AudioPlayer _player = AudioPlayer();
  final SimulatedAudioBackend _sim = SimulatedAudioBackend();

  final StreamController<Duration> _posController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durController =
      StreamController<Duration?>.broadcast();
  final StreamController<bool> _playingController =
      StreamController<bool>.broadcast();
  final StreamController<void> _completedController =
      StreamController<void>.broadcast();

  late final StreamSubscription<Duration> _realPosSub;
  late final StreamSubscription<Duration?> _realDurSub;
  late final StreamSubscription<bool> _realPlayingSub;
  late final StreamSubscription<PlayerState> _realStateSub;

  StreamSubscription<Duration>? _simPosSub;
  StreamSubscription<Duration?>? _simDurSub;
  StreamSubscription<bool>? _simPlayingSub;
  StreamSubscription<void>? _simCompletedSub;

  bool _usingSimulated = false;

  void _ensureSimWired() {
    if (_simPosSub != null) {
      return;
    }
    _simPosSub = _sim.positionStream.listen((Duration pos) {
      if (_usingSimulated && !_posController.isClosed) {
        _posController.add(pos);
      }
    });
    _simDurSub = _sim.durationStream.listen((Duration? dur) {
      if (_usingSimulated && !_durController.isClosed) {
        _durController.add(dur);
      }
    });
    _simPlayingSub = _sim.playingStream.listen((bool playing) {
      if (_usingSimulated && !_playingController.isClosed) {
        _playingController.add(playing);
      }
    });
    _simCompletedSub = _sim.completedStream.listen((_) {
      if (_usingSimulated && !_completedController.isClosed) {
        _completedController.add(null);
      }
    });
  }

  @override
  Stream<Duration> get positionStream => _posController.stream;

  @override
  Stream<Duration?> get durationStream => _durController.stream;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  Future<Duration?> loadUrl(String url) async {
    await _sim.stop();
    _usingSimulated = false;
    return _player.setUrl(url);
  }

  @override
  Future<void> loadSimulated(Duration duration) async {
    _ensureSimWired();
    _usingSimulated = true;
    await _player.stop();
    await _sim.loadSimulated(duration);
  }

  @override
  Future<void> play() async {
    if (_usingSimulated) {
      await _sim.play();
    } else {
      await _player.play();
    }
  }

  @override
  Future<void> pause() async {
    if (_usingSimulated) {
      await _sim.pause();
    } else {
      await _player.pause();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    if (_usingSimulated) {
      await _sim.seek(position);
    } else {
      await _player.seek(position);
    }
  }

  @override
  Future<void> stop() async {
    await _sim.stop();
    await _player.stop();
  }

  @override
  Future<void> dispose() async {
    await _realPosSub.cancel();
    await _realDurSub.cancel();
    await _realPlayingSub.cancel();
    await _realStateSub.cancel();
    await _simPosSub?.cancel();
    await _simDurSub?.cancel();
    await _simPlayingSub?.cancel();
    await _simCompletedSub?.cancel();
    await _sim.dispose();
    await _player.dispose();
    await _posController.close();
    await _durController.close();
    await _playingController.close();
    await _completedController.close();
  }
}

/// Pure Dart timer-based playback simulator (for offline fallback & tests).
class SimulatedAudioBackend implements AudioOutputBackend {
  SimulatedAudioBackend({this.tickInterval = const Duration(milliseconds: 250)});

  final Duration tickInterval;

  final StreamController<Duration> _posController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durController =
      StreamController<Duration?>.broadcast();
  final StreamController<bool> _playingController =
      StreamController<bool>.broadcast();
  final StreamController<void> _completedController =
      StreamController<void>.broadcast();

  Duration _position = Duration.zero;
  Duration _duration = const Duration(seconds: 30);
  bool _playing = false;
  Timer? _timer;

  @override
  Stream<Duration> get positionStream => _posController.stream;

  @override
  Stream<Duration?> get durationStream => _durController.stream;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  Stream<void> get completedStream => _completedController.stream;

  @override
  Future<Duration?> loadUrl(String url) async {
    await loadSimulated(const Duration(seconds: 30));
    return _duration;
  }

  @override
  Future<void> loadSimulated(Duration duration) async {
    _timer?.cancel();
    _position = Duration.zero;
    _duration = duration > Duration.zero ? duration : const Duration(seconds: 30);
    _playing = false;
    if (!_durController.isClosed) {
      _durController.add(_duration);
    }
    if (!_posController.isClosed) {
      _posController.add(_position);
    }
    if (!_playingController.isClosed) {
      _playingController.add(false);
    }
  }

  @override
  Future<void> play() async {
    if (_playing) {
      return;
    }
    _playing = true;
    if (!_playingController.isClosed) {
      _playingController.add(true);
    }
    _timer?.cancel();
    _timer = Timer.periodic(tickInterval, (Timer t) {
      _position += tickInterval;
      if (_position >= _duration) {
        _position = _duration;
        _playing = false;
        t.cancel();
        if (!_posController.isClosed) {
          _posController.add(_position);
        }
        if (!_playingController.isClosed) {
          _playingController.add(false);
        }
        if (!_completedController.isClosed) {
          _completedController.add(null);
        }
      } else if (!_posController.isClosed) {
        _posController.add(_position);
      }
    });
  }

  @override
  Future<void> pause() async {
    _timer?.cancel();
    _playing = false;
    if (!_playingController.isClosed) {
      _playingController.add(false);
    }
  }

  @override
  Future<void> seek(Duration position) async {
    final int clampedMs = position.inMilliseconds.clamp(0, _duration.inMilliseconds);
    _position = Duration(milliseconds: clampedMs);
    if (!_posController.isClosed) {
      _posController.add(_position);
    }
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _playing = false;
    _position = Duration.zero;
    if (!_playingController.isClosed) {
      _playingController.add(false);
    }
    if (!_posController.isClosed) {
      _posController.add(Duration.zero);
    }
  }

  @override
  Future<void> dispose() async {
    _timer?.cancel();
    await _posController.close();
    await _durController.close();
    await _playingController.close();
    await _completedController.close();
  }
}
