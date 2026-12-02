import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/downloads/fake_download_manager.dart';
import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/player/playback_controller.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../widgets/cached_cover_image.dart';
import '../widgets/touch_prefetch_tile.dart';
import '../widgets/track_action_sheet.dart';

/// Calm, zero-spinner Library screen with Favorites, Playlists, and simulated
/// Downloads tabs—tapping any track plays its context queue immediately.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;

  Future<void> _promptCreatePlaylist(BuildContext context) async {
    final TextEditingController controller = TextEditingController();
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('New Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Name'),
          onSubmitted: (String value) => Navigator.of(ctx).pop(value),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name != null && name.trim().isNotEmpty) {
      unawaited(library.createPlaylist(name));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      animationDuration: MotionScope.of(context).screenDuration,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          actions: <Widget>[
            IconButton(
              tooltip: 'New Playlist',
              icon: const Icon(Icons.add),
              onPressed: () => _promptCreatePlaylist(context),
            ),
          ],
          bottom: const TabBar(
            tabs: <Widget>[
              Tab(text: 'Favorites'),
              Tab(text: 'Playlists'),
              Tab(text: 'Downloads'),
            ],
          ),
        ),
        body: Column(
          children: <Widget>[
            _QuietOutboxNotice(library: library),
            Expanded(
              child: TabBarView(
                children: <Widget>[
                  _FavoritesTab(
                    repository: repository,
                    library: library,
                    player: player,
                    downloads: downloads,
                  ),
                  _PlaylistsTab(
                    repository: repository,
                    library: library,
                    player: player,
                    downloads: downloads,
                  ),
                  _DownloadsTab(
                    repository: repository,
                    library: library,
                    player: player,
                    downloads: downloads,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuietOutboxNotice extends StatelessWidget {
  const _QuietOutboxNotice({required this.library});

  final LibraryOutboxStore library;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<OutboxStats>(
      initialData: library.outboxStats,
      stream: library.watchOutboxStats(),
      builder: (BuildContext context, AsyncSnapshot<OutboxStats> snap) {
        final OutboxStats s = snap.data ?? library.outboxStats;
        if (s.pendingCount == 0) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '${s.pendingCount} pending sync',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              ),
              TextButton(
                onPressed: () => unawaited(library.flush()),
                child: const Text('Retry'),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FavoritesTab extends StatelessWidget {
  const _FavoritesTab({
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<TrackSummary>>(
      initialData: library.favoritesSync,
      stream: library.watchFavorites(),
      builder: (BuildContext context, AsyncSnapshot<List<TrackSummary>> snap) {
        final List<TrackSummary> tracks = snap.data ?? const <TrackSummary>[];
        if (tracks.isEmpty) {
          return const SizedBox.shrink();
        }
        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          itemCount: tracks.length,
          itemBuilder: (BuildContext context, int index) {
            final TrackSummary track = tracks[index];
            return TouchPrefetchTile(
              key: ValueKey<int>(track.trackId),
              onPointerDownPrefetch: () => repository.prefetchTrackBundle(track),
              onTap: () =>
                  unawaited(player.playContext(tracks, startIndex: index)),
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
                  track.artistName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(
                    Icons.favorite,
                    color: Colors.redAccent,
                    size: 20,
                  ),
                  onPressed: () => unawaited(library.toggleFavorite(track)),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _PlaylistsTab extends StatelessWidget {
  const _PlaylistsTab({
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<UserPlaylist>>(
      initialData: library.playlistsSync,
      stream: library.watchPlaylists(),
      builder: (BuildContext context, AsyncSnapshot<List<UserPlaylist>> snap) {
        final List<UserPlaylist> playlists =
            snap.data ?? const <UserPlaylist>[];
        if (playlists.isEmpty) {
          return const SizedBox.shrink();
        }
        return ListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          itemCount: playlists.length,
          itemBuilder: (BuildContext context, int index) {
            final UserPlaylist pl = playlists[index];
            return ListTile(
              key: ValueKey<String>(pl.playlistId),
              contentPadding: EdgeInsets.zero,
              title: Text(pl.name),
              subtitle: Text('${pl.trackCount} tracks'),
              onTap: () {
                Navigator.of(context).push<void>(
                  InstantOrAnimatedRoute<void>(
                    tokens: MotionScope.of(context),
                    builder: (_) => _PlaylistDetailScreen(
                      repository: repository,
                      library: library,
                      player: player,
                      downloads: downloads,
                      playlist: pl,
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class _DownloadsTab extends StatelessWidget {
  const _DownloadsTab({
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Map<int, FakeDownloadEntry>>(
      initialData: downloads.entriesSnapshot,
      stream: downloads.watchEntries(),
      builder: (
        BuildContext context,
        AsyncSnapshot<Map<int, FakeDownloadEntry>> snap,
      ) {
        final List<FakeDownloadEntry> entries =
            (snap.data ?? downloads.entriesSnapshot).values.toList();
        if (entries.isEmpty) {
          return const SizedBox.shrink();
        }
        final List<TrackSummary> playable = entries
            .where(
              (FakeDownloadEntry e) =>
                  e.status == FakeDownloadStatus.downloaded,
            )
            .map((FakeDownloadEntry e) => e.track)
            .toList();
        final double totalMb = downloads.totalSimulatedBytes / (1024 * 1024);

        return Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: <Widget>[
                  Text(
                    '${playable.length} offline · ${totalMb.toStringAsFixed(1)} MB (simulated)',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => unawaited(downloads.clearAll()),
                    child: const Text('Clear'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: entries.length,
                itemBuilder: (BuildContext context, int index) {
                  final FakeDownloadEntry entry = entries[index];
                  final TrackSummary track = entry.track;
                  return ListTile(
                    key: ValueKey<int>(track.trackId),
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
                      entry.status == FakeDownloadStatus.downloaded
                          ? '${track.artistName} · ${entry.formattedSize}'
                          : entry.status == FakeDownloadStatus.downloading
                              ? 'Downloading ${(entry.progress * 100).round()}%'
                              : 'Queued',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: entry.status == FakeDownloadStatus.downloaded
                        ? () {
                            final int playIdx = playable.indexWhere(
                              (TrackSummary t) => t.trackId == track.trackId,
                            );
                            if (playIdx >= 0) {
                              unawaited(
                                player.playContext(
                                  playable,
                                  startIndex: playIdx,
                                ),
                              );
                            }
                          }
                        : null,
                    trailing: IconButton(
                      icon: const Icon(Icons.close, size: 19),
                      onPressed: () =>
                          unawaited(downloads.removeOrCancel(track.trackId)),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PlaylistDetailScreen extends StatelessWidget {
  const _PlaylistDetailScreen({
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
    required this.playlist,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;
  final UserPlaylist playlist;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text(playlist.name),
      ),
      body: StreamBuilder<List<TrackSummary>>(
        initialData: library.playlistTracksSync(playlist.playlistId),
        stream: library.watchPlaylistTracks(playlist.playlistId),
        builder: (BuildContext context, AsyncSnapshot<List<TrackSummary>> snap) {
          final List<TrackSummary> tracks = snap.data ?? const <TrackSummary>[];
          if (tracks.isEmpty) {
            return const SizedBox.shrink();
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            itemCount: tracks.length,
            itemBuilder: (BuildContext context, int index) {
              final TrackSummary track = tracks[index];
              return TouchPrefetchTile(
                key: ValueKey<int>(track.trackId),
                onPointerDownPrefetch: () =>
                    repository.prefetchTrackBundle(track),
                onTap: () =>
                    unawaited(player.playContext(tracks, startIndex: index)),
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
                  subtitle: Text(track.artistName, maxLines: 1),
                  trailing: IconButton(
                    icon: const Icon(Icons.remove_circle_outline, size: 20),
                    onPressed: () => unawaited(
                      library.removeTrackFromPlaylist(
                        playlist.playlistId,
                        track.trackId,
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
