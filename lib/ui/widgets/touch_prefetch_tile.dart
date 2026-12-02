import 'package:material_ui/material_ui.dart';

/// Mobile replacement for desktop hover prefetching.
///
/// Fires [onPointerDownPrefetch] the instant a finger touches the tile
/// (~80-150 ms head start before tap-up navigation/playback).
class TouchPrefetchTile extends StatelessWidget {
  const TouchPrefetchTile({
    super.key,
    required this.onTap,
    required this.onPointerDownPrefetch,
    required this.child,
    this.onLongPress,
  });

  final VoidCallback onTap;
  final VoidCallback onPointerDownPrefetch;
  final VoidCallback? onLongPress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => onPointerDownPrefetch(),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        splashFactory: NoSplash.splashFactory,
        child: child,
      ),
    );
  }
}
