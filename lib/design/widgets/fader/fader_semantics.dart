import 'package:flutter/widgets.dart';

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

  int get _percent => (value.clamp(0.0, 1.0) * 100).round();

  int _stepped(int by) => (_percent + by).clamp(0, 100);

  void _step(int by) {
    final next = _stepped(by) / 100;
    if (next != value) onStep(next);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    slider: true,
    label: label,
    value: '$_percent %',
    increasedValue: '${_stepped(stepPercent)} %',
    decreasedValue: '${_stepped(-stepPercent)} %',
    onIncrease: () => _step(stepPercent),
    onDecrease: () => _step(-stepPercent),
    child: child,
  );
}
