import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../../data/models/music_models.dart';
import 'rate_limiter.dart';

/// Thrown by a [LibrarySyncRemote] when syncing an outbox mutation fails.
///
/// - [permanent] == `false`: transient failure (offline, timeout, 429, 5xx).
///   Optimistic UI stays intact and retries with exponential backoff.
/// - [permanent] == `true`: server rejected the mutation (400/401/403/404).
///   Local state rolls back cleanly and emits a [MutationRollbackEvent].
class SyncMutationException implements Exception {
  const SyncMutationException(this.message, {required this.permanent});

  final String message;
  final bool permanent;

  @override
  String toString() =>
      'SyncMutationException(permanent: $permanent, message: $message)';
}

/// Pluggable backend adapter for syncing user library mutations
/// (e.g., Spotify Web API, your own backend, or local-only mode).
abstract class LibrarySyncRemote {
  Future<void> setFavorite(int trackId, {required bool isFavorite});

  Future<void> createPlaylist(String playlistId, String name);

  Future<void> setPlaylistTrack(
    String playlistId,
    int trackId, {
    required bool present,
  });
}

/// Default local-only adapter that immediately acknowledges mutations.
/// Swap in an authenticated API adapter whenever you connect a remote account.
class LocalOnlyLibraryRemote implements LibrarySyncRemote {
  const LocalOnlyLibraryRemote();

  @override
  Future<void> setFavorite(int trackId, {required bool isFavorite}) async {}

  @override
  Future<void> createPlaylist(String playlistId, String name) async {}

  @override
  Future<void> setPlaylistTrack(
    String playlistId,
    int trackId, {
    required bool present,
  }) async {}
}

class OutboxStats {
  const OutboxStats({
    required this.pendingCount,
    required this.inFlightCount,
    required this.syncedCount,
    required this.coalescedCount,
    required this.rolledBackCount,
  });

  final int pendingCount;
  final int inFlightCount;
  final int syncedCount;
  final int coalescedCount;
  final int rolledBackCount;
}

class MutationRollbackEvent {
  const MutationRollbackEvent({
    required this.opType,
    required this.dedupeKey,
    required this.reason,
  });

  final String opType;
  final String dedupeKey;
  final String reason;
}

/// Local-first optimistic Favorites & Playlist store with a persistent SQLite
/// mutation outbox queue, opposite-op coalescing, exponential-backoff retries,
/// and automatic rollback on permanent server rejection.
class LibraryOutboxStore {
  LibraryOutboxStore({
    required Database database,
    LibrarySyncRemote? remote,
    TokenBucketRateLimiter? rateLimiter,
    DateTime Function()? clock,
    this.autoFlush = true,
  })  : _db = database,
        _remote = remote ?? const LocalOnlyLibraryRemote(),
        _rateLimiter = rateLimiter ??
            TokenBucketRateLimiter(capacity: 6, refillPerSecond: 4.0),
        _clock = clock ?? DateTime.now;

  static const String _opFavAdd = 'favorite_add';
  static const String _opFavRemove = 'favorite_remove';
  static const String _opPlaylistCreate = 'playlist_create';
  static const String _opPlaylistAdd = 'playlist_add';
  static const String _opPlaylistRemove = 'playlist_remove';

  final Database _db;
  final LibrarySyncRemote _remote;
  final TokenBucketRateLimiter _rateLimiter;
  final DateTime Function() _clock;
  final bool autoFlush;

  // L1 synchronous mirrors for 0 ms UI rendering.
  final Map<int, TrackSummary> _favorites = <int, TrackSummary>{};
  final Map<String, UserPlaylist> _playlists = <String, UserPlaylist>{};
  final Map<String, List<TrackSummary>> _playlistTracks =
      <String, List<TrackSummary>>{};

