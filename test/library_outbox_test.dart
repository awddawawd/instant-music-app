import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:instant_music_app/core/cache/local_cache_store.dart';
import 'package:instant_music_app/core/sync/library_outbox.dart';
import 'package:instant_music_app/core/sync/rate_limiter.dart';
import 'package:instant_music_app/data/models/music_models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeLibraryRemote implements LibrarySyncRemote {
  final List<String> calls = <String>[];
  SyncMutationException? nextError;

  @override
  Future<void> setFavorite(int trackId, {required bool isFavorite}) async {
    calls.add('fav:$trackId:$isFavorite');
    final SyncMutationException? err = nextError;
    if (err != null) {
      nextError = null;
      throw err;
    }
  }

  @override
  Future<void> createPlaylist(String playlistId, String name) async {
    calls.add('pl_create:$playlistId:$name');
    final SyncMutationException? err = nextError;
    if (err != null) {
      nextError = null;
      throw err;
    }
  }

  @override
  Future<void> setPlaylistTrack(
    String playlistId,
    int trackId, {
    required bool present,
  }) async {
    calls.add('pl_track:$playlistId:$trackId:$present');
    final SyncMutationException? err = nextError;
    if (err != null) {
      nextError = null;
      throw err;
    }
  }
}

TrackSummary _sampleTrack(int id) => TrackSummary(
      trackId: id,
      title: 'Track $id',
      artistId: 50 + id,
      artistName: 'Artist $id',
      albumId: 100 + id,
      albumTitle: 'Album $id',
      durationSeconds: 200,
      coverMediumUrl: '',
      coverXlUrl: '',
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('LibraryOutboxStore (Optimistic UI + Persistent Outbox)', () {
    test('coalesces opposite favorite toggles offline with zero remote calls',
        () async {
      final LocalCacheStore cache =
          await LocalCacheStore.open(dbPath: inMemoryDatabasePath);
      final _FakeLibraryRemote remote = _FakeLibraryRemote();
      final LibraryOutboxStore store = LibraryOutboxStore(
        database: cache.database,
        remote: remote,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
        autoFlush: false,
      );
      await store.init();
      addTearDown(() async {
        await store.dispose();
        await cache.close();
      });

      final TrackSummary track = _sampleTrack(1);

      // Optimistic favorite -> instant L1 update + 1 pending outbox entry.
      await store.toggleFavorite(track);
      expect(store.isFavoriteSync(1), isTrue);
      expect(store.outboxStats.pendingCount, 1);

      // Immediately unfavorite while still offline -> cancels out pending op!
      await store.toggleFavorite(track);
      expect(store.isFavoriteSync(1), isFalse);
      expect(store.outboxStats.pendingCount, 0);
      expect(store.outboxStats.coalescedCount, 1);

      await store.flush();
      expect(remote.calls, isEmpty);
    });

    test('keeps optimistic UI on transient failure and succeeds on retry',
        () async {
      DateTime now = DateTime(2026, 12, 2, 12, 0);
      final LocalCacheStore cache = await LocalCacheStore.open(
        dbPath: inMemoryDatabasePath,
        clock: () => now,
      );
      final _FakeLibraryRemote remote = _FakeLibraryRemote()
        ..nextError = const SyncMutationException(
          'Network offline',
          permanent: false,
        );
      final LibraryOutboxStore store = LibraryOutboxStore(
        database: cache.database,
        remote: remote,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
        clock: () => now,
        autoFlush: false,
      );
      await store.init();
      addTearDown(() async {
        await store.dispose();
        await cache.close();
      });

      await store.toggleFavorite(_sampleTrack(2));
      expect(store.isFavoriteSync(2), isTrue);

      // First flush hits transient error -> UI stays favorited, item remains pending.
      await store.flush();
      expect(store.isFavoriteSync(2), isTrue);
      expect(store.outboxStats.pendingCount, 1);
      expect(store.outboxStats.rolledBackCount, 0);

      // Advance clock past exponential backoff (2s for attempt 1) and retry.
      now = now.add(const Duration(seconds: 3));
      await store.flush();
      expect(store.isFavoriteSync(2), isTrue);
      expect(store.outboxStats.pendingCount, 0);
      expect(store.outboxStats.syncedCount, 1);
      expect(remote.calls, <String>['fav:2:true', 'fav:2:true']);
    });

    test('rolls back local state and emits event on permanent server rejection',
        () async {
      final LocalCacheStore cache =
          await LocalCacheStore.open(dbPath: inMemoryDatabasePath);
      final _FakeLibraryRemote remote = _FakeLibraryRemote()
        ..nextError = const SyncMutationException(
          '403 Forbidden',
          permanent: true,
        );
      final LibraryOutboxStore store = LibraryOutboxStore(
        database: cache.database,
        remote: remote,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
        autoFlush: false,
      );
      await store.init();
      addTearDown(() async {
        await store.dispose();
        await cache.close();
      });

      final List<MutationRollbackEvent> rollbacks = <MutationRollbackEvent>[];
      final StreamSubscription<MutationRollbackEvent> sub =
          store.rollbackEvents.listen(rollbacks.add);
      addTearDown(sub.cancel);

      await store.toggleFavorite(_sampleTrack(3));
      expect(store.isFavoriteSync(3), isTrue);

      await store.flush();
      expect(store.isFavoriteSync(3), isFalse);
      expect(store.outboxStats.pendingCount, 0);
      expect(store.outboxStats.rolledBackCount, 1);
      expect(rollbacks, hasLength(1));
      expect(rollbacks.first.reason, '403 Forbidden');
    });

    test('persists playlists, tracks, and pending outbox across re-hydration',
        () async {
      final LocalCacheStore cache =
          await LocalCacheStore.open(dbPath: inMemoryDatabasePath);
      final _FakeLibraryRemote remote = _FakeLibraryRemote();
      final LibraryOutboxStore store1 = LibraryOutboxStore(
        database: cache.database,
        remote: remote,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
        autoFlush: false,
      );
      await store1.init();

      final UserPlaylist pl = await store1.createPlaylist('Road Trip');
      await store1.addTrackToPlaylist(pl.playlistId, _sampleTrack(10));
      await store1.addTrackToPlaylist(pl.playlistId, _sampleTrack(11));
      expect(store1.playlistTracksSync(pl.playlistId).length, 2);
      expect(store1.outboxStats.pendingCount, 3);
      await store1.dispose();

      // Simulate app restart by hydrating a fresh store over the same SQLite DB.
      final LibraryOutboxStore store2 = LibraryOutboxStore(
        database: cache.database,
        remote: remote,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
        autoFlush: false,
      );
      await store2.init();
      addTearDown(() async {
        await store2.dispose();
        await cache.close();
      });

      expect(store2.playlistsSync.single.name, 'Road Trip');
      expect(store2.playlistTracksSync(pl.playlistId).length, 2);
      expect(store2.outboxStats.pendingCount, 3);

      // Flush drains all 3 persisted operations in FIFO order.
      await store2.flush();
      expect(store2.outboxStats.pendingCount, 0);
      expect(store2.outboxStats.syncedCount, 3);
      expect(remote.calls, <String>[
        'pl_create:${pl.playlistId}:Road Trip',
        'pl_track:${pl.playlistId}:10:true',
        'pl_track:${pl.playlistId}:11:true',
      ]);
    });
  });
}
