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
import 'artist_screen.dart';
import 'track_detail_screen.dart';

/// Minimalist, content-first Album page opened directly when statistical
/// intent resolves a query (e.g. "Random Access Memories") to an album.
class AlbumScreen extends StatelessWidget {
  const AlbumScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.summary,
    this.alternates = const <ResolvedEntity>[],
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final AlbumSummary summary;
  final List<ResolvedEntity> alternates;

  @override
  Widget build(BuildContext context) {
    final cachedAlbum =
        repository.cache.peekJson(MusicRepository.albumKey(summary.albumId));
    final AlbumDetail? initialDetail = cachedAlbum == null
        ? null
        : AlbumDetail.fromApiJson(cachedAlbum.payload);

    return Scaffold(
      appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
      body: StreamBuilder<AlbumDetail?>(
        initialData: initialDetail,
        stream: repository.watchAlbum(summary.albumId),
        builder: (BuildContext context, AsyncSnapshot<AlbumDetail?> snap) {
          final AlbumDetail? detail = snap.data;
          final String title = detail?.title ?? summary.title;
          final String artistName = detail?.artistName ?? summary.artistName;
          final int artistId = detail?.artistId ?? summary.artistId;
          final String releaseDate = detail?.releaseDate ?? summary.releaseDate;
          final String year =
              releaseDate.length >= 4 ? releaseDate.substring(0, 4) : '';
          final List<TrackSummary>? tracks = detail?.tracks;

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
            children: <Widget>[
              Center(
                child: CachedCoverImage(
                  repository: repository,
                  albumId: summary.albumId,
                  url: summary.coverXlUrl,
                  size: 210,
                  sizeTag: 'xl',
                  borderRadius: 10,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              Center(
                child: GestureDetector(
                  onTap: artistId > 0
                      ? () {
                          final ArtistSummary artist = ArtistSummary(
                            artistId: artistId,
                            name: artistName,
                            fanCount: 0,
                            albumCount: 0,
                            pictureMediumUrl: '',
                            pictureXlUrl: '',
                          );
                          repository.prefetchArtistBundle(artist);
                          Navigator.of(context).push<void>(
                            InstantOrAnimatedRoute<void>(
                              tokens: MotionScope.of(context),
                              builder: (_) => ArtistScreen(
                                repository: repository,
                                library: library,
                                summary: artist,
                              ),
                            ),
                          );
                        }
                      : null,
                  child: Text(
                    year.isNotEmpty ? '$artistName · $year' : artistName,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              if (tracks == null)
                ...List<Widget>.generate(
                  6,
                  (_) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Container(
                      height: 14,
                      color:
                          Theme.of(context).colorScheme.surfaceContainerHighest,
                    ),
                  ),
                )
              else
                StreamBuilder<Set<int>>(
                  initialData: library.favoriteIdsSync,
                  stream: library.watchFavoriteIds(),
                  builder:
                      (BuildContext context, AsyncSnapshot<Set<int>> favSnap) {
                    final Set<int> favIds =
                        favSnap.data ?? library.favoriteIdsSync;
                    return Column(
                      children: List<Widget>.generate(tracks.length, (int i) {
                        final TrackSummary track = tracks[i];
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
                            leading: SizedBox(
                              width: 28,
                              child: Text(
                                '${i + 1}',
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  track.formattedDuration,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                IconButton(
                                  icon: Icon(
                                    isFav
                                        ? Icons.favorite
                                        : Icons.favorite_border,
                                    color: isFav ? Colors.redAccent : null,
                                    size: 19,
                                  ),
                                  onPressed: () =>
                                      unawaited(library.toggleFavorite(track)),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                    );
                  },
                ),
              AlternatesFooter(
                repository: repository,
                library: library,
                alternates: alternates,
              ),
            ],
          );
        },
      ),
    );
  }
}
