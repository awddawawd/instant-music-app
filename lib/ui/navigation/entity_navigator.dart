import 'package:material_ui/material_ui.dart';

import '../../core/downloads/fake_download_manager.dart';
import '../../core/motion/motion_primitives.dart';
import '../../core/motion/motion_tokens.dart';
import '../../core/player/playback_controller.dart';
import '../../core/search/search_intent_resolver.dart';
import '../../core/sync/library_outbox.dart';
import '../../data/repositories/music_repository.dart';
import '../screens/album_screen.dart';
import '../screens/artist_screen.dart';
import '../screens/track_detail_screen.dart';

/// Navigates directly to the resolved Artist, Album, or Track destination
/// using [InstantOrAnimatedRoute] (0 ms cut in instant mode).
void openResolvedEntity({
  required BuildContext context,
  required MusicRepository repository,
  required LibraryOutboxStore library,
  required PlaybackController player,
  required FakeDownloadManager downloads,
  required ResolvedEntity entity,
  List<ResolvedEntity> alternates = const <ResolvedEntity>[],
  bool replace = false,
}) {
  final Widget page = switch (entity.kind) {
    SearchEntityKind.artist => ArtistScreen(
        repository: repository,
        library: library,
        player: player,
        downloads: downloads,
        summary: entity.artist!,
        alternates: alternates,
      ),
    SearchEntityKind.album => AlbumScreen(
        repository: repository,
        library: library,
        player: player,
        downloads: downloads,
        summary: entity.album!,
        alternates: alternates,
      ),
    SearchEntityKind.track => TrackDetailScreen(
        repository: repository,
        library: library,
        player: player,
        downloads: downloads,
        summary: entity.track!,
        alternates: alternates,
      ),
  };

  final Route<void> route = InstantOrAnimatedRoute<void>(
    tokens: MotionScope.of(context),
    builder: (_) => page,
  );
  if (replace) {
    Navigator.of(context).pushReplacement<void, void>(route);
  } else {
    Navigator.of(context).push<void>(route);
  }
}

/// Unobtrusive bottom strip shown only when search returned close alternates.
class AlternatesFooter extends StatelessWidget {
  const AlternatesFooter({
    super.key,
    required this.repository,
    required this.library,
    required this.player,
    required this.downloads,
    required this.alternates,
  });

  final MusicRepository repository;
  final LibraryOutboxStore library;
  final PlaybackController player;
  final FakeDownloadManager downloads;
  final List<ResolvedEntity> alternates;

  @override
  Widget build(BuildContext context) {
    if (alternates.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Also matching',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: alternates
                .map(
                  (ResolvedEntity alt) => ActionChip(
                    label: Text('${alt.label} · ${alt.subtitle}'),
                    onPressed: () => openResolvedEntity(
                      context: context,
                      repository: repository,
                      library: library,
                      player: player,
                      downloads: downloads,
                      entity: alt,
                      replace: true,
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}
