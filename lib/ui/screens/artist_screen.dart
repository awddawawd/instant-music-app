import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/search/search_intent_resolver.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../navigation/entity_navigator.dart';
import '../widgets/cached_cover_image.dart';
import '../widgets/touch_prefetch_tile.dart';
import 'album_screen.dart';
import 'track_detail_screen.dart';

/// Minimalist, content-first Artist page opened directly when statistical
/// intent resolves a query (e.g. "Bekar") to an artist.
class ArtistScreen extends StatelessWidget {
  const ArtistScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.summary,
    this.alternates = const <ResolvedEntity>[],
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final ArtistSummary summary;
  final List<ResolvedEntity> alternates;

  static String _formatFans(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}M fans';
    }
    if (count >= 1000) {
      return '${(count / 1000).round()}K fans';
    }
    return count > 0 ? '$count fans' : '';
  }

  @override
  Widget build(BuildContext context) {
    final cachedTop =
        repository.cache.peekJson(MusicRepository.artistTopKey(summary.artistId));
    final List<TrackSummary>? initialTop = cachedTop == null
        ? null
        : ((cachedTop.payload['data'] as List<dynamic>?) ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(TrackSummary.fromApiJson)
            .toList();

    final cachedAlbums = repository.cache
        .peekJson(MusicRepository.artistAlbumsKey(summary.artistId));
    final List<AlbumSummary>? initialAlbums = cachedAlbums == null
        ? null
        : ((cachedAlbums.payload['data'] as List<dynamic>?) ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(
              (Map<String, dynamic> a) => AlbumSummary.fromApiJson(
                a,
                fallbackArtistId: summary.artistId,
                fallbackArtistName: summary.name,
              ),
            )
            .toList();

    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        children: <Widget>[
          Center(
            child: CachedCoverImage(
              repository: repository,
              albumId: 0,
              url: summary.pictureXlUrl,
              size: 152,
              circular: true,
              cacheKeyOverride:
                  MusicRepository.artistPictureKey(summary.artistId, 'xl'),
              heroTagOverride: 'artist-pic-${summary.artistId}',
              placeholderIcon: Icons.person,
            ),
          ),
          const SizedBox(height: 16),
          StreamBuilder<ArtistSummary?>(
            initialData: summary,
            stream: repository.watchArtist(summary.artistId),
            builder: (BuildContext context, AsyncSnapshot<ArtistSummary?> snap) {
              final ArtistSummary artist = snap.data ?? summary;
              final String fanLabel = _formatFans(artist.fanCount);
              return Column(
                children: <Widget>[
                  Text(
                    artist.name,
                    style: Theme.of(context).textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                  ),
                  if (fanLabel.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text(
                      fanLabel,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color:
                                Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 28),
          Text(
            'Popular',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 8),
          StreamBuilder<Set<int>>(
            initialData: library.favoriteIdsSync,
            stream: library.watchFavoriteIds(),
            builder: (BuildContext context, AsyncSnapshot<Set<int>> favSnap) {
              final Set<int> favIds = favSnap.data ?? library.favoriteIdsSync;
              return StreamBuilder<List<TrackSummary>?>(
                initialData: initialTop,
                stream: repository.watchArtistTopTracks(summary.artistId),
                builder: (
                  BuildContext context,
                  AsyncSnapshot<List<TrackSummary>?> snap,
                ) {
                  final List<TrackSummary>? tracks = snap.data;
                  if (tracks == null) {
                    return Column(
                      children: List<Widget>.generate(
                        5,
                        (_) => const _QuietRowPlaceholder(),
                      ),
                    );
                  }
                  return Column(
                    children: tracks.take(8).map((TrackSummary track) {
                      final bool isFav = favIds.contains(track.trackId);
                      return TouchPrefetchTile(
                        key: ValueKey<int>(track.trackId),
                        onPointerDownPrefetch: () =>
                            repository.prefetchTrackBundle(track),
                        onTap: () {
                          Navigator.of(context).push<void>(
                            InstantOrAnimatedRoute<void>(
                              tokens: MotionScope.of(context),
                              builder: (_) => TrackDetailScreen(
                                repository: repository,
                                library: library,
                                summary: track,
                              ),
                            ),
                          );
                        },
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CachedCoverImage(
                            repository: repository,
                            albumId: track.albumId,
                            url: track.coverMediumUrl,
                            size: 44,
                          ),
                          title: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            track.albumTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            icon: Icon(
                              isFav ? Icons.favorite : Icons.favorite_border,
                              color: isFav ? Colors.redAccent : null,
                              size: 20,
                            ),
                            onPressed: () =>
                                unawaited(library.toggleFavorite(track)),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              );
            },
          ),
          const SizedBox(height: 24),
          Text(
            'Discography',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 176,
            child: StreamBuilder<List<AlbumSummary>?>(
              initialData: initialAlbums,
              stream: repository.watchArtistAlbums(
                summary.artistId,
                artistName: summary.name,
              ),
              builder: (
                BuildContext context,
                AsyncSnapshot<List<AlbumSummary>?> snap,
              ) {
                final List<AlbumSummary>? albums = snap.data;
                if (albums == null) {
                  return ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: 4,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (BuildContext context, int _) => Container(
                      width: 126,
                      height: 126,
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: albums.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (BuildContext context, int index) {
                    final AlbumSummary album = albums[index];
                    final String year = album.releaseDate.length >= 4
                        ? album.releaseDate.substring(0, 4)
                        : '';
                    return SizedBox(
                      width: 126,
                      child: TouchPrefetchTile(
                        key: ValueKey<int>(album.albumId),
                        onPointerDownPrefetch: () =>
                            repository.prefetchAlbumBundle(album),
                        onTap: () {
                          Navigator.of(context).push<void>(
                            InstantOrAnimatedRoute<void>(
                              tokens: MotionScope.of(context),
                              builder: (_) => AlbumScreen(
                                repository: repository,
                                library: library,
                                summary: album,
                              ),
                            ),
                          );
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            CachedCoverImage(
                              repository: repository,
                              albumId: album.albumId,
                              url: album.coverMediumUrl,
                              size: 126,
                              borderRadius: 8,
                            ),
                            const SizedBox(height: 6),
                            Text(
                              album.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (year.isNotEmpty)
                              Text(
                                year,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          AlternatesFooter(
            repository: repository,
            library: library,
            alternates: alternates,
          ),
        ],
      ),
    );
  }
}

class _QuietRowPlaceholder extends StatelessWidget {
  const _QuietRowPlaceholder();

  @override
  Widget build(BuildContext context) {
    final Color fill = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(height: 12, width: 150, color: fill),
                const SizedBox(height: 6),
                Container(height: 10, width: 90, color: fill),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
