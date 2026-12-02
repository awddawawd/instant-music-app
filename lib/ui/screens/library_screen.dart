import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../widgets/cached_cover_image.dart';
import '../widgets/touch_prefetch_tile.dart';
import 'track_detail_screen.dart';

/// Zero-spinner local-first Library screen backed by [LibraryOutboxStore].
/// Displays Favorites, Playlists, and live Outbox queue telemetry.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({
    super.key,
    required this.repository,
    required this.library,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;

  Future<void> _promptCreatePlaylist(BuildContext context) async {
    final TextEditingController controller = TextEditingController();
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('New Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Playlist name'),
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
      length: 2,
      animationDuration: MotionScope.of(context).screenDuration,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Library'),
          actions: <Widget>[
            IconButton(
              tooltip: 'New Playlist',
              icon: const Icon(Icons.playlist_add),
              onPressed: () => _promptCreatePlaylist(context),
            ),
          ],
          bottom: const TabBar(
            tabs: <Widget>[
              Tab(text: 'Favorites'),
              Tab(text: 'Playlists'),
            ],
          ),
        ),
        body: Column(
          children: <Widget>[
            _OutboxBanner(library: library),
            Expanded(
              child: TabBarView(
                children: <Widget>[
                  _FavoritesTab(repository: repository, library: library),
                  _PlaylistsTab(repository: repository, library: library),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OutboxBanner extends StatelessWidget {
  const _OutboxBanner({required this.library});

  final LibraryOutboxStore library;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<OutboxStats>(
      initialData: library.outboxStats,
      stream: library.watchOutboxStats(),
      builder: (BuildContext context, AsyncSnapshot<OutboxStats> snap) {
        final OutboxStats s = snap.data ?? library.outboxStats;
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Outbox — pending: ${s.pendingCount} • synced: ${s.syncedCount} • '
                  'coalesced: ${s.coalescedCount} • rolled back: ${s.rolledBackCount}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              if (s.pendingCount > 0)
                TextButton(
                  onPressed: () => unawaited(library.flush()),
                  child: const Text('Flush'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _FavoritesTab extends StatelessWidget {
  const _FavoritesTab({required this.repository, required this.library});

  final MusicRepository repository;
  final LibraryOutboxStore library;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<TrackSummary>>(
      initialData: library.favoritesSync,
      stream: library.watchFavorites(),
      builder: (BuildContext context, AsyncSnapshot<List<TrackSummary>> snap) {
        final List<TrackSummary> tracks = snap.data ?? const <TrackSummary>[];
        if (tracks.isEmpty) {
          return const Center(
            child: Text('Tap the heart on any track to favorite it instantly.'),
          );
        }
        return ListView.builder(
          itemCount: tracks.length,
          itemBuilder: (BuildContext context, int index) {
            final TrackSummary track = tracks[index];
            return TouchPrefetchTile(
              key: ValueKey<int>(track.trackId),
              onPointerDownPrefetch: () => repository.prefetchTrackBundle(track),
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
                leading: CachedCoverImage(
                  repository: repository,
                  albumId: track.albumId,
                  url: track.coverMediumUrl,
                  size: 48,
                ),
                title: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${track.artistName} • ${track.albumTitle}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: 'Remove from Favorites',
                  icon: const Icon(Icons.favorite, color: Colors.redAccent),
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
  const _PlaylistsTab({required this.repository, required this.library});

  final MusicRepository repository;
  final LibraryOutboxStore library;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<UserPlaylist>>(
      initialData: library.playlistsSync,
      stream: library.watchPlaylists(),
      builder: (BuildContext context, AsyncSnapshot<List<UserPlaylist>> snap) {
        final List<UserPlaylist> playlists =
            snap.data ?? const <UserPlaylist>[];
        if (playlists.isEmpty) {
          return const Center(
            child: Text('No playlists yet. Tap + above to create one.'),
          );
        }
        return ListView.builder(
          itemCount: playlists.length,
          itemBuilder: (BuildContext context, int index) {
            final UserPlaylist pl = playlists[index];
            return ListTile(
              key: ValueKey<String>(pl.playlistId),
              leading: const Icon(Icons.queue_music),
              title: Text(pl.name),
              subtitle: Text('${pl.trackCount} tracks'),
              onTap: () {
                Navigator.of(context).push<void>(
                  InstantOrAnimatedRoute<void>(
                    tokens: MotionScope.of(context),
                    builder: (_) => _PlaylistDetailScreen(
                      repository: repository,
                      library: library,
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

class _PlaylistDetailScreen extends StatelessWidget {
  const _PlaylistDetailScreen({
    required this.repository,
    required this.library,
    required this.playlist,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final UserPlaylist playlist;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(playlist.name)),
      body: StreamBuilder<List<TrackSummary>>(
        initialData: library.playlistTracksSync(playlist.playlistId),
        stream: library.watchPlaylistTracks(playlist.playlistId),
        builder: (BuildContext context, AsyncSnapshot<List<TrackSummary>> snap) {
          final List<TrackSummary> tracks = snap.data ?? const <TrackSummary>[];
          if (tracks.isEmpty) {
            return const Center(child: Text('No tracks in this playlist yet.'));
          }
          return ListView.builder(
            itemCount: tracks.length,
            itemBuilder: (BuildContext context, int index) {
              final TrackSummary track = tracks[index];
              return ListTile(
                key: ValueKey<int>(track.trackId),
                leading: CachedCoverImage(
                  repository: repository,
                  albumId: track.albumId,
                  url: track.coverMediumUrl,
                  size: 44,
                ),
                title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(track.artistName, maxLines: 1),
                trailing: IconButton(
                  tooltip: 'Remove from Playlist',
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: () => unawaited(
                    library.removeTrackFromPlaylist(
                      playlist.playlistId,
                      track.trackId,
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
