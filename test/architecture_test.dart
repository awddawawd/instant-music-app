import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:instant_music_app/core/cache/local_cache_store.dart';
import 'package:instant_music_app/core/motion/motion_primitives.dart';
import 'package:instant_music_app/core/motion/motion_tokens.dart';
import 'package:instant_music_app/core/network/deezer_public_client.dart';
import 'package:instant_music_app/core/sync/rate_limiter.dart';
import 'package:instant_music_app/core/sync/sync_engine.dart';
import 'package:instant_music_app/data/models/music_models.dart';
import 'package:instant_music_app/data/repositories/music_repository.dart';
import 'package:instant_music_app/ui/widgets/touch_prefetch_tile.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('LocalCacheStore (SQLite + L1 + LRU)', () {
    test('stores, streams reactively, detects staleness, and evicts LRU blobs',
        () async {
      DateTime now = DateTime(2026, 12, 2, 10, 0);
      final LocalCacheStore store = await LocalCacheStore.open(
        dbPath: inMemoryDatabasePath,
        maxJsonEntries: 2,
        maxBlobBytes: 10,
        clock: () => now,
      );
      addTearDown(store.close);

      final List<CachedJsonEntry?> seen = <CachedJsonEntry?>[];
      final StreamSubscription<CachedJsonEntry?> sub =
          store.watchJson('track:1').listen(seen.add);
      addTearDown(sub.cancel);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen.last, isNull);

      await store.putJson(
        key: 'track:1',
        namespace: 'track',
        payload: <String, dynamic>{'id': 1, 'title': 'First'},
        ttl: const Duration(minutes: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen.last?.payload['title'], 'First');
      expect(seen.last!.isFreshAt(now), isTrue);

      // Advance past TTL and confirm listStaleKeys finds it.
      now = now.add(const Duration(minutes: 6));
      expect(seen.last!.isFreshAt(now), isFalse);
      final List<String> stale =
          await store.listStaleKeys(namespace: 'track');
      expect(stale, <String>['track:1']);

      // Blob LRU eviction: maxBlobBytes = 10, inserting three 4-byte blobs evicts oldest.
      await store.putBlob(
        key: 'cover:1',
        bytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        ttl: const Duration(days: 1),
      );
      now = now.add(const Duration(seconds: 1));
      await store.putBlob(
        key: 'cover:2',
        bytes: Uint8List.fromList(<int>[5, 6, 7, 8]),
        ttl: const Duration(days: 1),
      );
      now = now.add(const Duration(seconds: 1));
      await store.putBlob(
        key: 'cover:3',
        bytes: Uint8List.fromList(<int>[9, 10, 11, 12]),
        ttl: const Duration(days: 1),
      );

      expect(await store.totalBlobBytes(), lessThanOrEqualTo(10));
      expect(await store.getBlob('cover:1'), isNull);
      expect(await store.getBlob('cover:2'), isNotNull);
      expect(await store.getBlob('cover:3'), isNotNull);
    });
  });

  group('PrioritySyncEngine', () {
    test('orders P0 before P1/P2, deduplicates single-flight, and pauses P2',
        () async {
      final PrioritySyncEngine engine = PrioritySyncEngine(
        maxConcurrency: 1,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
      );
      addTearDown(engine.dispose);

      final Completer<void> blocker = Completer<void>();
      final List<String> order = <String>[];

      // Occupy the single worker slot.
      final Future<void> first = engine.enqueue(
        key: 'blocker',
        priority: SyncPriority.p0Critical,
        work: () async {
          order.add('blocker');
          await blocker.future;
        },
      );

      // Pause P2 background work.
      engine.pauseBackground();

      final Future<void> p2Job = engine.enqueue(
        key: 'bg-job',
        priority: SyncPriority.p2Background,
        work: () async => order.add('p2'),
      );
      final Future<void> p1Job = engine.enqueue(
        key: 'prefetch-job',
        priority: SyncPriority.p1Prefetch,
        work: () async => order.add('p1'),
      );
      final Future<void> p0Job = engine.enqueue(
        key: 'critical-job',
        priority: SyncPriority.p0Critical,
        work: () async => order.add('p0'),
      );

      // Duplicate enqueue for critical-job should coalesce (single-flight).
      final Future<void> p0Dup = engine.enqueue(
        key: 'critical-job',
        priority: SyncPriority.p0Critical,
        work: () async => order.add('p0-dup'),
      );

      blocker.complete();
      await Future.wait(<Future<void>>[first, p0Job, p0Dup, p1Job]);

      // P2 is still paused while P0 and P1 completed in strict priority order.
      expect(order, <String>['blocker', 'p0', 'p1']);
      expect(engine.currentStats.dedupedCount, 1);

      engine.resumeBackground();
      await p2Job;
      expect(order, <String>['blocker', 'p0', 'p1', 'p2']);
    });
  });

  group('MusicRepository SWR', () {
    test('serves cached data immediately and only fetches when missing/stale',
        () async {
      DateTime now = DateTime(2026, 12, 2, 10, 0);
      int apiCalls = 0;

      final MockClient mockHttp = MockClient((http.Request req) async {
        apiCalls++;
        return http.Response(
          jsonEncode(<String, dynamic>{
            'id': 42,
            'title': apiCalls == 1 ? 'Cached Title' : 'Updated Title',
            'duration': 210,
            'track_position': 1,
            'disk_number': 1,
            'release_date': '2026-01-01',
            'bpm': 120,
            'explicit_lyrics': false,
            'isrc': 'TEST123',
            'artist': <String, dynamic>{'name': 'Test Artist'},
            'album': <String, dynamic>{'id': 7, 'title': 'Test Album'},
          }),
          200,
        );
      });

      final LocalCacheStore store = await LocalCacheStore.open(
        dbPath: inMemoryDatabasePath,
        clock: () => now,
      );
      final PrioritySyncEngine sync = PrioritySyncEngine(
        maxConcurrency: 2,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
      );
      final DeezerPublicClient api = DeezerPublicClient(httpClient: mockHttp);
      final MusicRepository repo = MusicRepository(
        cache: store,
        sync: sync,
        api: api,
        clock: () => now,
      );
      addTearDown(() async {
        await sync.dispose();
        api.close();
        await store.close();
      });

      // Cold miss -> fetches once.
      final TrackDetail? first = await repo
          .watchTrack(42)
          .firstWhere((TrackDetail? t) => t != null);
      expect(first!.title, 'Cached Title');
      expect(apiCalls, 1);

      // Warm fresh hit -> 0 network calls.
      final TrackDetail? second = await repo
          .watchTrack(42)
          .firstWhere((TrackDetail? t) => t != null);
      expect(second!.title, 'Cached Title');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(apiCalls, 1);

      // Advance past 24h TTL -> emits stale immediately, refreshes in background.
      now = now.add(const Duration(hours: 25));
      final List<String> emissions = <String>[];
      final StreamSubscription<TrackDetail?> sub =
          repo.watchTrack(42).listen((TrackDetail? t) {
        if (t != null) {
          emissions.add(t.title);
        }
      });
      addTearDown(sub.cancel);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(emissions.first, 'Cached Title');
      expect(emissions.last, 'Updated Title');
      expect(apiCalls, 2);
    });
  });

  group('Zero-animation Motion Primitives & Touch Prefetch', () {
    testWidgets(
        'MotionPresence and MotionHero are pass-throughs in instant mode and activate in standard mode',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MotionScope(
          tokens: MotionTokens.instant,
          child: MaterialApp(
            home: MotionHero(
              tag: 'cover-1',
              child: MotionPresence(
                visible: true,
                child: Text('Hello'),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Hello'), findsOneWidget);
      expect(find.byType(Hero), findsNothing);
      expect(find.byType(AnimatedSwitcher), findsNothing);

      // Switching MotionTokens activates Hero & AnimatedSwitcher with zero UI changes.
      await tester.pumpWidget(
        const MotionScope(
          tokens: MotionTokens.standard,
          child: MaterialApp(
            home: MotionHero(
              tag: 'cover-1',
              child: MotionPresence(
                visible: true,
                child: Text('Hello'),
              ),
            ),
          ),
        ),
      );

      expect(find.byType(Hero), findsOneWidget);
      expect(find.byType(AnimatedSwitcher), findsOneWidget);
    });

    testWidgets('TouchPrefetchTile fires prefetch on pointer-down before tap-up',
        (WidgetTester tester) async {
      bool prefetched = false;
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TouchPrefetchTile(
              onPointerDownPrefetch: () => prefetched = true,
              onTap: () => tapped = true,
              child: const SizedBox(
                width: 200,
                height: 60,
                child: Text('Track Row'),
              ),
            ),
          ),
        ),
      );

      final TestGesture gesture =
          await tester.startGesture(tester.getCenter(find.text('Track Row')));
      await tester.pump();

      expect(prefetched, isTrue);
      expect(tapped, isFalse);

      await gesture.up();
      await tester.pump();
      expect(tapped, isTrue);
    });
  });
}
