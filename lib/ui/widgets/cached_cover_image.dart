import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/motion/motion_primitives.dart';
import '../../data/repositories/music_repository.dart';

/// Zero-spinner artwork widget backed by L1 memory + SQLite blob cache.
/// Works for both square album covers and circular artist portraits.
class CachedCoverImage extends StatelessWidget {
  const CachedCoverImage({
    super.key,
    required this.repository,
    required this.albumId,
    required this.url,
    required this.size,
    this.sizeTag = 'medium',
    this.borderRadius = 6,
    this.circular = false,
    this.cacheKeyOverride,
    this.heroTagOverride,
    this.placeholderIcon = Icons.music_note,
  });

  final MusicRepository repository;
  final int albumId;
  final String url;
  final double size;
  final String sizeTag;
  final double borderRadius;
  final bool circular;
  final String? cacheKeyOverride;
  final Object? heroTagOverride;
  final IconData placeholderIcon;

  @override
  Widget build(BuildContext context) {
    final String key =
        cacheKeyOverride ?? MusicRepository.coverKey(albumId, sizeTag);
    final Uint8List? initialBytes = repository.cache.peekBlob(key)?.bytes;
    final Object heroTag = heroTagOverride ?? 'album-cover-$albumId';

    final Widget content = SizedBox(
      width: size,
      height: size,
      child: StreamBuilder<Uint8List?>(
        initialData: initialBytes,
        stream: repository.watchArtwork(cacheKey: key, url: url),
        builder: (BuildContext context, AsyncSnapshot<Uint8List?> snap) {
          final Uint8List? bytes = snap.data;
          if (bytes == null || bytes.isEmpty) {
            return ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Icon(
                placeholderIcon,
                size: size * 0.4,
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
    );

    return MotionHero(
      tag: heroTag,
      child: circular
          ? ClipOval(child: content)
          : ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius),
              child: content,
            ),
    );
  }
}
