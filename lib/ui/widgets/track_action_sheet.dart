import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/downloads/fake_download_manager.dart';
import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/player/playback_controller.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../screens/track_detail_screen.dart';

/// Clean long-press / overflow bottom sheet keeping list rows uncluttered
/// while exposing Play Next, Add to Queue, Download, Favorite, and Playlist.
Future<void> showTrackActionSheet({
  required BuildContext context,
  required TrackSummary track,
  required MusicRepository repository,
  required LibraryOutboxStore library,
  required PlaybackController player,
  required FakeDownloadManager downloads,
  bool includeViewTrack = true,
}) {
  final bool isFav = library.isFavoriteSync(track.trackId);
  final FakeDownloadStatus dlStatus = downloads.statusOf(track.trackId);

  return showModalBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                    Text(
                      track.artistName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.playlist_play),
              title: const Text('Play next'),
              onTap: () {
                Navigator.of(ctx).pop();
                player.playNext(track);
              },
            ),
            ListTile(
              leading: const Icon(Icons.queue_music),
              title: const Text('Add to queue'),
              onTap: () {
                Navigator.of(ctx).pop();
                player.addToQueue(track);
              },
            ),
            ListTile(
              leading: Icon(
                dlStatus == FakeDownloadStatus.downloaded
                    ? Icons.download_done_rounded
                    : Icons.download_outlined,
              ),
              title: Text(
                dlStatus == FakeDownloadStatus.notDownloaded
                    ? 'Download'
                    : 'Remove download',
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                if (dlStatus == FakeDownloadStatus.notDownloaded) {
                  downloads.downloadTrack(track);
                } else {
                  unawaited(downloads.removeOrCancel(track.trackId));
                }
              },
            ),
            ListTile(
              leading: Icon(
                isFav ? Icons.favorite : Icons.favorite_border,
                color: isFav ? Colors.redAccent : null,
              ),
              title: Text(isFav ? 'Remove favorite' : 'Favorite'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(library.toggleFavorite(track));
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add),
              title: const Text('Add to playlist'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(
                  showPlaylistPickerSheet(
                    context: context,
                    library: library,
                    track: track,
                  ),
                );
              },
            ),
            if (includeViewTrack)
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('Track details'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push<void>(
                    InstantOrAnimatedRoute<void>(
                      tokens: MotionScope.of(context),
                      builder: (_) => TrackDetailScreen(
                        repository: repository,
                        library: library,
                        player: player,
                        downloads: downloads,
                        summary: track,
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      );
    },
  );
}

Future<void> showPlaylistPickerSheet({
  required BuildContext context,
  required LibraryOutboxStore library,
  required TrackSummary track,
}) {
  final List<UserPlaylist> playlists = library.playlistsSync;
  return showModalBottomSheet<void>(
    context: context,
    builder: (BuildContext ctx) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('New playlist'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final UserPlaylist created = await library.createPlaylist(
                  'Playlist ${library.playlistsSync.length + 1}',
                );
                await library.addTrackToPlaylist(created.playlistId, track);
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
                  unawaited(library.addTrackToPlaylist(pl.playlistId, track));
                },
              ),
          ],
        ),
      );
    },
  );
}
