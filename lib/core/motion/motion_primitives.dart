import 'package:flutter/widgets.dart';

import 'motion_tokens.dart';

/// Page route that renders an instant cut when [MotionTokens.screenDuration]
/// is [Duration.zero], and automatically fades/slides when enabled later.
class InstantOrAnimatedRoute<T> extends PageRouteBuilder<T> {
  InstantOrAnimatedRoute({
    required WidgetBuilder builder,
    required MotionTokens tokens,
    super.settings,
  }) : super(
          transitionDuration: tokens.screenDuration,
          reverseTransitionDuration: tokens.screenDuration,
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            if (tokens.screenDuration == Duration.zero) {
              return child;
            }
            final CurvedAnimation curved = CurvedAnimation(
              parent: animation,
              curve: tokens.curve,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0.04, 0),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        );
}

/// Conditional presence wrapper.
///
/// Acts as a zero-cost pass-through when [MotionTokens.presenceDuration] is
/// [Duration.zero], and switches to [AnimatedSwitcher] when motion is enabled.
class MotionPresence extends StatelessWidget {
  const MotionPresence({
    super.key,
    required this.visible,
    required this.child,
    this.placeholder = const SizedBox.shrink(),
  });

  final bool visible;
  final Widget child;
  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    final MotionTokens tokens = MotionScope.of(context);
    final Widget active = visible ? child : placeholder;
    if (tokens.presenceDuration == Duration.zero) {
      return active;
    }
    return AnimatedSwitcher(
      duration: tokens.presenceDuration,
      switchInCurve: tokens.curve,
      switchOutCurve: tokens.curve,
      child: active,
    );
  }
}

/// Shared-element wrapper (e.g., album artwork between list and detail).
///
/// Pass-through when [MotionTokens.enableHeroTransitions] is false; activates
/// Flutter's native [Hero] morph automatically when enabled later.
class MotionHero extends StatelessWidget {
  const MotionHero({
    super.key,
    required this.tag,
    required this.child,
  });

  final Object tag;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final MotionTokens tokens = MotionScope.of(context);
    if (!tokens.enableHeroTransitions) {
      return child;
    }
    return Hero(tag: tag, child: child);
  }
}
