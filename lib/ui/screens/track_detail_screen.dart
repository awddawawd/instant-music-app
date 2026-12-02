import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/motion/motion_primitives.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../widgets/cached_cover_image.dart';

/// Track detail screen using instant partial-data handoff and optimistic
/// favorite / playlist actions backed by [LibraryOutboxStore].
class TrackDetailScreen extends StatelessWidget {
  const TrackDetailScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.summary,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final TrackSummary summary;

  Future<void> _showPlaylistPicker(BuildContext context) async {
    final List<UserPlaylist> playlists = library.playlistsSync;
    await showModalBottomSheet<void>(
      context: context,
      builder: (BuildContext ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                leading: const Icon(Icons.add),
                title: const Text('Create new playlist & add'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final UserPlaylist created = await library.createPlaylist(
                    'Playlist ${library.playlistsSync.length + 1}',
                  );
                  await library.addTrackToPlaylist(created.playlistId, summary);
                },
              ),
              for (final UserPlaylist pl in playlists)
                ListTile(
                  key: ValueKey<String>(pl.playlistId),
                  leading: const Icon(Icons.queue_music),
                  title: Text(pl.name),
                  subtitle: Text('${pl.trackCount} tracks'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    unawaited(library.addTrackToPlaylist(pl.playlistId, summary));
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final TrackDetail? initialTrack = repository.cache
                .peekJson(MusicRepository.trackKey(summary.trackId)) !=
            null
        ? TrackDetail.fromApiJson(
            repository.cache
                .peekJson(MusicRepository.trackKey(summary.trackId))!
                .payload,
          )
        : null;

    final AlbumDetail? initialAlbum = repository.cache
                .peekJson(MusicRepository.albumKey(summary.albumId)) !=
            null
        ? AlbumDetail.fromApiJson(
            repository.cache
                .peekJson(MusicRepository.albumKey(summary.albumId))!
                .payload,
          )
        : null;

    return Scaffold(
      appBar: AppBar(
        title: Text(summary.title),
        actions: <Widget>[
          IconButton(
            tooltip: 'Add to Playlist',
            icon: const Icon(Icons.playlist_add),
            onPressed: () => _showPlaylistPicker(context),
          ),
          StreamBuilder<Set<int>>(
            initialData: library.favoriteIdsSync,
            stream: library.watchFavoriteIds(),
            builder: (BuildContext context, AsyncSnapshot<Set<int>> snap) {
              final bool isFav =
                  (snap.data ?? library.favoriteIdsSync).contains(summary.trackId);
              return IconButton(
                tooltip: isFav ? 'Remove Favorite' : 'Favorite',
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
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: <Widget>[
          Center(
            child: CachedCoverImage(
              repository: repository,
              albumId: summary.albumId,
              url: summary.coverXlUrl,
              size: 220,
              sizeTag: 'xl',
              borderRadius: 12,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            summary.title,
            style: Theme.of(context).textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            '${summary.artistName} • ${summary.albumTitle}',
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          StreamBuilder<TrackDetail?>(
            initialData: initialTrack,
            stream: repository.watchTrack(summary.trackId),
            builder: (BuildContext context, AsyncSnapshot<TrackDetail?> snap) {
              final TrackDetail? detail = snap.data;
              return MotionPresence(
                visible: detail != null,
                placeholder: _MetaCard(
                  key: const ValueKey<String>('partial-track'),
                  rows: <(String, String)>[
                    ('Duration', summary.formattedDuration),
                    ('Track ID', '${summary.trackId}'),
                  ],
                ),
                child: detail == null
                    ? const SizedBox.shrink()
                    : _MetaCard(
                        key: ValueKey<String>('full-track-${detail.trackId}'),
                        rows: <(String, String)>[
                          ('Duration', summary.formattedDuration),
                          (
                            'Track / Disc',
                            '${detail.trackPosition} / ${detail.diskNumber}'
                          ),
                          (
                            'Release Date',
                            detail.releaseDate.isEmpty
                                ? '—'
                                : detail.releaseDate
                          ),
                          (
                            'BPM',
                            detail.bpm > 0 ? detail.bpm.toStringAsFixed(1) : '—'
                          ),
                          ('ISRC', detail.isrc.isEmpty ? '—' : detail.isrc),
                        ],
                      ),
              );
            },
          ),
          const SizedBox(height: 12),
          if (summary.albumId > 0)
            StreamBuilder<AlbumDetail?>(
              initialData: initialAlbum,
              stream: repository.watchAlbum(summary.albumId),
              builder:
                  (BuildContext context, AsyncSnapshot<AlbumDetail?> snap) {
                final AlbumDetail? album = snap.data;
                return MotionPresence(
                  visible: album != null,
                  child: album == null
                      ? const SizedBox.shrink()
                      : _MetaCard(
                          key: ValueKey<String>('album-${album.albumId}'),
                          rows: <(String, String)>[
                            ('Album', album.title),
                            ('Album Tracks', '${album.trackCount}'),
                            (
                              'Label',
                              album.label.isEmpty ? '—' : album.label
                            ),
                          ],
                        ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _MetaCard extends StatelessWidget {
  const _MetaCard({super.key, required this.rows});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          children: rows
              .map(
                ((String, String) row) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        row.$1,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                      Flexible(
                        child: Text(
                          row.$2,
                          textAlign: TextAlign.end,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
      ),
    );
  }
}
