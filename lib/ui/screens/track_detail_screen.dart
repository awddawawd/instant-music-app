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
import '../widgets/download_status_icon.dart';
import '../widgets/track_action_sheet.dart';
import 'album_screen.dart';
import 'artist_screen.dart';

/// Minimalist Track page with instant Play, Add-to-Queue, Favorite, Download,
/// and tappable Artist/Album links.
class TrackDetailScreen extends StatelessWidget {
  const TrackDetailScreen({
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
  final TrackSummary summary;
  final List<ResolvedEntity> alternates;

  void _openArtist(BuildContext context, int artistId, String artistName) {
    if (artistId <= 0) {
      return;
    }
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

  void _openAlbum(BuildContext context) {
    if (summary.albumId <= 0) {
      return;
    }
    final AlbumSummary album = AlbumSummary(
      albumId: summary.albumId,
      title: summary.albumTitle,
      artistId: summary.artistId,
      artistName: summary.artistName,
      trackCount: 0,
      recordType: 'album',
      releaseDate: '',
      coverMediumUrl: summary.coverMediumUrl,
      coverXlUrl: summary.coverXlUrl,
    );
    repository.prefetchAlbumBundle(album);
    Navigator.of(context).push<void>(
      InstantOrAnimatedRoute<void>(
        tokens: MotionScope.of(context),
        builder: (_) => AlbumScreen(
          repository: repository,
          library: library,
          player: player,
          downloads: downloads,
          summary: album,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cachedTrack =
        repository.cache.peekJson(MusicRepository.trackKey(summary.trackId));
    final TrackDetail? initialTrack =
        cachedTrack == null ? null : TrackDetail.fromApiJson(cachedTrack.payload);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: <Widget>[
          DownloadStatusButton(downloads: downloads, track: summary),
          IconButton(
            tooltip: 'Add to playlist',
            icon: const Icon(Icons.playlist_add),
            onPressed: () => unawaited(
              showPlaylistPickerSheet(
                context: context,
                library: library,
                track: summary,
              ),
            ),
          ),
          StreamBuilder<Set<int>>(
            initialData: library.favoriteIdsSync,
            stream: library.watchFavoriteIds(),
            builder: (BuildContext context, AsyncSnapshot<Set<int>> snap) {
              final bool isFav =
                  (snap.data ?? library.favoriteIdsSync).contains(summary.trackId);
              return IconButton(
                tooltip: isFav ? 'Remove favorite' : 'Favorite',
                icon: Icon(
                  isFav ? Icons.favorite : Icons.favorite_border,
                  color: isFav ? Colors.redAccent : null,
                ),
                onPressed: () => unawaited(library.toggleFavorite(summary)),
              );
            },
          ),
        ],
      ),
      body: StreamBuilder<TrackDetail?>(
        initialData: initialTrack,
        stream: repository.watchTrack(summary.trackId),
        builder: (BuildContext context, AsyncSnapshot<TrackDetail?> snap) {
          final TrackDetail? detail = snap.data;
          final int artistId = (detail != null && detail.artistId > 0)
              ? detail.artistId
              : summary.artistId;

          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
            children: <Widget>[
              Center(
                child: CachedCoverImage(
                  repository: repository,
                  albumId: summary.albumId,
                  url: summary.coverXlUrl,
                  size: 230,
                  sizeTag: 'xl',
                  borderRadius: 12,
                ),
              ),
              const SizedBox(height: 22),
              Text(
                summary.title,
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 6,
                children: <Widget>[
                  GestureDetector(
                    onTap: () => _openArtist(context, artistId, summary.artistName),
                    child: Text(
                      summary.artistName,
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                    ),
                  ),
                  if (summary.albumTitle.isNotEmpty) ...<Widget>[
                    Text('·', style: Theme.of(context).textTheme.bodyLarge),
                    GestureDetector(
                      onTap: () => _openAlbum(context),
                      child: Text(
                        summary.albumTitle,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                              color:
                                  Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  FilledButton.icon(
                    onPressed: () => unawaited(player.playTrack(summary)),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Play'),
                  ),
                  const SizedBox(width: 10),
                  IconButton.filledTonal(
                    tooltip: 'Add to queue',
                    icon: const Icon(Icons.queue_music),
                    onPressed: () => player.addToQueue(summary),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              MotionPresence(
                visible: detail != null,
                placeholder: _QuietMetaList(
                  key: const ValueKey<String>('partial-track'),
                  rows: <(String, String)>[
                    ('Duration', summary.formattedDuration),
                  ],
                ),
                child: detail == null
                    ? const SizedBox.shrink()
                    : _QuietMetaList(
                        key: ValueKey<String>('full-track-${detail.trackId}'),
                        rows: <(String, String)>[
                          ('Duration', summary.formattedDuration),
                          if (detail.releaseDate.isNotEmpty)
                            ('Released', detail.releaseDate),
                          if (detail.trackPosition > 0)
                            ('Track', '${detail.trackPosition}'),
                          if (detail.bpm > 0)
                            ('BPM', detail.bpm.toStringAsFixed(0)),
                        ],
                      ),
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

class _QuietMetaList extends StatelessWidget {
  const _QuietMetaList({super.key, required this.rows});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: rows
          .map(
            ((String, String) row) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    row.$1,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  Text(
                    row.$2,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          )
          .toList(),
    );
  }
}
