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
import 'now_playing_screen.dart';

/// Persistent bottom mini-player visible across all screens once a track is
/// loaded, and hidden automatically while [NowPlayingScreen] is open.
class MiniPlayerBar extends StatelessWidget {
  const MiniPlayerBar({
    super.key,
    required this.navigatorKey,
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
    required this.nowPlayingOpen,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;
  final ValueNotifier<bool> nowPlayingOpen;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: nowPlayingOpen,
      builder: (BuildContext context, bool isHidden, _) {
        if (isHidden) {
          return const SizedBox.shrink();
        }
        return StreamBuilder<PlaybackState>(
          initialData: player.state,
          stream: player.stateStream,
          builder: (BuildContext context, AsyncSnapshot<PlaybackState> snap) {
            final PlaybackState st = snap.data ?? player.state;
            final TrackSummary? track = st.currentTrack;
            if (track == null) {
              return const SizedBox.shrink();
            }

            final ColorScheme scheme = Theme.of(context).colorScheme;
            return Material(
              color: scheme.surfaceContainerHigh,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    LinearProgressIndicator(
                      value: st.progress,
                      minHeight: 2,
                      backgroundColor: scheme.surfaceContainerHighest,
                    ),
                    InkWell(
                      splashFactory: NoSplash.splashFactory,
                      onTap: () {
                        final NavigatorState? nav = navigatorKey.currentState;
                        if (nav == null) {
                          return;
                        }
                        nav.push<void>(
                          InstantOrAnimatedRoute<void>(
                            tokens: MotionScope.of(context),
                            builder: (_) => NowPlayingScreen(
                              repository: repository,
                              library: library,
                              player: player,
                              downloads: downloads,
                              isOpenNotifier: nowPlayingOpen,
                            ),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                        child: Row(
                          children: <Widget>[
                            CachedCoverImage(
                              repository: repository,
                              albumId: track.albumId,
                              url: track.coverMediumUrl,
                              size: 42,
                              borderRadius: 6,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.bodyMedium,
                                  ),
                                  Text(
                                    track.artistName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                st.isPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                              onPressed: () =>
                                  unawaited(player.togglePlayPause()),
                            ),
                            IconButton(
                              icon: const Icon(Icons.skip_next_rounded),
                              onPressed: () => unawaited(player.skipNext()),
                            ),
                          ],
                        ),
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
  }
}
