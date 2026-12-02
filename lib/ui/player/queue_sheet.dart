import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/player/playback_controller.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../widgets/cached_cover_image.dart';

/// Interactive Spotify-style Queue sheet with drag-to-reorder, tap-to-jump,
/// single-item removal, and Clear Up Next.
Future<void> showQueueSheet({
  required BuildContext context,
  required MusicRepository repository,
  required PlaybackController player,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (BuildContext ctx) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        builder: (BuildContext sheetCtx, ScrollController scrollController) {
          return StreamBuilder<PlaybackState>(
            initialData: player.state,
            stream: player.stateStream,
            builder: (BuildContext context, AsyncSnapshot<PlaybackState> snap) {
              final PlaybackState st = snap.data ?? player.state;
              final TrackSummary? current = st.currentTrack;

              return SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                      child: Row(
                        children: <Widget>[
                          Text(
                            'Queue',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const Spacer(),
                          if (st.upNext.isNotEmpty)
                            TextButton(
                              onPressed: player.clearUpNext,
                              child: const Text('Clear'),
                            ),
                        ],
                      ),
                    ),
                    if (current != null) ...<Widget>[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Now playing',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                        ),
                      ),
                      ListTile(
                        leading: CachedCoverImage(
                          repository: repository,
                          albumId: current.albumId,
                          url: current.coverMediumUrl,
                          size: 42,
                        ),
                        title: Text(
                          current.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        subtitle: Text(
                          current.artistName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          icon: Icon(
                            st.isPlaying ? Icons.pause : Icons.play_arrow,
                          ),
                          onPressed: () => unawaited(player.togglePlayPause()),
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                      child: Text(
                        st.upNext.isEmpty
                            ? 'Up next is empty'
                            : 'Up next (${st.upNext.length})',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ),
                    Expanded(
                      child: ReorderableListView.builder(
                        scrollController: scrollController,
                        itemCount: st.upNext.length,
                        onReorderItem: player.reorderUpNext,
                        itemBuilder: (BuildContext context, int index) {
                          final TrackSummary track = st.upNext[index];
                          return ListTile(
                            key: ValueKey<String>(
                              'q-${track.trackId}-$index',
                            ),
                            leading: CachedCoverImage(
                              repository: repository,
                              albumId: track.albumId,
                              url: track.coverMediumUrl,
                              size: 40,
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
                            onTap: () =>
                                unawaited(player.jumpToUpNext(index)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                IconButton(
                                  icon: const Icon(Icons.close, size: 18),
                                  onPressed: () =>
                                      player.removeUpNextAt(index),
                                ),
                                ReorderableDragStartListener(
                                  index: index,
                                  child: const Padding(
                                    padding: EdgeInsets.all(6),
                                    child: Icon(Icons.drag_handle, size: 20),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
    },
  );
}