  final StreamController<Set<int>> _favIdsController =
      StreamController<Set<int>>.broadcast();
  final StreamController<List<TrackSummary>> _favoritesController =
      StreamController<List<TrackSummary>>.broadcast();
  final StreamController<List<UserPlaylist>> _playlistsController =
      StreamController<List<UserPlaylist>>.broadcast();
  final Map<String, StreamController<List<TrackSummary>>>
      _playlistTrackControllers =
      <String, StreamController<List<TrackSummary>>>{};
  final StreamController<OutboxStats> _statsController =
      StreamController<OutboxStats>.broadcast();
  final StreamController<MutationRollbackEvent> _rollbackController =
      StreamController<MutationRollbackEvent>.broadcast();

  int _pendingCount = 0;
  int _inFlightCount = 0;
  int _syncedCount = 0;
  int _coalescedCount = 0;
  int _rolledBackCount = 0;
  bool _flushing = false;
  bool _disposed = false;
  Timer? _retryTimer;

  /// Hydrates L1 memory from SQLite on app launch so first frames are instant.
  Future<void> init() async {
    await _reloadFromDb();
    if (autoFlush && _pendingCount > 0) {
      unawaited(flush());
    }
  }

  // --- Synchronous L1 accessors (0 ms) ---

  bool isFavoriteSync(int trackId) => _favorites.containsKey(trackId);

  Set<int> get favoriteIdsSync => Set<int>.unmodifiable(_favorites.keys);

  List<TrackSummary> get favoritesSync =>
      List<TrackSummary>.unmodifiable(_favorites.values);

  List<UserPlaylist> get playlistsSync =>
      List<UserPlaylist>.unmodifiable(_playlists.values);

  List<TrackSummary> playlistTracksSync(String playlistId) =>
      List<TrackSummary>.unmodifiable(
        _playlistTracks[playlistId] ?? const <TrackSummary>[],
      );

  OutboxStats get outboxStats => OutboxStats(
        pendingCount: _pendingCount,
        inFlightCount: _inFlightCount,
        syncedCount: _syncedCount,
        coalescedCount: _coalescedCount,
        rolledBackCount: _rolledBackCount,
      );

  // --- Reactive UI streams ---

  Stream<Set<int>> watchFavoriteIds() => _favIdsController.stream;

  Stream<List<TrackSummary>> watchFavorites() => _favoritesController.stream;

  Stream<List<UserPlaylist>> watchPlaylists() => _playlistsController.stream;

  Stream<List<TrackSummary>> watchPlaylistTracks(String playlistId) {
    return _playlistTrackControllers
        .putIfAbsent(
          playlistId,
          () => StreamController<List<TrackSummary>>.broadcast(),
        )
        .stream;
  }

  Stream<OutboxStats> watchOutboxStats() => _statsController.stream;

  Stream<MutationRollbackEvent> get rollbackEvents =>
      _rollbackController.stream;

  // --- Optimistic Mutations (0 ms UI update -> atomic SQLite + outbox -> background flush) ---

