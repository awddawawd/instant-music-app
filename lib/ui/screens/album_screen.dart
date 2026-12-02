import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/downloads/fake_download_manager.dart';
import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/player/playback_controller.dart';
import '../../core/search/search_intent_resolver.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../navigation/entity_navigator.dart';
import '../widgets/cached_cover_image.dart';
import '../widgets/touch_prefetch_tile.dart';
import '../widgets/track_action_sheet.dart';
import 'artist_screen.dart';

/// Minimalist Album page: tap any track to play the album from that track
/// (automatically queueing the rest), plus clean Play & Download Album controls.
class AlbumScreen extends StatelessWidget {
  const AlbumScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
    required this.summary,
    this.alternates = const <ResolvedEntity>[],
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;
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
                  size: 204,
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
                                player: player,
                                downloads: downloads,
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
              if (tracks != null && tracks.isNotEmpty) ...<Widget>[
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: () =>
                          unawaited(player.playContext(tracks, startIndex: 0)),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Play'),
                    ),
                    const SizedBox(width: 10),
                    StreamBuilder<Map<int, FakeDownloadEntry>>(
                      initialData: downloads.entriesSnapshot,
                      stream: downloads.watchEntries(),
                      builder: (
                        BuildContext context,
                        AsyncSnapshot<Map<int, FakeDownloadEntry>> dlSnap,
                      ) {
                        final Map<int, FakeDownloadEntry> map =
                            dlSnap.data ?? downloads.entriesSnapshot;
                        final bool allDone = tracks.every(
                          (TrackSummary t) =>
                              map[t.trackId]?.status ==
                              FakeDownloadStatus.downloaded,
                        );
                        return IconButton.filledTonal(
                          tooltip: allDone
                              ? 'Remove album downloads'
                              : 'Download album (simulated)',
                          icon: Icon(
                            allDone
                                ? Icons.download_done_rounded
                                : Icons.download_outlined,
                          ),
                          onPressed: () {
                            if (allDone) {
                              for (final TrackSummary t in tracks) {
                                unawaited(downloads.removeOrCancel(t.trackId));
                              }
                            } else {
                              downloads.downloadTracks(tracks);
                            }
                          },
                        );
                      },
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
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
                StreamBuilder<PlaybackState>(
                  initialData: player.state,
                  stream: player.stateStream,
                  builder: (
                    BuildContext context,
                    AsyncSnapshot<PlaybackState> pSnap,
                  ) {
                    final int? activeId =
                        (pSnap.data ?? player.state).currentTrack?.trackId;
                    return StreamBuilder<Set<int>>(
                      initialData: library.favoriteIdsSync,
                      stream: library.watchFavoriteIds(),
                      builder: (
                        BuildContext context,
                        AsyncSnapshot<Set<int>> favSnap,
                      ) {
                        final Set<int> favIds =
                            favSnap.data ?? library.favoriteIdsSync;
                        return Column(
                          children:
                              List<Widget>.generate(tracks.length, (int i) {
                            final TrackSummary track = tracks[i];
                            final bool isFav = favIds.contains(track.trackId);
                            final bool isActive = activeId == track.trackId;
                            return TouchPrefetchTile(
                              key: ValueKey<int>(track.trackId),
                              onPointerDownPrefetch: () =>
                                  repository.prefetchTrackBundle(track),
                              onTap: () => unawaited(
                                player.playContext(tracks, startIndex: i),
                              ),
                              onLongPress: () => unawaited(
                                showTrackActionSheet(
                                  context: context,
                                  track: track,
                                  repository: repository,
                                  library: library,
                                  player: player,
                                  downloads: downloads,
                                ),
                              ),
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
                                          color: isActive
                                              ? Theme.of(context)
                                                  .colorScheme
                                                  .primary
                                              : Theme.of(context)
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                        ),
                                  ),
                                ),
                                title: Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: isActive
                                      ? TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary,
                                        )
                                      : null,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      track.formattedDuration,
                                      style:
                                          Theme.of(context).textTheme.bodySmall,
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        isFav
                                            ? Icons.favorite
                                            : Icons.favorite_border,
                                        color: isFav ? Colors.redAccent : null,
                                        size: 19,
                                      ),
                                      onPressed: () => unawaited(
                                        library.toggleFavorite(track),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        );
                      },
                    );
                  },
                ),
              AlternatesFooter(
                repository: repository,
                library: library,
                player: player,
                downloads: downloads,
                alternates: alternates,
              ),
            ],
          );
        },
      ),
    );
  }
}
