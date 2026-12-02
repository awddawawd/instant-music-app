import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:instant_music_app/core/cache/local_cache_store.dart';
import 'package:instant_music_app/core/downloads/fake_download_manager.dart';
import 'package:instant_music_app/core/network/deezer_public_client.dart';
import 'package:instant_music_app/core/player/audio_backend.dart';
import 'package:instant_music_app/core/player/playback_controller.dart';
import 'package:instant_music_app/core/sync/rate_limiter.dart';
import 'package:instant_music_app/core/sync/sync_engine.dart';
import 'package:instant_music_app/data/models/music_models.dart';
import 'package:instant_music_app/data/repositories/music_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

TrackSummary _track(int id) => TrackSummary(
      trackId: id,
      title: 'Song $id',
      artistId: 10,
      artistName: 'Artist',
      albumId: 20,
      albumTitle: 'Album',
      durationSeconds: 180,
      coverMediumUrl: '',
      coverXlUrl: '',
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('PlaybackController (Player, Controls & Queue)', () {
    test('plays context, manages queue reorder/jump/playNext, and handles transport controls',
        () async {
      final MockClient mockHttp = MockClient((http.Request req) async {
        return http.Response(
          jsonEncode(<String, dynamic>{'id': 1, 'preview': ''}),
          200,
        );
      });
      final LocalCacheStore cache =
          await LocalCacheStore.open(dbPath: inMemoryDatabasePath);
      final PrioritySyncEngine sync = PrioritySyncEngine(
        maxConcurrency: 2,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
      );
      final DeezerPublicClient api = DeezerPublicClient(httpClient: mockHttp);
      final MusicRepository repo = MusicRepository(
        cache: cache,
        sync: sync,
        api: api,
      );
      final PlaybackController player = PlaybackController(
        repository: repo,
        backend: SimulatedAudioBackend(
          tickInterval: const Duration(milliseconds: 50),
        ),
        random: math.Random(42),
      );
      addTearDown(() async {
        await player.dispose();
        await sync.dispose();
        api.close();
        await cache.close();
      });

      final List<TrackSummary> album = <TrackSummary>[
        _track(1),
        _track(2),
        _track(3),
        _track(4),
      ];

      await player.playContext(album, startIndex: 0);
      expect(player.state.currentTrack?.trackId, 1);
      expect(player.state.isPlaying, isTrue);
      expect(
        player.state.upNext.map((TrackSummary t) => t.trackId).toList(),
        <int>[2, 3, 4],
      );

      // Play next + add to queue.
      player.playNext(_track(99));
      player.addToQueue(_track(100));
      expect(
        player.state.upNext.map((TrackSummary t) => t.trackId).toList(),
        <int>[99, 2, 3, 4, 100],
      );

      // Reorder: move track 100 (index 4) to index 1.
      player.reorderUpNext(4, 1);
      expect(
        player.state.upNext.map((TrackSummary t) => t.trackId).toList(),
        <int>[99, 100, 2, 3, 4],
      );

      // Skip next -> plays 99, then skipPrevious -> back to 1.
      await player.skipNext();
      expect(player.state.currentTrack?.trackId, 99);
      await player.skipPrevious();
      expect(player.state.currentTrack?.trackId, 1);

      // Seek + pause/resume.
      await player.seek(const Duration(seconds: 12));
      expect(player.state.position, const Duration(seconds: 12));
      await player.togglePlayPause();
      expect(player.state.isPlaying, isFalse);
      await player.togglePlayPause();
      expect(player.state.isPlaying, isTrue);

      // Repeat mode cycling.
      expect(player.state.repeatMode, PlayerRepeatMode.off);
      player.cycleRepeatMode();
      expect(player.state.repeatMode, PlayerRepeatMode.all);
      player.cycleRepeatMode();
      expect(player.state.repeatMode, PlayerRepeatMode.one);
      player.cycleRepeatMode();
      expect(player.state.repeatMode, PlayerRepeatMode.off);

      // Jump directly to index 2 in Up Next.
      await player.jumpToUpNext(2);
      expect(player.state.currentTrack?.trackId, 2);

      // Clear Up Next.
      player.clearUpNext();
      expect(player.state.upNext, isEmpty);
    });
  });

  group('FakeDownloadManager (Simulated Offline Downloads)', () {
    test('downloads with concurrency cap, persists across restart, and removes cleanly',
        () async {
      final LocalCacheStore cache =
          await LocalCacheStore.open(dbPath: inMemoryDatabasePath);
      final FakeDownloadManager dl1 = FakeDownloadManager(
        database: cache.database,
        maxConcurrent: 2,
        stepInterval: const Duration(milliseconds: 10),
        stepsPerTrack: 3,
      );
      await dl1.init();

      dl1.downloadTracks(<TrackSummary>[_track(1), _track(2), _track(3)]);
      expect(dl1.statusOf(1), FakeDownloadStatus.downloading);
      expect(dl1.statusOf(2), FakeDownloadStatus.downloading);
      expect(dl1.statusOf(3), FakeDownloadStatus.queued);

      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(dl1.isDownloaded(1), isTrue);
      expect(dl1.isDownloaded(2), isTrue);
      expect(dl1.isDownloaded(3), isTrue);
      expect(dl1.totalSimulatedBytes, greaterThan(0));
      await dl1.dispose();

      // Re-hydrate fresh manager over same SQLite DB.
      final FakeDownloadManager dl2 =
          FakeDownloadManager(database: cache.database);
      await dl2.init();
      addTearDown(() async {
        await dl2.dispose();
        await cache.close();
      });

      expect(dl2.downloadedEntries, hasLength(3));
      await dl2.removeOrCancel(2);
      expect(dl2.isDownloaded(2), isFalse);
      expect(dl2.downloadedEntries, hasLength(2));

      await dl2.clearAll();
      expect(dl2.downloadedEntries, isEmpty);
    });
  });
}
