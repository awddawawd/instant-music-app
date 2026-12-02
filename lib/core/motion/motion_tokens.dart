import 'package:flutter/widgets.dart';

/// Centralized motion configuration.
///
/// Start with [MotionTokens.instant] so the app runs with zero animations and
/// zero animation overhead. Later, switch to [MotionTokens.standard] (or custom
/// curves/durations) in a single place without touching screens or data code.
@immutable
class MotionTokens {
  const MotionTokens({
    required this.screenDuration,
    required this.presenceDuration,
    required this.listItemDuration,
    required this.pressDuration,
    required this.enableHeroTransitions,
    this.curve = Curves.easeOutCubic,
  });

  /// Zero-animation preset: instant cuts, pass-through wrappers, no tickers.
  static const MotionTokens instant = MotionTokens(
    screenDuration: Duration.zero,
    presenceDuration: Duration.zero,
    listItemDuration: Duration.zero,
    pressDuration: Duration.zero,
    enableHeroTransitions: false,
    curve: Curves.linear,
  );

  /// Drop-in animated preset for when you decide to enable motion later.
  static const MotionTokens standard = MotionTokens(
    screenDuration: Duration(milliseconds: 220),
    presenceDuration: Duration(milliseconds: 160),
    listItemDuration: Duration(milliseconds: 180),
    pressDuration: Duration(milliseconds: 90),
    enableHeroTransitions: true,
    curve: Curves.easeOutCubic,
  );

  final Duration screenDuration;
  final Duration presenceDuration;
  final Duration listItemDuration;
  final Duration pressDuration;
  final bool enableHeroTransitions;
  final Curve curve;

  bool get isInstant =>
      screenDuration == Duration.zero &&
      presenceDuration == Duration.zero &&
      listItemDuration == Duration.zero &&
      pressDuration == Duration.zero &&
      !enableHeroTransitions;
}

/// Provides [MotionTokens] down the widget tree and automatically respects
/// the OS accessibility "Reduce Motion" / "Remove Animations" setting.
class MotionScope extends InheritedWidget {
  const MotionScope({
    super.key,
    required this.tokens,
    required super.child,
  });

  final MotionTokens tokens;

  static MotionTokens of(BuildContext context) {
    final bool osDisableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (osDisableAnimations) {
      return MotionTokens.instant;
    }
    final MotionScope? scope =
        context.dependOnInheritedWidgetOfExactType<MotionScope>();
    return scope?.tokens ?? MotionTokens.instant;
  }

  @override
  bool updateShouldNotify(MotionScope oldWidget) => tokens != oldWidget.tokens;
}
