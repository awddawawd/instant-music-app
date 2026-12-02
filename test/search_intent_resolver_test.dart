import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:instant_music_app/core/cache/local_cache_store.dart';
import 'package:instant_music_app/core/network/deezer_public_client.dart';
import 'package:instant_music_app/core/search/search_intent_resolver.dart';
import 'package:instant_music_app/core/sync/rate_limiter.dart';
import 'package:instant_music_app/core/sync/sync_engine.dart';
import 'package:instant_music_app/data/models/music_models.dart';
import 'package:instant_music_app/data/repositories/music_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const SearchIntentResolver resolver = SearchIntentResolver();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('SearchIntentResolver (Statistical Intent Routing)', () {
    test('routes "Bekar" directly to Artist page based on fan count + track/album ownership', () {
      final IntentResolution res = resolver.resolve(
        query: 'Bekar',
        artists: const <ArtistSummary>[
          ArtistSummary(
            artistId: 10,
            name: 'Bekar',
            fanCount: 133806,
            albumCount: 60,
            pictureMediumUrl: '',
            pictureXlUrl: '',
          ),
          ArtistSummary(
            artistId: 11,
            name: 'Bekar',
            fanCount: 75,
            albumCount: 3,
            pictureMediumUrl: '',
            pictureXlUrl: '',
          ),
        ],
        albums: const <AlbumSummary>[
          AlbumSummary(
            albumId: 201,
            title: "Alba, l'heure bleue",
            artistId: 10,
            artistName: 'Bekar',
            trackCount: 29,
            recordType: 'album',
            releaseDate: '2025-01-01',
            coverMediumUrl: '',
            coverXlUrl: '',
          ),
          AlbumSummary(
            albumId: 202,
            title: 'Plus fort.',
            artistId: 10,
            artistName: 'Bekar',
            trackCount: 30,
            recordType: 'album',
            releaseDate: '2024-01-01',
            coverMediumUrl: '',
            coverXlUrl: '',
          ),
        ],
        tracks: const <TrackSummary>[
          TrackSummary(
            trackId: 301,
            title: '10 000 fois',
            artistId: 10,
            artistName: 'Bekar',
            albumId: 201,
            albumTitle: "Alba, l'heure bleue",
            durationSeconds: 185,
            coverMediumUrl: '',
            coverXlUrl: '',
            rank: 831212,
          ),
          TrackSummary(
            trackId: 302,
            title: 'Rien pour la lune',
            artistId: 10,
            artistName: 'Bekar',
            albumId: 201,
            albumTitle: "Alba, l'heure bleue",
            durationSeconds: 190,
            coverMediumUrl: '',
            coverXlUrl: '',
            rank: 858327,
          ),
        ],
      );

      expect(res.primary, isNotNull);
      expect(res.primary!.kind, SearchEntityKind.artist);
      expect(res.primary!.artist!.artistId, 10);
      expect(res.primary!.artist!.name, 'Bekar');
    });

    test('routes "Random Access Memories" directly to Album page over low-rank homonym track', () {
      final IntentResolution res = resolver.resolve(
        query: 'Random Access Memories',
        artists: const <ArtistSummary>[
          ArtistSummary(
            artistId: 27,
            name: 'Daft Punk',
            fanCount: 5248648,
            albumCount: 38,
            pictureMediumUrl: '',
            pictureXlUrl: '',
          ),
        ],
        albums: const <AlbumSummary>[
          AlbumSummary(
            albumId: 6575789,
            title: 'Random Access Memories',
            artistId: 27,
            artistName: 'Daft Punk',
            trackCount: 13,
            recordType: 'album',
            releaseDate: '2013-05-17',
            coverMediumUrl: '',
            coverXlUrl: '',
          ),
        ],
        tracks: const <TrackSummary>[
          TrackSummary(
            trackId: 999,
            title: 'Random Access Memories',
            artistId: 999,
            artistName: 'Random Access Memories',
            albumId: 999,
            albumTitle: 'Random Access Memories',
            durationSeconds: 200,
            coverMediumUrl: '',
            coverXlUrl: '',
            rank: 25017,
          ),
        ],
      );

      expect(res.primary, isNotNull);
      expect(res.primary!.kind, SearchEntityKind.album);
      expect(res.primary!.album!.albumId, 6575789);
      expect(res.primary!.album!.title, 'Random Access Memories');
    });

    test('routes "Billie Jean" directly to Track page over obscure homonym artist and 1-track cover singles', () {
      final IntentResolution res = resolver.resolve(
        query: 'Billie Jean',
        artists: const <ArtistSummary>[
          ArtistSummary(
            artistId: 259,
            name: 'Michael Jackson',
            fanCount: 13327266,
            albumCount: 38,
            pictureMediumUrl: '',
            pictureXlUrl: '',
          ),
          ArtistSummary(
            artistId: 777,
            name: 'Billie Jean',
            fanCount: 794,
            albumCount: 10,
            pictureMediumUrl: '',
            pictureXlUrl: '',
          ),
        ],
        albums: const <AlbumSummary>[
          AlbumSummary(
            albumId: 888,
            title: 'Billie Jean',
            artistId: 888,
            artistName: 'EDEN',
            trackCount: 1,
            recordType: 'single',
            releaseDate: '2016-01-01',
            coverMediumUrl: '',
            coverXlUrl: '',
          ),
        ],
        tracks: const <TrackSummary>[
          TrackSummary(
            trackId: 4603408,
            title: 'Billie Jean',
            artistId: 259,
            artistName: 'Michael Jackson',
            albumId: 423101,
            albumTitle: 'Thriller',
            durationSeconds: 293,
            coverMediumUrl: '',
            coverXlUrl: '',
            rank: 971418,
          ),
        ],
      );

      expect(res.primary, isNotNull);
      expect(res.primary!.kind, SearchEntityKind.track);
      expect(res.primary!.track!.trackId, 4603408);
    });

    test('routes "Briques Rouges" to full 18-track studio Album over its moderate-rank title track', () {
      final IntentResolution res = resolver.resolve(
        query: 'Briques Rouges',
        artists: const <ArtistSummary>[
          ArtistSummary(
            artistId: 90,
            name: 'Brique Rouge',
            fanCount: 2,
            albumCount: 3,
            pictureMediumUrl: '',
            pictureXlUrl: '',
          ),
        ],
        albums: const <AlbumSummary>[
          AlbumSummary(
            albumId: 500,
            title: 'Briques rouges',
            artistId: 10,
            artistName: 'Bekar',
            trackCount: 18,
            recordType: 'album',
            releaseDate: '2020-01-01',
            coverMediumUrl: '',
            coverXlUrl: '',
          ),
        ],
        tracks: const <TrackSummary>[
          TrackSummary(
            trackId: 501,
            title: 'Briques rouges',
            artistId: 10,
            artistName: 'Bekar',
            albumId: 500,
            albumTitle: 'Briques rouges',
            durationSeconds: 180,
            coverMediumUrl: '',
            coverXlUrl: '',
            rank: 323992,
          ),
        ],
      );

      expect(res.primary, isNotNull);
      expect(res.primary!.kind, SearchEntityKind.album);
      expect(res.primary!.album!.albumId, 500);
      expect(res.alternates.any((e) => e.kind == SearchEntityKind.track), isTrue);
    });

    test('MusicRepository caches resolved intent bundle so repeat queries hit SQLite in 0 network calls', () async {
      int searchCalls = 0;
      final MockClient mockHttp = MockClient((http.Request req) async {
        final String path = req.url.path;
        if (path == '/search/artist') {
          searchCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 10,
                  'name': 'Bekar',
                  'nb_fan': 133806,
                  'nb_album': 60,
                },
              ],
            }),
            200,
          );
        }
        if (path == '/search/album') {
          searchCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{'data': <dynamic>[]}),
            200,
          );
        }
        if (path == '/search/track') {
          searchCalls++;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 301,
                  'title': '10 000 fois',
                  'duration': 185,
                  'rank': 831212,
                  'artist': <String, dynamic>{'id': 10, 'name': 'Bekar'},
                  'album': <String, dynamic>{'id': 201, 'title': 'Alba'},
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{'data': <dynamic>[]}), 200);
      });

      final LocalCacheStore store =
          await LocalCacheStore.open(dbPath: inMemoryDatabasePath);
      final PrioritySyncEngine sync = PrioritySyncEngine(
        maxConcurrency: 3,
        rateLimiter:
            TokenBucketRateLimiter(capacity: 100, refillPerSecond: 100),
      );
      final DeezerPublicClient api = DeezerPublicClient(httpClient: mockHttp);
      final MusicRepository repo = MusicRepository(
        cache: store,
        sync: sync,
        api: api,
      );
      addTearDown(() async {
        await sync.dispose();
        api.close();
        await store.close();
      });

      final IntentResolution first = await repo.resolveSearchIntent('Bekar');
      expect(first.primary!.kind, SearchEntityKind.artist);
      expect(searchCalls, 3); // artist + album + track in parallel

      // Second lookup hits SQLite/L1 with 0 additional search API calls.
      final IntentResolution second = await repo.resolveSearchIntent('bekar');
      expect(second.primary!.kind, SearchEntityKind.artist);
      expect(searchCalls, 3);
      expect(repo.peekSearchIntent('Bekar')?.primary?.artist?.name, 'Bekar');
    });
  });
}
