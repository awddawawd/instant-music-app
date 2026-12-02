import 'dart:async';
import 'dart:typed_data';

import '../../core/cache/local_cache_store.dart';
import '../../core/network/deezer_public_client.dart';
import '../../core/search/search_intent_resolver.dart';
import '../../core/sync/sync_engine.dart';
import '../models/music_models.dart';

/// Tiered cache lifetimes tailored to how fast each resource changes.
class CacheTtls {
  static const Duration search = Duration(minutes: 20);
  static const Duration artist = Duration(hours: 24);
  static const Duration track = Duration(hours: 24);
  static const Duration album = Duration(hours: 24);
  static const Duration coverArt = Duration(days: 7);
}

/// Local-first Stale-While-Revalidate (SWR) repository with statistical
/// search intent resolution.
class MusicRepository {
  MusicRepository({
    required this.cache,
    required this.sync,
    required this.api,
    this.resolver = const SearchIntentResolver(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LocalCacheStore cache;
  final PrioritySyncEngine sync;
  final DeezerPublicClient api;
  final SearchIntentResolver resolver;
  final DateTime Function() _clock;

  static String searchKey(String query) =>
      'search:${query.trim().toLowerCase()}';
  static String intentKey(String query) =>
      'intent:${SearchIntentResolver.normalize(query)}';
  static String artistKey(int artistId) => 'artist:$artistId';
  static String artistTopKey(int artistId) => 'artist_top:$artistId';
  static String artistAlbumsKey(int artistId) => 'artist_albums:$artistId';
  static String trackKey(int trackId) => 'track:$trackId';
  static String albumKey(int albumId) => 'album:$albumId';
  static String coverKey(int albumId, String size) => 'cover:$albumId:$size';
  static String artistPictureKey(int artistId, String size) =>
      'artist_pic:$artistId:$size';

  /// Resolves a user's query directly to the statistically highest-probability
  /// entity (Artist, Album, or Track) using cached multi-endpoint signals when
  /// available, or fetching all 3 public search endpoints in parallel on miss.
  Future<IntentResolution> resolveSearchIntent(String query) async {
    final String normalized = SearchIntentResolver.normalize(query);
    if (normalized.isEmpty) {
      return IntentResolution(
        query: query,
        primary: null,
        confidence: 0,
        alternates: const <ResolvedEntity>[],
      );
    }

    final String key = intentKey(query);
    final CachedJsonEntry? cached = await cache.getJson(key);
    final DateTime now = _clock();

    if (cached != null) {
      if (!cached.isFreshAt(now)) {
        // Stale-while-revalidate silently in background.
        unawaited(_fetchAndCacheIntentBundle(query, key, SyncPriority.p2Background));
      }
      final IntentResolution res = _decodeIntent(query, cached.payload);
      _prefetchResolvedEntity(res.primary);
      return res;
    }

    await _fetchAndCacheIntentBundle(query, key, SyncPriority.p0Critical);
    final CachedJsonEntry? fresh = await cache.getJson(key);
    if (fresh == null) {
      return IntentResolution(
        query: query,
        primary: null,
        confidence: 0,
        alternates: const <ResolvedEntity>[],
      );
    }
    final IntentResolution res = _decodeIntent(query, fresh.payload);
    _prefetchResolvedEntity(res.primary);
    return res;
  }

  /// Synchronous peek for an already-cached intent resolution (0 ms).
  IntentResolution? peekSearchIntent(String query) {
    final CachedJsonEntry? cached = cache.peekJson(intentKey(query));
    if (cached == null) {
      return null;
    }
    return _decodeIntent(query, cached.payload);
  }

  IntentResolution _decodeIntent(String query, Map<String, dynamic> payload) {
    final List<ArtistSummary> artists =
        ((payload['artists'] as List<dynamic>?) ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(ArtistSummary.fromApiJson)
            .toList();
    final List<AlbumSummary> albums =
        ((payload['albums'] as List<dynamic>?) ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(AlbumSummary.fromApiJson)
            .toList();
    final List<TrackSummary> tracks =
        ((payload['tracks'] as List<dynamic>?) ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(TrackSummary.fromApiJson)
            .toList();

    return resolver.resolve(
      query: query,
      artists: artists,
      albums: albums,
      tracks: tracks,
    );
  }

  Future<void> _fetchAndCacheIntentBundle(
    String query,
    String key,
    SyncPriority priority,
  ) async {
    try {
      await sync.enqueue(
        key: key,
        priority: priority,
        work: () async {
          // Run all 3 official public endpoints concurrently for minimal latency.
          final List<ConditionalJsonResponse> responses = await Future.wait(
            <Future<ConditionalJsonResponse>>[
              api.searchArtists(query, limit: 5),
              api.searchAlbums(query, limit: 5),
              api.searchTracks(query, limit: 8),
            ],
          );
          final Map<String, dynamic> bundle = <String, dynamic>{
            'artists': responses[0].json?['data'] ?? const <dynamic>[],
            'albums': responses[1].json?['data'] ?? const <dynamic>[],
            'tracks': responses[2].json?['data'] ?? const <dynamic>[],
          };
          await cache.putJson(
            key: key,
            namespace: 'intent',
            payload: bundle,
            ttl: CacheTtls.search,
          );
        },
      );
    } catch (_) {
      // Offline-tolerant.
    }
  }

  void _prefetchResolvedEntity(ResolvedEntity? entity) {
    if (entity == null) {
      return;
    }
    switch (entity.kind) {
      case SearchEntityKind.artist:
        prefetchArtistBundle(entity.artist!);
      case SearchEntityKind.album:
        prefetchAlbumBundle(entity.album!);
      case SearchEntityKind.track:
        prefetchTrackBundle(entity.track!);
    }
  }

  /// Streams cached search results immediately; triggers P0 on cold miss or P2 if stale.
  Stream<List<TrackSummary>?> watchSearch(String query) {
    final String normalized = query.trim();
    if (normalized.isEmpty) {
      return Stream<List<TrackSummary>?>.value(const <TrackSummary>[]);
    }
    final String key = searchKey(normalized);
    unawaited(_ensureSearchSynced(normalized, key));

    return cache.watchJson(key).map((CachedJsonEntry? entry) {
      if (entry == null) {
        return null;
      }
      final List<dynamic> data =
          (entry.payload['data'] as List<dynamic>?) ?? const <dynamic>[];
      return data
          .whereType<Map<String, dynamic>>()
          .map(TrackSummary.fromApiJson)
          .toList();
    });
  }

  /// Streams cached artist profile metadata.
  Stream<ArtistSummary?> watchArtist(int artistId) {
    final String key = artistKey(artistId);
    unawaited(_ensureArtistSynced(artistId, key, SyncPriority.p0Critical));
    return cache.watchJson(key).map((CachedJsonEntry? entry) {
      if (entry == null) {
        return null;
      }
      return ArtistSummary.fromApiJson(entry.payload);
    });
  }

  /// Streams an artist's top tracks from SQLite (SWR).
  Stream<List<TrackSummary>?> watchArtistTopTracks(int artistId) {
    final String key = artistTopKey(artistId);
    unawaited(_ensureArtistTopSynced(artistId, key, SyncPriority.p0Critical));
    return cache.watchJson(key).map((CachedJsonEntry? entry) {
      if (entry == null) {
        return null;
      }
      final List<dynamic> data =
          (entry.payload['data'] as List<dynamic>?) ?? const <dynamic>[];
      return data
          .whereType<Map<String, dynamic>>()
          .map(TrackSummary.fromApiJson)
          .toList();
    });
  }

  /// Streams an artist's discography albums from SQLite (SWR).
  Stream<List<AlbumSummary>?> watchArtistAlbums(
    int artistId, {
    String artistName = '',
  }) {
    final String key = artistAlbumsKey(artistId);
    unawaited(_ensureArtistAlbumsSynced(artistId, key, SyncPriority.p1Prefetch));
    return cache.watchJson(key).map((CachedJsonEntry? entry) {
      if (entry == null) {
        return null;
      }
      final List<dynamic> data =
          (entry.payload['data'] as List<dynamic>?) ?? const <dynamic>[];
      return data
          .whereType<Map<String, dynamic>>()
          .map(
            (Map<String, dynamic> a) => AlbumSummary.fromApiJson(
              a,
              fallbackArtistId: artistId,
              fallbackArtistName: artistName,
            ),
          )
          .toList();
    });
  }

  /// Streams cached track metadata immediately; triggers P0 on cold miss or P2 if stale.
  Stream<TrackDetail?> watchTrack(int trackId) {
    final String key = trackKey(trackId);
    unawaited(_ensureTrackSynced(trackId, key, SyncPriority.p0Critical));

    return cache.watchJson(key).map((CachedJsonEntry? entry) {
      if (entry == null) {
        return null;
      }
      return TrackDetail.fromApiJson(entry.payload);
    });
  }

  /// Streams cached album metadata (including tracklist) deduplicated by [albumId].
  Stream<AlbumDetail?> watchAlbum(int albumId) {
    final String key = albumKey(albumId);
    unawaited(_ensureAlbumSynced(albumId, key, SyncPriority.p0Critical));

    return cache.watchJson(key).map((CachedJsonEntry? entry) {
      if (entry == null) {
        return null;
      }
      return AlbumDetail.fromApiJson(entry.payload);
    });
  }

  /// Streams cached album cover bytes immediately; fetches at P1 if missing/stale.
  Stream<Uint8List?> watchCover({
    required int albumId,
    required String url,
    String sizeTag = 'medium',
  }) {
    if (url.isEmpty || albumId <= 0) {
      return Stream<Uint8List?>.value(null);
    }
    return watchArtwork(cacheKey: coverKey(albumId, sizeTag), url: url);
  }

  /// Streams any cached artwork blob (cover art or artist portrait).
  Stream<Uint8List?> watchArtwork({
    required String cacheKey,
    required String url,
  }) {
    if (url.isEmpty) {
      return Stream<Uint8List?>.value(null);
    }
    unawaited(_ensureArtworkSynced(cacheKey, url, SyncPriority.p1Prefetch));
    return cache
        .watchBlob(cacheKey)
        .map((CachedBlobEntry? entry) => entry?.bytes);
  }

  /// Prefetches full artist page bundle (profile, top tracks, albums, portrait).
  void prefetchArtistBundle(ArtistSummary artist) {
    unawaited(
      _ensureArtistSynced(
        artist.artistId,
        artistKey(artist.artistId),
        SyncPriority.p1Prefetch,
      ),
    );
    unawaited(
      _ensureArtistTopSynced(
        artist.artistId,
        artistTopKey(artist.artistId),
        SyncPriority.p1Prefetch,
      ),
    );
    unawaited(
      _ensureArtistAlbumsSynced(
        artist.artistId,
        artistAlbumsKey(artist.artistId),
        SyncPriority.p1Prefetch,
      ),
    );
    if (artist.pictureXlUrl.isNotEmpty) {
      unawaited(
        _ensureArtworkSynced(
          artistPictureKey(artist.artistId, 'xl'),
          artist.pictureXlUrl,
          SyncPriority.p1Prefetch,
        ),
      );
    }
  }

  /// Prefetches full album page bundle (details + tracklist + high-res cover).
  void prefetchAlbumBundle(AlbumSummary album) {
    unawaited(
      _ensureAlbumSynced(
        album.albumId,
        albumKey(album.albumId),
        SyncPriority.p1Prefetch,
      ),
    );
    if (album.coverXlUrl.isNotEmpty) {
      unawaited(
        _ensureArtworkSynced(
          coverKey(album.albumId, 'xl'),
          album.coverXlUrl,
          SyncPriority.p1Prefetch,
        ),
      );
    }
  }

  /// Fired on finger-down (`onPointerDown`) or viewport lookahead at P1 priority.
  void prefetchTrackBundle(TrackSummary summary) {
    unawaited(
      _ensureTrackSynced(
        summary.trackId,
        trackKey(summary.trackId),
        SyncPriority.p1Prefetch,
      ),
    );
    if (summary.albumId > 0) {
      unawaited(
        _ensureAlbumSynced(
          summary.albumId,
          albumKey(summary.albumId),
          SyncPriority.p1Prefetch,
        ),
      );
      if (summary.coverXlUrl.isNotEmpty) {
        unawaited(
          _ensureArtworkSynced(
            coverKey(summary.albumId, 'xl'),
            summary.coverXlUrl,
            SyncPriority.p1Prefetch,
          ),
        );
      }
    }
  }

  /// Gentle P2 revalidation on app foreground for recently accessed stale items.
  Future<void> refreshStaleOnForeground({int limit = 10}) async {
    final List<String> staleTracks =
        await cache.listStaleKeys(namespace: 'track', limit: limit);
    for (final String key in staleTracks) {
      final int? id = int.tryParse(key.replaceFirst('track:', ''));
      if (id != null) {
        unawaited(_ensureTrackSynced(id, key, SyncPriority.p2Background));
      }
    }

    final List<String> staleAlbums =
        await cache.listStaleKeys(namespace: 'album', limit: limit);
    for (final String key in staleAlbums) {
      final int? id = int.tryParse(key.replaceFirst('album:', ''));
      if (id != null) {
        unawaited(_ensureAlbumSynced(id, key, SyncPriority.p2Background));
      }
    }

    final List<String> staleArtists =
        await cache.listStaleKeys(namespace: 'artist', limit: limit);
    for (final String key in staleArtists) {
      final int? id = int.tryParse(key.replaceFirst('artist:', ''));
      if (id != null) {
        unawaited(_ensureArtistSynced(id, key, SyncPriority.p2Background));
      }
    }
  }

  Future<void> _ensureSearchSynced(String query, String key) async {
    await _syncJsonResource(
      key: key,
      namespace: 'search',
      ttl: CacheTtls.search,
      missPriority: SyncPriority.p0Critical,
      fetch: (String? etag) => api.searchTracks(query, etag: etag),
    );
  }

  Future<void> _ensureArtistSynced(
    int artistId,
    String key,
    SyncPriority missPriority,
  ) {
    return _syncJsonResource(
      key: key,
      namespace: 'artist',
      ttl: CacheTtls.artist,
      missPriority: missPriority,
      fetch: (String? etag) => api.fetchArtist(artistId, etag: etag),
    );
  }

  Future<void> _ensureArtistTopSynced(
    int artistId,
    String key,
    SyncPriority missPriority,
  ) {
    return _syncJsonResource(
      key: key,
      namespace: 'artist_top',
      ttl: CacheTtls.artist,
      missPriority: missPriority,
      fetch: (String? etag) => api.fetchArtistTopTracks(artistId, etag: etag),
    );
  }

  Future<void> _ensureArtistAlbumsSynced(
    int artistId,
    String key,
    SyncPriority missPriority,
  ) {
    return _syncJsonResource(
      key: key,
      namespace: 'artist_albums',
      ttl: CacheTtls.artist,
      missPriority: missPriority,
      fetch: (String? etag) => api.fetchArtistAlbums(artistId, etag: etag),
    );
  }

  Future<void> _ensureTrackSynced(
    int trackId,
    String key,
    SyncPriority missPriority,
  ) {
    return _syncJsonResource(
      key: key,
      namespace: 'track',
      ttl: CacheTtls.track,
      missPriority: missPriority,
      fetch: (String? etag) => api.fetchTrack(trackId, etag: etag),
    );
  }

  Future<void> _ensureAlbumSynced(
    int albumId,
    String key,
    SyncPriority missPriority,
  ) {
    return _syncJsonResource(
      key: key,
      namespace: 'album',
      ttl: CacheTtls.album,
      missPriority: missPriority,
      fetch: (String? etag) => api.fetchAlbum(albumId, etag: etag),
    );
  }

  Future<void> _syncJsonResource({
    required String key,
    required String namespace,
    required Duration ttl,
    required SyncPriority missPriority,
    required Future<ConditionalJsonResponse> Function(String? etag) fetch,
  }) async {
    try {
      final CachedJsonEntry? existing = await cache.getJson(key);
      final DateTime now = _clock();
      if (existing != null && existing.isFreshAt(now)) {
        return;
      }
      final SyncPriority priority =
          existing == null ? missPriority : SyncPriority.p2Background;

      await sync.enqueue(
        key: key,
        priority: priority,
        work: () async {
          final ConditionalJsonResponse resp = await fetch(existing?.etag);
          if (resp.notModified) {
            await cache.renewJsonTtl(key, ttl);
          } else if (resp.json != null) {
            await cache.putJson(
              key: key,
              namespace: namespace,
              payload: resp.json!,
              ttl: ttl,
              etag: resp.etag,
            );
          }
        },
      );
    } catch (_) {
      // Offline-tolerant and teardown-safe: keep serving cached data silently.
    }
  }

  Future<void> _ensureArtworkSynced(
    String key,
    String url,
    SyncPriority priority,
  ) async {
    try {
      final CachedBlobEntry? existing = await cache.getBlob(key);
      if (existing != null && existing.isFreshAt(_clock())) {
        return;
      }
      await sync.enqueue(
        key: key,
        priority: priority,
        work: () async {
          final Uint8List bytes = await api.fetchCoverBytes(url);
          await cache.putBlob(key: key, bytes: bytes, ttl: CacheTtls.coverArt);
        },
      );
    } catch (_) {
      // Non-fatal: placeholder remains cleanly rendered.
    }
  }
}
