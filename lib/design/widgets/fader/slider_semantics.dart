import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

/// Tells a screen reader about a control with a value on a scale, and lets it raise
/// and lower that value in steps (issue #752). [FaderSemantics] is the one for a
/// fader.
///
/// The [child] still does the pointer gestures. It has to leave them out of the
/// semantics tree (`GestureDetector.excludeFromSemantics`): a screen reader has no
/// position to give, so its tap or scroll would put the control anywhere.
///
/// Another build marks the semantics as changed only when it reads out something else,
/// so a value that moves by itself costs nothing in between (issue #753).
class SliderSemantics extends StatefulWidget {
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

  @override
  State<SliderSemantics> createState() => _SliderSemanticsState();
}

class _SliderSemanticsState extends State<SliderSemantics> {
  /// Kept as long as it says the same: a new one always counts as a change.
  SemanticsProperties? _properties;

  void _step(int direction) {
    final next = widget.stepped(direction);
    if (next != widget.value) widget.onStep(next);
  }

  SemanticsProperties _spoken() {
    final label = widget.label;
    final value = widget.format(widget.value);
    final increased = widget.format(widget.stepped(1));
    final decreased = widget.format(widget.stepped(-1));
    if (_properties case final last?
        when last.label == label &&
            last.value == value &&
            last.increasedValue == increased &&
            last.decreasedValue == decreased) {
      return last;
    }
    return _properties = SemanticsProperties(
      slider: true,
      label: label,
      value: value,
      increasedValue: increased,
      decreasedValue: decreased,
      onIncrease: () => _step(1),
      onDecrease: () => _step(-1),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics.fromProperties(
    container: true,
    properties: _spoken(),
    child: widget.child,
  );
}
