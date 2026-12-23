import 'package:flutter/widgets.dart';

import 'slider_semantics.dart';

/// Tells a screen reader about a fader, and lets it raise and lower that fader in
/// steps (issue #749).
///
/// The [child] still does the pointer gestures. It has to leave them out of the
/// semantics tree (`GestureDetector.excludeFromSemantics`): a screen reader has no
/// position to give, so its tap or scroll would put the fader anywhere.
class FaderSemantics extends StatelessWidget {
  const FaderSemantics({
    required this.label,
    required this.value,
    required this.onStep,
    required this.child,
    super.key,
  });

  /// Which fader it is, or `null` when nothing names it.
  final String? label;

  /// Where the fader is, in `[0, 1]`.
  final double value;

  /// Called with the new value, in whole percents. One call is one whole edit, like
  /// a click on the fader. Not called for a step past either end.
  final ValueChanged<double> onStep;

  final Widget child;

  static const int stepPercent = 5;

  static int _percent(double value) => (value.clamp(0.0, 1.0) * 100).round();

  @override
  Widget build(BuildContext context) => SliderSemantics(
    label: label,
    value: value,
    stepped: (direction) =>
        (_percent(value) + direction * stepPercent).clamp(0, 100) / 100,
    format: (value) => '${_percent(value)} %',
    onStep: onStep,
    child: child,
  );
}
