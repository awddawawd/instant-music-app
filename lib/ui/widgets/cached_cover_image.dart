import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/motion/motion_primitives.dart';
import '../../data/repositories/music_repository.dart';

/// Zero-spinner cover art widget backed by L1 memory + SQLite blob cache.
/// Wrapped in [MotionHero] so hero transitions work automatically when enabled.
class CachedCoverImage extends StatelessWidget {
  const CachedCoverImage({
    super.key,
    required this.repository,
    required this.albumId,
    required this.url,
    required this.size,
    this.sizeTag = 'medium',
    this.borderRadius = 6,
  });

  final MusicRepository repository;
  final int albumId;
  final String url;
  final double size;
  final String sizeTag;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final String key = MusicRepository.coverKey(albumId, sizeTag);
    final Uint8List? initialBytes = repository.cache.peekBlob(key)?.bytes;

    return MotionHero(
      tag: 'album-cover-$albumId',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: SizedBox(
          width: size,
          height: size,
          child: StreamBuilder<Uint8List?>(
            initialData: initialBytes,
            stream: repository.watchCover(
              albumId: albumId,
              url: url,
              sizeTag: sizeTag,
            ),
            builder: (BuildContext context, AsyncSnapshot<Uint8List?> snap) {
              final Uint8List? bytes = snap.data;
              if (bytes == null || bytes.isEmpty) {
                return ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: Icon(
                    Icons.music_note,
                    size: size * 0.45,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                );
              }
              return Image.memory(
                bytes,
                width: size,
                height: size,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              );
            },
          ),
        ),
      ),
    );
  }
}
