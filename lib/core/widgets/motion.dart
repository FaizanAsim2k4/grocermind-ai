import 'package:flutter/material.dart';

/// Short UI animations (150 to 300 ms) that switch off when the person has asked for fewer
/// animations (Android "Remove animations" / "Reduce motion").
bool reduceMotion(BuildContext context) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// [normal], or zero when animations are reduced.
Duration motionDuration(BuildContext context,
        [Duration normal = const Duration(milliseconds: 250)]) =>
    reduceMotion(context) ? Duration.zero : normal;

/// Fades between a loading placeholder and the real content (or between any two states).
/// Give each state a different [key] so the switcher knows they are different.
class FadeSwitcher extends StatelessWidget {
  final Widget child;
  final Duration duration;
  const FadeSwitcher({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 250),
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: motionDuration(context, duration),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }
}

/// Fades and slides a newly added list row into place. Rows that were already there
/// (`animate: false`) appear at once.
class EntranceAnimation extends StatelessWidget {
  final bool animate;
  final Widget child;
  const EntranceAnimation({super.key, required this.animate, required this.child});

  @override
  Widget build(BuildContext context) {
    // Always the same widget, so a rebuild in the middle of the animation does not cut it off
    // or rebuild the row (a half-finished swipe would be lost). Rows that are not new start
    // at the end: zero duration, fully visible.
    final d = animate ? motionDuration(context, const Duration(milliseconds: 250)) : Duration.zero;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: d == Duration.zero ? 1 : 0, end: 1),
      duration: d,
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, (1 - t) * 12), child: child),
      ),
      child: child,
    );
  }
}
