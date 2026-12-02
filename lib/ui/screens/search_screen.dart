import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/sync/library_outbox.dart';
import '../../core/sync/sync_engine.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../widgets/cached_cover_image.dart';
import '../widgets/touch_prefetch_tile.dart';
import 'library_screen.dart';
import 'track_detail_screen.dart';

/// Local-first search screen with touch-down prefetching, scroll-aware
/// lookahead, optimistic favorite toggles, zero spinners, and live motion toggle.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.onToggleMotion,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final VoidCallback onToggleMotion;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller =
      TextEditingController(text: 'Daft Punk');
  String _activeQuery = 'Daft Punk';
  bool _isFastScrolling = false;

  static const List<String> _quickQueries = <String>[
    'Daft Punk',
    'Queen',
    'Nirvana',
    'Adele',
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _setQuery(String q) {
    final String trimmed = q.trim();
    if (trimmed.isEmpty || trimmed == _activeQuery) {
      return;
    }
    _controller.text = trimmed;
    setState(() => _activeQuery = trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final MotionTokens motion = MotionScope.of(context);
    final String searchKey = MusicRepository.searchKey(_activeQuery);
    final List<TrackSummary>? initialItems = () {
      final cached = widget.repository.cache.peekJson(searchKey);
      if (cached == null) {
        return null;
      }
      final List<dynamic> data =
          (cached.payload['data'] as List<dynamic>?) ?? const <dynamic>[];
      return data
          .whereType<Map<String, dynamic>>()
          .map(TrackSummary.fromApiJson)
          .toList();
    }();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Local-First Music'),
        actions: <Widget>[
          IconButton(
            tooltip: 'Library & Outbox',
            icon: const Icon(Icons.library_music),
            onPressed: () {
              Navigator.of(context).push<void>(
                InstantOrAnimatedRoute<void>(
                  tokens: MotionScope.of(context),
                  builder: (_) => LibraryScreen(
                    repository: widget.repository,
                    library: widget.library,
                  ),
                ),
              );
            },
          ),
          TextButton.icon(
            onPressed: widget.onToggleMotion,
            icon: Icon(motion.isInstant ? Icons.bolt : Icons.animation),
            label: Text(motion.isInstant ? '0ms' : 'Anim'),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: _setQuery,
              decoration: InputDecoration(
                hintText: 'Search public Deezer catalog...',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward),
                  onPressed: () => _setQuery(_controller.text),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: _quickQueries
                  .map(
                    (String q) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(q),
                        selected: _activeQuery == q,
                        onSelected: (_) => _setQuery(q),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          _SyncStatusBar(
            sync: widget.repository.sync,
            library: widget.library,
          ),
          Expanded(
            child: NotificationListener<ScrollNotification>(
              onNotification: (ScrollNotification n) {
                if (n is ScrollUpdateNotification) {
                  final bool fast = (n.scrollDelta?.abs() ?? 0) > 35;
                  if (fast != _isFastScrolling) {
                    _isFastScrolling = fast;
                  }
                } else if (n is ScrollEndNotification) {
                  _isFastScrolling = false;
                }
                return false;
              },
              child: StreamBuilder<Set<int>>(
                initialData: widget.library.favoriteIdsSync,
                stream: widget.library.watchFavoriteIds(),
                builder:
                    (BuildContext context, AsyncSnapshot<Set<int>> favSnap) {
                  final Set<int> favIds =
                      favSnap.data ?? widget.library.favoriteIdsSync;

                  return StreamBuilder<List<TrackSummary>?>(
                    key: ValueKey<String>(searchKey),
                    initialData: initialItems,
                    stream: widget.repository.watchSearch(_activeQuery),
                    builder: (
                      BuildContext context,
                      AsyncSnapshot<List<TrackSummary>?> snap,
                    ) {
                      final List<TrackSummary>? tracks = snap.data;
                      if (tracks == null) {
                        // Cold-miss skeleton: never show a blocking spinner.
                        return ListView.builder(
                          itemCount: 8,
                          itemBuilder: (BuildContext context, int i) =>
                              const _SkeletonRow(),
                        );
                      }
                      if (tracks.isEmpty) {
                        return const Center(
                          child: Text('No results cached yet.'),
                        );
                      }

                      return ListView.builder(
                        itemCount: tracks.length,
                        itemBuilder: (BuildContext context, int index) {
                          final TrackSummary track = tracks[index];
                          final bool isFav = favIds.contains(track.trackId);

                          // Viewport lookahead: prefetch next row while scrolling gently.
                          if (!_isFastScrolling && index + 1 < tracks.length) {
                            widget.repository
                                .prefetchTrackBundle(tracks[index + 1]);
                          }

                          return TouchPrefetchTile(
                            key: ValueKey<int>(track.trackId),
                            onPointerDownPrefetch: () =>
                                widget.repository.prefetchTrackBundle(track),
                            onTap: () {
                              Navigator.of(context).push<void>(
                                InstantOrAnimatedRoute<void>(
                                  tokens: MotionScope.of(context),
                                  builder: (_) => TrackDetailScreen(
                                    repository: widget.repository,
                                    library: widget.library,
                                    summary: track,
                                  ),
                                ),
                              );
                            },
                            child: ListTile(
                              leading: CachedCoverImage(
                                repository: widget.repository,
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
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(track.formattedDuration),
                                  IconButton(
                                    tooltip: isFav ? 'Unfavorite' : 'Favorite',
                                    icon: Icon(
                                      isFav
                                          ? Icons.favorite
                                          : Icons.favorite_border,
                                      color: isFav ? Colors.redAccent : null,
                                      size: 20,
                                    ),
                                    onPressed: () => unawaited(
                                      widget.library.toggleFavorite(track),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncStatusBar extends StatelessWidget {
  const _SyncStatusBar({required this.sync, required this.library});

  final PrioritySyncEngine sync;
  final LibraryOutboxStore library;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<SyncStats>(
      initialData: sync.currentStats,
      stream: sync.statsStream,
      builder: (BuildContext context, AsyncSnapshot<SyncStats> syncSnap) {
        final SyncStats s = syncSnap.data ?? sync.currentStats;
        return StreamBuilder<OutboxStats>(
          initialData: library.outboxStats,
          stream: library.watchOutboxStats(),
          builder: (BuildContext context, AsyncSnapshot<OutboxStats> outSnap) {
            final OutboxStats o = outSnap.data ?? library.outboxStats;
            return Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: Text(
                'Sync — active: ${s.inFlightCount} • done: ${s.completedCount} • '
                'deduped: ${s.dedupedCount} | Outbox — pending: ${o.pendingCount}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            );
          },
        );
      },
    );
  }
}

class _SkeletonRow extends StatelessWidget {
  const _SkeletonRow();

  @override
  Widget build(BuildContext context) {
    final Color fill = Theme.of(context).colorScheme.surfaceContainerHighest;
    return ListTile(
      leading: Container(width: 48, height: 48, color: fill),
      title: Container(height: 14, width: 160, color: fill),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Container(height: 11, width: 110, color: fill),
      ),
    );
  }
}
