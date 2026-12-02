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
import 'library_screen.dart';

/// Ultra-minimalist home & intent-driven search screen.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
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

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  String? _statusMessage;
  int _activeRequestId = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submitQuery(String raw) async {
    final String query = raw.trim();
    if (query.isEmpty) {
      return;
    }

    final int requestId = ++_activeRequestId;

    // 0 ms fast path if already resolved and cached in L1.
    final IntentResolution? instant = widget.repository.peekSearchIntent(query);
    if (instant != null && instant.primary != null) {
      if (_statusMessage != null) {
        setState(() => _statusMessage = null);
      }
      openResolvedEntity(
        context: context,
        repository: widget.repository,
        library: widget.library,
        player: widget.player,
        downloads: widget.downloads,
        entity: instant.primary!,
        alternates: instant.alternates,
      );
      unawaited(widget.repository.resolveSearchIntent(query));
      return;
    }

    if (_statusMessage != null) {
      setState(() => _statusMessage = null);
    }

    final IntentResolution resolution =
        await widget.repository.resolveSearchIntent(query);
    if (!mounted || requestId != _activeRequestId) {
      return;
    }

    if (resolution.primary == null) {
      setState(() => _statusMessage = 'Nothing matched "$query"');
      return;
    }

    openResolvedEntity(
      context: context,
      repository: widget.repository,
      library: widget.library,
      player: widget.player,
      downloads: widget.downloads,
      entity: resolution.primary!,
      alternates: resolution.alternates,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      textInputAction: TextInputAction.search,
                      onSubmitted: _submitQuery,
                      decoration: InputDecoration(
                        hintText: 'Artist, album, or track',
                        filled: true,
                        fillColor: scheme.surfaceContainerHighest,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(28),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: 'Library',
                    icon: const Icon(Icons.library_music_outlined),
                    onPressed: () {
                      Navigator.of(context).push<void>(
                        InstantOrAnimatedRoute<void>(
                          tokens: MotionScope.of(context),
                          builder: (_) => LibraryScreen(
                            repository: widget.repository,
                            library: widget.library,
                            player: widget.player,
                            downloads: widget.downloads,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (_statusMessage != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _statusMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ),
              ),
            Expanded(
              child: StreamBuilder<List<TrackSummary>>(
                initialData: widget.library.favoritesSync,
                stream: widget.library.watchFavorites(),
                builder: (
                  BuildContext context,
                  AsyncSnapshot<List<TrackSummary>> snap,
                ) {
                  final List<TrackSummary> favs =
                      snap.data ?? const <TrackSummary>[];
                  if (favs.isEmpty) {
                    return const SizedBox.shrink();
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: favs.length,
                    itemBuilder: (BuildContext context, int index) {
                      final TrackSummary track = favs[index];
                      return TouchPrefetchTile(
                        key: ValueKey<int>(track.trackId),
                        onPointerDownPrefetch: () =>
                            widget.repository.prefetchTrackBundle(track),
                        onTap: () => unawaited(
                          widget.player.playContext(favs, startIndex: index),
                        ),
                        onLongPress: () => unawaited(
                          showTrackActionSheet(
                            context: context,
                            track: track,
                            repository: widget.repository,
                            library: widget.library,
                            player: widget.player,
                            downloads: widget.downloads,
                          ),
                        ),
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CachedCoverImage(
                            repository: widget.repository,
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
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