  /// Toggles favorite status optimistically.
  ///
  /// If a previous toggle is still pending in the outbox and this reverses it
  /// back to the server's last known state, both cancel out with 0 network calls.
  Future<bool> toggleFavorite(TrackSummary track) async {
    final bool wasFavorite = _favorites.containsKey(track.trackId);
    final bool targetFavorite = !wasFavorite;
    final TrackSummary? previousTrack = _favorites[track.trackId];

    // 1. Apply optimistically in L1 memory right away (0 ms UI update).
    if (targetFavorite) {
      _favorites[track.trackId] = track;
    } else {
      _favorites.remove(track.trackId);
    }
    _emitFavorites();

    final String dedupeKey = 'fav:${track.trackId}';
    final int nowMs = _clock().millisecondsSinceEpoch;

    // 2. Commit local table + coalesced outbox entry in one atomic transaction.
    await _db.transaction((Transaction txn) async {
      if (targetFavorite) {
        await txn.insert(
          'favorites',
          <String, Object?>{
            'track_id': track.trackId,
            'track_json': jsonEncode(track.toJson()),
            'updated_at': nowMs,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } else {
        await txn.delete(
          'favorites',
          where: 'track_id = ?',
          whereArgs: <Object?>[track.trackId],
        );
      }

      await _upsertCoalescedOutbox(
        txn: txn,
        dedupeKey: dedupeKey,
        opType: targetFavorite ? _opFavAdd : _opFavRemove,
        payload: <String, dynamic>{
          'trackId': track.trackId,
          'isFavorite': targetFavorite,
        },
        initialRollback: <String, dynamic>{
          'wasFavorite': wasFavorite,
          if (previousTrack != null) 'track': previousTrack.toJson(),
        },
        cancelsOriginal: (Map<String, dynamic> originalRollback) =>
            (originalRollback['wasFavorite'] as bool?) == targetFavorite,
        nowMs: nowMs,
      );
    });

    await _refreshPendingCount();
    if (autoFlush) {
      unawaited(flush());
    }
    return targetFavorite;
  }

  /// Creates a playlist optimistically (0 ms) and queues server creation.
  Future<UserPlaylist> createPlaylist(String name) async {
    final String trimmed = name.trim();
    final DateTime now = _clock();
    final String playlistId = 'pl_${now.microsecondsSinceEpoch}';
    final UserPlaylist playlist = UserPlaylist(
      playlistId: playlistId,
      name: trimmed.isEmpty ? 'Untitled Playlist' : trimmed,
      trackCount: 0,
      updatedAt: now,
    );

    // 1. Optimistic L1 update.
    _playlists[playlistId] = playlist;
    _playlistTracks[playlistId] = <TrackSummary>[];
    _emitPlaylists();

    final int nowMs = now.millisecondsSinceEpoch;
    await _db.transaction((Transaction txn) async {
      await txn.insert(
        'playlists',
        <String, Object?>{
          'playlist_id': playlist.playlistId,
          'name': playlist.name,
          'updated_at': nowMs,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'mutation_outbox',
        <String, Object?>{
          'dedupe_key': 'pl_create:$playlistId',
          'op_type': _opPlaylistCreate,
          'payload_json': jsonEncode(<String, dynamic>{
            'playlistId': playlist.playlistId,
            'name': playlist.name,
          }),
          'rollback_json': jsonEncode(<String, dynamic>{
            'playlistId': playlist.playlistId,
          }),
          'attempts': 0,
          'next_retry_at': nowMs,
          'created_at': nowMs,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });

    await _refreshPendingCount();
    if (autoFlush) {
      unawaited(flush());
    }
    return playlist;
  }

  /// Adds a track to [playlistId] optimistically and queues outbox sync.
  Future<void> addTrackToPlaylist(String playlistId, TrackSummary track) async {
    final List<TrackSummary> list =
        List<TrackSummary>.from(_playlistTracks[playlistId] ?? const <TrackSummary>[]);
    final bool alreadyPresent = list.any((TrackSummary t) => t.trackId == track.trackId);
    if (alreadyPresent) {
      return;
    }

    final int position = list.length;
    list.add(track);
    _playlistTracks[playlistId] = list;
    _updatePlaylistMetaCount(playlistId);
    _emitPlaylistTracks(playlistId);
    _emitPlaylists();

    final String dedupeKey = 'pl:$playlistId:${track.trackId}';
    final int nowMs = _clock().millisecondsSinceEpoch;

    await _db.transaction((Transaction txn) async {
      await txn.insert(
        'playlist_tracks',
        <String, Object?>{
          'playlist_id': playlistId,
          'track_id': track.trackId,
          'track_json': jsonEncode(track.toJson()),
          'position': position,
          'added_at': nowMs,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.update(
        'playlists',
        <String, Object?>{'updated_at': nowMs},
        where: 'playlist_id = ?',
        whereArgs: <Object?>[playlistId],
      );

      await _upsertCoalescedOutbox(
        txn: txn,
        dedupeKey: dedupeKey,
        opType: _opPlaylistAdd,
        payload: <String, dynamic>{
          'playlistId': playlistId,
          'trackId': track.trackId,
          'present': true,
        },
        initialRollback: <String, dynamic>{
          'playlistId': playlistId,
          'trackId': track.trackId,
          'wasPresent': false,
        },
        cancelsOriginal: (Map<String, dynamic> originalRollback) =>
            (originalRollback['wasPresent'] as bool?) == true,
        nowMs: nowMs,
      );
    });

    await _refreshPendingCount();
    if (autoFlush) {
      unawaited(flush());
    }
  }

  /// Removes a track from [playlistId] optimistically and queues outbox sync.
  Future<void> removeTrackFromPlaylist(String playlistId, int trackId) async {
    final List<TrackSummary> list =
        List<TrackSummary>.from(_playlistTracks[playlistId] ?? const <TrackSummary>[]);
    final int idx = list.indexWhere((TrackSummary t) => t.trackId == trackId);
    if (idx == -1) {
      return;
    }
    final TrackSummary removed = list.removeAt(idx);
    _playlistTracks[playlistId] = list;
    _updatePlaylistMetaCount(playlistId);
    _emitPlaylistTracks(playlistId);
    _emitPlaylists();

    final String dedupeKey = 'pl:$playlistId:$trackId';
    final int nowMs = _clock().millisecondsSinceEpoch;

    await _db.transaction((Transaction txn) async {
      await txn.delete(
        'playlist_tracks',
        where: 'playlist_id = ? AND track_id = ?',
        whereArgs: <Object?>[playlistId, trackId],
      );
      await txn.update(
        'playlists',
        <String, Object?>{'updated_at': nowMs},
        where: 'playlist_id = ?',
        whereArgs: <Object?>[playlistId],
      );

      await _upsertCoalescedOutbox(
        txn: txn,
        dedupeKey: dedupeKey,
        opType: _opPlaylistRemove,
        payload: <String, dynamic>{
          'playlistId': playlistId,
          'trackId': trackId,
          'present': false,
        },
        initialRollback: <String, dynamic>{
          'playlistId': playlistId,
          'trackId': trackId,
          'wasPresent': true,
          'position': idx,
          'track': removed.toJson(),
        },
        cancelsOriginal: (Map<String, dynamic> originalRollback) =>
            (originalRollback['wasPresent'] as bool?) == false,
        nowMs: nowMs,
      );
    });

    await _refreshPendingCount();
    if (autoFlush) {
      unawaited(flush());
    }
  }

  // --- Background Outbox Processor ---

  /// Flushes all due outbox mutations in FIFO order.
  ///
  /// Safe to call repeatedly (e.g., after mutations, on app foreground resume,
  /// or when connectivity returns); concurrent calls coalesce cleanly.
  Future<void> flush() async {
    if (_flushing || _disposed || !_db.isOpen) {
      return;
    }
    _flushing = true;
    _retryTimer?.cancel();
    _retryTimer = null;

    try {
      while (!_disposed && _db.isOpen) {
        final int nowMs = _clock().millisecondsSinceEpoch;
        final List<Map<String, Object?>> rows = await _db.query(
          'mutation_outbox',
          where: 'next_retry_at <= ?',
          whereArgs: <Object?>[nowMs],
          orderBy: 'id ASC',
          limit: 1,
        );

        if (rows.isEmpty) {
          await _scheduleNextRetryIfAny();
          break;
        }

        final Map<String, Object?> row = rows.first;
        final int id = (row['id']! as num).toInt();
        final String dedupeKey = row['dedupe_key']! as String;
        final String opType = row['op_type']! as String;
        final String payloadRaw = row['payload_json']! as String;
        final String rollbackRaw = row['rollback_json']! as String;
        final int attempts = (row['attempts']! as num).toInt();
        final int createdAt = (row['created_at']! as num).toInt();

        final Map<String, dynamic> payload =
            jsonDecode(payloadRaw) as Map<String, dynamic>;

        _inFlightCount = 1;
        _emitStats();

        try {
          await _rateLimiter.acquire();
          await _executeRemote(opType, payload);

          // Delete only if the row was NOT superseded by a newer optimistic edit while in-flight.
          await _db.delete(
            'mutation_outbox',
            where: 'id = ? AND op_type = ? AND created_at = ?',
            whereArgs: <Object?>[id, opType, createdAt],
          );
          _syncedCount++;
        } on SyncMutationException catch (e) {
          if (e.permanent) {
            await _rollbackMutation(
              id: id,
              dedupeKey: dedupeKey,
              opType: opType,
              createdAt: createdAt,
              rollback: jsonDecode(rollbackRaw) as Map<String, dynamic>,
              reason: e.message,
            );
          } else {
            await _recordTransientFailure(
              id: id,
              attempts: attempts + 1,
              error: e.message,
            );
          }
        } catch (e) {
          await _recordTransientFailure(
            id: id,
            attempts: attempts + 1,
            error: e.toString(),
          );
        } finally {
          _inFlightCount = 0;
          await _refreshPendingCount();
        }
      }
    } finally {
      _flushing = false;
      _emitStats();
    }
  }

  Future<void> _executeRemote(String opType, Map<String, dynamic> payload) {
    switch (opType) {
      case _opFavAdd:
        return _remote.setFavorite(
          (payload['trackId'] as num).toInt(),
          isFavorite: true,
        );
      case _opFavRemove:
        return _remote.setFavorite(
          (payload['trackId'] as num).toInt(),
          isFavorite: false,
        );
      case _opPlaylistCreate:
        return _remote.createPlaylist(
          payload['playlistId'] as String,
          payload['name'] as String,
        );
      case _opPlaylistAdd:
        return _remote.setPlaylistTrack(
          payload['playlistId'] as String,
          (payload['trackId'] as num).toInt(),
          present: true,
        );
      case _opPlaylistRemove:
        return _remote.setPlaylistTrack(
          payload['playlistId'] as String,
          (payload['trackId'] as num).toInt(),
          present: false,
        );
      default:
        throw SyncMutationException(
          'Unknown outbox op: $opType',
          permanent: true,
        );
    }
  }

  Future<void> _upsertCoalescedOutbox({
    required Transaction txn,
    required String dedupeKey,
    required String opType,
    required Map<String, dynamic> payload,
    required Map<String, dynamic> initialRollback,
    required bool Function(Map<String, dynamic> originalRollback)
        cancelsOriginal,
    required int nowMs,
  }) async {
    final List<Map<String, Object?>> existingRows = await txn.query(
      'mutation_outbox',
      where: 'dedupe_key = ?',
      whereArgs: <Object?>[dedupeKey],
      limit: 1,
    );

    if (existingRows.isNotEmpty) {
      final Map<String, dynamic> originalRollback =
          jsonDecode(existingRows.first['rollback_json']! as String)
              as Map<String, dynamic>;
      if (cancelsOriginal(originalRollback)) {
        await txn.delete(
          'mutation_outbox',
          where: 'dedupe_key = ?',
          whereArgs: <Object?>[dedupeKey],
        );
        _coalescedCount++;
        return;
      }
      await txn.update(
        'mutation_outbox',
        <String, Object?>{
          'op_type': opType,
          'payload_json': jsonEncode(payload),
          'attempts': 0,
          'next_retry_at': nowMs,
          'created_at': nowMs,
          'last_error': null,
        },
        where: 'dedupe_key = ?',
        whereArgs: <Object?>[dedupeKey],
      );
      _coalescedCount++;
      return;
    }

    await txn.insert(
      'mutation_outbox',
      <String, Object?>{
        'dedupe_key': dedupeKey,
        'op_type': opType,
        'payload_json': jsonEncode(payload),
        'rollback_json': jsonEncode(initialRollback),
        'attempts': 0,
        'next_retry_at': nowMs,
        'created_at': nowMs,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _recordTransientFailure({
    required int id,
    required int attempts,
    required String error,
  }) async {
    // Exponential backoff: 2s, 4s, 8s, 16s ... capped at 300s (5 minutes).
    final int delaySeconds = math.min(300, 1 << math.min(attempts, 9));
    final int nextRetryMs = _clock()
        .add(Duration(seconds: delaySeconds))
        .millisecondsSinceEpoch;

    await _db.update(
      'mutation_outbox',
      <String, Object?>{
        'attempts': attempts,
        'next_retry_at': nextRetryMs,
        'last_error': error,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  Future<void> _rollbackMutation({
    required int id,
    required String dedupeKey,
    required String opType,
    required int createdAt,
    required Map<String, dynamic> rollback,
    required String reason,
  }) async {
    final int nowMs = _clock().millisecondsSinceEpoch;
    bool rolledBack = false;

    await _db.transaction((Transaction txn) async {
      // Only roll back if no newer optimistic edit superseded this entry.
      final int deleted = await txn.delete(
        'mutation_outbox',
        where: 'id = ? AND op_type = ? AND created_at = ?',
        whereArgs: <Object?>[id, opType, createdAt],
      );
      if (deleted == 0) {
        return;
      }
      rolledBack = true;

      if (opType == _opFavAdd || opType == _opFavRemove) {
        final bool wasFav = (rollback['wasFavorite'] as bool?) ?? false;
        final int trackId = int.parse(dedupeKey.replaceFirst('fav:', ''));
        if (wasFav && rollback['track'] is Map<String, dynamic>) {
          await txn.insert(
            'favorites',
            <String, Object?>{
              'track_id': trackId,
              'track_json': jsonEncode(rollback['track']),
              'updated_at': nowMs,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          await txn.delete(
            'favorites',
            where: 'track_id = ?',
            whereArgs: <Object?>[trackId],
          );
        }
      } else if (opType == _opPlaylistCreate) {
        final String playlistId = rollback['playlistId'] as String;
        await txn.delete(
          'playlist_tracks',
          where: 'playlist_id = ?',
          whereArgs: <Object?>[playlistId],
        );
        await txn.delete(
          'playlists',
          where: 'playlist_id = ?',
          whereArgs: <Object?>[playlistId],
        );
      } else if (opType == _opPlaylistAdd || opType == _opPlaylistRemove) {
        final String playlistId = rollback['playlistId'] as String;
        final int trackId = (rollback['trackId'] as num).toInt();
        final bool wasPresent = (rollback['wasPresent'] as bool?) ?? false;
        if (wasPresent && rollback['track'] is Map<String, dynamic>) {
          await txn.insert(
            'playlist_tracks',
            <String, Object?>{
              'playlist_id': playlistId,
              'track_id': trackId,
              'track_json': jsonEncode(rollback['track']),
              'position': (rollback['position'] as num?)?.toInt() ?? 0,
              'added_at': nowMs,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          await txn.delete(
            'playlist_tracks',
            where: 'playlist_id = ? AND track_id = ?',
            whereArgs: <Object?>[playlistId, trackId],
          );
        }
      }
    });

    if (rolledBack) {
      _rolledBackCount++;
      await _reloadFromDb();
      if (!_rollbackController.isClosed) {
        _rollbackController.add(
          MutationRollbackEvent(
            opType: opType,
            dedupeKey: dedupeKey,
            reason: reason,
          ),
        );
      }
    }
  }

  Future<void> _scheduleNextRetryIfAny() async {
    if (_disposed || !autoFlush || !_db.isOpen) {
      return;
    }
    final List<Map<String, Object?>> rows = await _db.rawQuery(
      'SELECT MIN(next_retry_at) AS next_ts FROM mutation_outbox',
    );
    final Object? nextTs = rows.first['next_ts'];
    if (nextTs == null) {
      return;
    }
    final int waitMs = math.max(
      100,
      (nextTs as num).toInt() - _clock().millisecondsSinceEpoch,
    );
    _retryTimer?.cancel();
    _retryTimer = Timer(Duration(milliseconds: waitMs), () {
      unawaited(flush());
    });
  }

  Future<void> _reloadFromDb() async {
    if (!_db.isOpen) {
      return;
    }
    final List<Map<String, Object?>> favRows =
        await _db.query('favorites', orderBy: 'updated_at DESC');
    _favorites
      ..clear()
      ..addEntries(
        favRows.map((Map<String, Object?> r) {
          final TrackSummary t = TrackSummary.fromStorageJson(
            jsonDecode(r['track_json']! as String) as Map<String, dynamic>,
          );
          return MapEntry<int, TrackSummary>(t.trackId, t);
        }),
      );

    final List<Map<String, Object?>> plRows =
        await _db.query('playlists', orderBy: 'updated_at DESC');
    final List<Map<String, Object?>> ptRows = await _db.query(
      'playlist_tracks',
      orderBy: 'position ASC, added_at ASC',
    );

    _playlistTracks.clear();
    for (final Map<String, Object?> r in ptRows) {
      final String pid = r['playlist_id']! as String;
      final TrackSummary t = TrackSummary.fromStorageJson(
        jsonDecode(r['track_json']! as String) as Map<String, dynamic>,
      );
      _playlistTracks.putIfAbsent(pid, () => <TrackSummary>[]).add(t);
    }

    _playlists.clear();
    for (final Map<String, Object?> r in plRows) {
      final String pid = r['playlist_id']! as String;
      _playlists[pid] = UserPlaylist(
        playlistId: pid,
        name: r['name']! as String,
        trackCount: _playlistTracks[pid]?.length ?? 0,
        updatedAt:
            DateTime.fromMillisecondsSinceEpoch((r['updated_at']! as num).toInt()),
      );
    }

    _emitFavorites();
    _emitPlaylists();
    for (final String pid in _playlistTrackControllers.keys) {
      _emitPlaylistTracks(pid);
    }
    await _refreshPendingCount();
  }

  Future<void> _refreshPendingCount() async {
    if (!_db.isOpen) {
      return;
    }
    final List<Map<String, Object?>> res = await _db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM mutation_outbox',
    );
    _pendingCount = (res.first['cnt']! as num).toInt();
    _emitStats();
  }

  void _updatePlaylistMetaCount(String playlistId) {
    final UserPlaylist? existing = _playlists[playlistId];
    if (existing == null) {
      return;
    }
    _playlists[playlistId] = UserPlaylist(
      playlistId: existing.playlistId,
      name: existing.name,
      trackCount: _playlistTracks[playlistId]?.length ?? 0,
      updatedAt: _clock(),
    );
  }

  void _emitFavorites() {
    if (!_favIdsController.isClosed) {
      _favIdsController.add(favoriteIdsSync);
    }
    if (!_favoritesController.isClosed) {
      _favoritesController.add(favoritesSync);
    }
  }

  void _emitPlaylists() {
    if (!_playlistsController.isClosed) {
      _playlistsController.add(playlistsSync);
    }
  }

  void _emitPlaylistTracks(String playlistId) {
    final StreamController<List<TrackSummary>>? c =
        _playlistTrackControllers[playlistId];
    if (c != null && !c.isClosed) {
      c.add(playlistTracksSync(playlistId));
    }
  }

  void _emitStats() {
    if (!_statsController.isClosed) {
      _statsController.add(outboxStats);
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _retryTimer?.cancel();
    await _favIdsController.close();
    await _favoritesController.close();
    await _playlistsController.close();
    for (final StreamController<List<TrackSummary>> c
        in _playlistTrackControllers.values) {
      await c.close();
    }
    await _statsController.close();
    await _rollbackController.close();
  }
}
