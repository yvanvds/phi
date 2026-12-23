import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

/// Tells a screen reader about a control with a value, and lets it raise and lower
/// that value one step at a time (issue #754). `SliderSemantics` is the one for a
/// control that knows its own scale.
///
/// Every step reaches [onStep], also when [increased] or [decreased] says that it
/// changes nothing: those two are only read out.
///
/// The [child] still does the pointer gestures. It has to leave them out of the
/// semantics tree (`GestureDetector.excludeFromSemantics`): a screen reader has no
/// position to give, so its tap or scroll would put the control anywhere.
///
/// Another build marks the semantics as changed only when it reads out something else,
/// so a value that moves by itself costs nothing in between (issue #753).
class StepperSemantics extends StatefulWidget {
  const StepperSemantics({
    required this.label,
    required this.value,
    required this.increased,
    required this.decreased,
    required this.onStep,
    required this.child,
    super.key,
  });

  /// Which control it is, or `null` when nothing names it.
  final String? label;

  /// The value, as it is read out.
  final String value;

  /// What [value] should be after a step up.
  final String increased;

  /// What [value] should be after a step down.
  final String decreased;

  /// Called for each step, up (`1`) or down (`-1`).
  final ValueChanged<int> onStep;

  final Widget child;

  @override
  State<StepperSemantics> createState() => _StepperSemanticsState();
}

class _StepperSemanticsState extends State<StepperSemantics> {
  /// Kept as long as it says the same: a new one always counts as a change.
  SemanticsProperties? _properties;

  SemanticsProperties _spoken() {
    if (_properties case final last?
        when last.label == widget.label &&
            last.value == widget.value &&
            last.increasedValue == widget.increased &&
            last.decreasedValue == widget.decreased) {
      return last;
    }
    return _properties = SemanticsProperties(
      slider: true,
      label: widget.label,
      value: widget.value,
      increasedValue: widget.increased,
      decreasedValue: widget.decreased,
      onIncrease: () => widget.onStep(1),
      onDecrease: () => widget.onStep(-1),
    );
  }

  @override
  Widget build(BuildContext context) => Semantics.fromProperties(
    container: true,
    properties: _spoken(),
    child: widget.child,
  );
}
