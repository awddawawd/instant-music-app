import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/downloads/fake_download_manager.dart';
import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/player/playback_controller.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/models/music_models.dart';
import '../../data/repositories/music_repository.dart';
import '../screens/artist_screen.dart';
import '../widgets/cached_cover_image.dart';
import '../widgets/download_status_icon.dart';
import '../widgets/track_action_sheet.dart';
import 'queue_sheet.dart';

/// Full-screen minimalist Spotify-style Now Playing screen.
class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({
    super.key,
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
    required this.isOpenNotifier,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;
  final ValueNotifier<bool> isOpenNotifier;

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  double? _scrubValue;

  @override
  void initState() {
    super.initState();
    widget.isOpenNotifier.value = true;
  }

  @override
  void dispose() {
    widget.isOpenNotifier.value = false;
    super.dispose();
  }

  static String _fmt(Duration d) {
    final int total = d.inSeconds.clamp(0, 35999);
    final int m = total ~/ 60;
    final int s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return StreamBuilder<PlaybackState>(
      initialData: widget.player.state,
      stream: widget.player.stateStream,
      builder: (BuildContext context, AsyncSnapshot<PlaybackState> snap) {
        final PlaybackState st = snap.data ?? widget.player.state;
        final TrackSummary? track = st.currentTrack;

        if (track == null) {
          return Scaffold(
            appBar: AppBar(backgroundColor: Colors.transparent, elevation: 0),
            body: const Center(child: Text('Nothing playing')),
          );
        }

        final double sliderMax =
            st.duration.inMilliseconds > 0 ? st.duration.inMilliseconds.toDouble() : 1.0;
        final double sliderVal =
            (_scrubValue ?? st.position.inMilliseconds.toDouble())
                .clamp(0.0, sliderMax);
        final Duration displayPos = Duration(milliseconds: sliderVal.round());

        return Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 28),
              onPressed: () => Navigator.of(context).pop(),
            ),
            actions: <Widget>[
              IconButton(
                tooltip: 'Queue',
                icon: const Icon(Icons.queue_music),
                onPressed: () => unawaited(
                  showQueueSheet(
                    context: context,
                    repository: widget.repository,
                    player: widget.player,
                  ),
                ),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 28, 24),
              child: Column(
                children: <Widget>[
                  Expanded(
                    child: Center(
                      child: LayoutBuilder(
                        builder: (BuildContext context, BoxConstraints c) {
                          final double artSize =
                              (c.maxWidth < c.maxHeight ? c.maxWidth : c.maxHeight)
                                  .clamp(180.0, 320.0);
                          return CachedCoverImage(
                            repository: widget.repository,
                            albumId: track.albumId,
                            url: track.coverXlUrl,
                            size: artSize,
                            sizeTag: 'xl',
                            borderRadius: 12,
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 2),
                            GestureDetector(
                              onTap: track.artistId > 0
                                  ? () {
                                      final ArtistSummary artist = ArtistSummary(
                                        artistId: track.artistId,
                                        name: track.artistName,
                                        fanCount: 0,
                                        albumCount: 0,
                                        pictureMediumUrl: '',
                                        pictureXlUrl: '',
                                      );
                                      widget.repository
                                          .prefetchArtistBundle(artist);
                                      Navigator.of(context).push<void>(
                                        InstantOrAnimatedRoute<void>(
                                          tokens: MotionScope.of(context),
                                          builder: (_) => ArtistScreen(
                                            repository: widget.repository,
                                            library: widget.library,
                                            player: widget.player,
                                            downloads: widget.downloads,
                                            summary: artist,
                                          ),
                                        ),
                                      );
                                    }
                                  : null,
                              child: Text(
                                track.artistName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .bodyMedium
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ),
                          ],
                        ),
                      ),
                      DownloadStatusButton(
                        downloads: widget.downloads,
                        track: track,
                        size: 22,
                      ),
                      StreamBuilder<Set<int>>(
                        initialData: widget.library.favoriteIdsSync,
                        stream: widget.library.watchFavoriteIds(),
                        builder: (
                          BuildContext context,
                          AsyncSnapshot<Set<int>> favSnap,
                        ) {
                          final bool isFav = (favSnap.data ??
                                  widget.library.favoriteIdsSync)
                              .contains(track.trackId);
                          return IconButton(
                            icon: Icon(
                              isFav ? Icons.favorite : Icons.favorite_border,
                              color: isFav ? Colors.redAccent : null,
                            ),
                            onPressed: () =>
                                unawaited(widget.library.toggleFavorite(track)),
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 14),
                    ),
                    child: Slider(
                      value: sliderVal,
                      max: sliderMax,
                      onChanged: (double v) => setState(() => _scrubValue = v),
                      onChangeEnd: (double v) {
                        setState(() => _scrubValue = null);
                        unawaited(
                          widget.player.seek(Duration(milliseconds: v.round())),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(
                          _fmt(displayPos),
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        Text(
                          _fmt(st.duration),
                          style: Theme.of(context)
                              .textTheme
                              .labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      IconButton(
                        tooltip: 'Shuffle',
                        icon: Icon(
                          Icons.shuffle,
                          color: st.shuffleEnabled
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        onPressed: widget.player.toggleShuffle,
                      ),
                      IconButton(
                        iconSize: 34,
                        icon: const Icon(Icons.skip_previous_rounded),
                        onPressed: () => unawaited(widget.player.skipPrevious()),
                      ),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          shape: const CircleBorder(),
                          padding: const EdgeInsets.all(16),
                        ),
                        onPressed: () =>
                            unawaited(widget.player.togglePlayPause()),
                        child: Icon(
                          st.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 32,
                        ),
                      ),
                      IconButton(
                        iconSize: 34,
                        icon: const Icon(Icons.skip_next_rounded),
                        onPressed: () => unawaited(widget.player.skipNext()),
                      ),
                      IconButton(
                        tooltip: 'Repeat',
                        icon: Icon(
                          st.repeatMode == PlayerRepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          color: st.repeatMode != PlayerRepeatMode.off
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        onPressed: widget.player.cycleRepeatMode,
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      IconButton(
                        tooltip: 'Add to playlist',
                        icon: const Icon(Icons.playlist_add, size: 22),
                        onPressed: () => unawaited(
                          showPlaylistPickerSheet(
                            context: context,
                            library: widget.library,
                            track: track,
                          ),
                        ),
                      ),
                      Text(
                        st.sourceMode == PlaybackSourceMode.preview
                            ? '30s preview'
                            : 'Simulated',
                        style: Theme.of(context)
                            .textTheme
                            .labelSmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                      IconButton(
                        tooltip: 'Queue',
                        icon: const Icon(Icons.format_list_bulleted, size: 22),
                        onPressed: () => unawaited(
                          showQueueSheet(
                            context: context,
                            repository: widget.repository,
                            player: widget.player,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
