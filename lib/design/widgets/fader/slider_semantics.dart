import 'package:flutter/widgets.dart';

import 'stepper_semantics.dart';

/// Tells a screen reader about a control with a value on a scale, and lets it raise
/// and lower that value in steps (issue #752). `FaderSemantics` is the one for a
/// fader, and [StepperSemantics], which this is made of, the one for a control that
/// doesn't know where a step leads.
///
/// The rules of [StepperSemantics] for the [child] hold here too.
class SliderSemantics extends StatelessWidget {
  const SliderSemantics({
    required this.label,
    required this.value,
    required this.stepped,
    required this.format,
    required this.onStep,
    required this.child,
    super.key,
  });

  /// Which control it is, or `null` when nothing names it.
  final String? label;

  final double value;

  /// The value one step up (`1`) or down (`-1`), or the end of the scale.
  final double Function(int direction) stepped;

  /// How a value is read out.
  final String Function(double value) format;

  /// Called with the new value. One call is one whole edit, like a click on the
  /// control. Not called for a step past either end.
  final ValueChanged<double> onStep;

  final Widget child;

  void _step(int direction) {
    final next = stepped(direction);
    if (next != value) onStep(next);
  }

  @override
  Widget build(BuildContext context) => StepperSemantics(
    label: label,
    value: format(value),
    increased: format(stepped(1)),
    decreased: format(stepped(-1)),
    onStep: _step,
    child: child,
  );
}
