import 'dart:async';
import 'dart:typed_data';

import '../../core/cache/local_cache_store.dart';
import '../../core/network/deezer_public_client.dart';
import '../../core/sync/sync_engine.dart';
import '../models/music_models.dart';

/// Tiered cache lifetimes tailored to how fast each resource changes.
class CacheTtls {
  static const Duration search = Duration(minutes: 15);
  static const Duration track = Duration(hours: 24);
  static const Duration album = Duration(hours: 24);
  static const Duration coverArt = Duration(days: 7);
}

/// Local-first Stale-While-Revalidate (SWR) repository.
///
/// Every UI read subscribes to SQLite via [watchSearch], [watchTrack],
/// [watchAlbum], or [watchCover]. Network sync happens asynchronously through
/// [PrioritySyncEngine] and writes back to [LocalCacheStore], automatically
/// pushing fresh data to any active UI streams.
class MusicRepository {
  MusicRepository({
    required this.cache,
    required this.sync,
    required this.api,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final LocalCacheStore cache;
  final PrioritySyncEngine sync;
  final DeezerPublicClient api;
  final DateTime Function() _clock;

  static String searchKey(String query) =>
      'search:${query.trim().toLowerCase()}';
  static String trackKey(int trackId) => 'track:$trackId';
  static String albumKey(int albumId) => 'album:$albumId';
  static String coverKey(int albumId, String size) => 'cover:$albumId:$size';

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
      final List<TrackSummary> items = data
          .whereType<Map<String, dynamic>>()
          .map(TrackSummary.fromApiJson)
          .toList();
      return items;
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

  /// Streams cached album metadata deduplicated by [albumId].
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
    final String key = coverKey(albumId, sizeTag);
    unawaited(_ensureCoverSynced(key, url, SyncPriority.p1Prefetch));

    return cache.watchBlob(key).map((CachedBlobEntry? entry) => entry?.bytes);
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
          _ensureCoverSynced(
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
  }

  Future<void> _ensureSearchSynced(String query, String key) async {
    final CachedJsonEntry? existing = await cache.getJson(key);
    final DateTime now = _clock();
    if (existing != null && existing.isFreshAt(now)) {
      return;
    }
    final SyncPriority priority =
        existing == null ? SyncPriority.p0Critical : SyncPriority.p2Background;

    try {
      await sync.enqueue(
        key: key,
        priority: priority,
        work: () async {
          final ConditionalJsonResponse resp =
              await api.searchTracks(query, etag: existing?.etag);
          if (resp.notModified) {
            await cache.renewJsonTtl(key, CacheTtls.search);
          } else if (resp.json != null) {
            await cache.putJson(
              key: key,
              namespace: 'search',
              payload: resp.json!,
              ttl: CacheTtls.search,
              etag: resp.etag,
            );
          }
        },
      );
    } catch (_) {
      // Offline or transient failure: keep serving cached data silently.
    }
  }

  Future<void> _ensureTrackSynced(
    int trackId,
    String key,
    SyncPriority missPriority,
  ) async {
    final CachedJsonEntry? existing = await cache.getJson(key);
    final DateTime now = _clock();
    if (existing != null && existing.isFreshAt(now)) {
      return;
    }
    final SyncPriority priority =
        existing == null ? missPriority : SyncPriority.p2Background;

    try {
      await sync.enqueue(
        key: key,
        priority: priority,
        work: () async {
          final ConditionalJsonResponse resp =
              await api.fetchTrack(trackId, etag: existing?.etag);
          if (resp.notModified) {
            await cache.renewJsonTtl(key, CacheTtls.track);
          } else if (resp.json != null) {
            await cache.putJson(
              key: key,
              namespace: 'track',
              payload: resp.json!,
              ttl: CacheTtls.track,
              etag: resp.etag,
            );
          }
        },
      );
    } catch (_) {
      // Offline-tolerant: keep cached value without crashing UI.
    }
  }

  Future<void> _ensureAlbumSynced(
    int albumId,
    String key,
    SyncPriority missPriority,
  ) async {
    final CachedJsonEntry? existing = await cache.getJson(key);
    final DateTime now = _clock();
    if (existing != null && existing.isFreshAt(now)) {
      return;
    }
    final SyncPriority priority =
        existing == null ? missPriority : SyncPriority.p2Background;

    try {
      await sync.enqueue(
        key: key,
        priority: priority,
        work: () async {
          final ConditionalJsonResponse resp =
              await api.fetchAlbum(albumId, etag: existing?.etag);
          if (resp.notModified) {
            await cache.renewJsonTtl(key, CacheTtls.album);
          } else if (resp.json != null) {
            await cache.putJson(
              key: key,
              namespace: 'album',
              payload: resp.json!,
              ttl: CacheTtls.album,
              etag: resp.etag,
            );
          }
        },
      );
    } catch (_) {
      // Offline-tolerant.
    }
  }

  Future<void> _ensureCoverSynced(
    String key,
    String url,
    SyncPriority priority,
  ) async {
    final CachedBlobEntry? existing = await cache.getBlob(key);
    if (existing != null && existing.isFreshAt(_clock())) {
      return;
    }
    try {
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
