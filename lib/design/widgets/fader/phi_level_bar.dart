import 'package:material_ui/material_ui.dart';

import '../../gestures/phi_drag_devices.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';
import 'fader_semantics.dart';

/// A thin horizontal bar that shows a level and changes it with a vertical drag:
/// up is more. Vertical like the main fader, so it does not fight a sideways
/// scroll.
///
/// [onChanged] reports each step of a drag, and the caller gives it back as
/// [level].
class PhiLevelBar extends StatefulWidget {
  const PhiLevelBar({
    required this.label,
    required this.level,
    required this.onChanged,
    required this.onChangeEnd,
    this.color = PhiColors.voice1,
    this.height = 18,
    super.key,
  });

  /// What a screen reader calls it. It is not on screen.
  final String label;

  /// The level in `[0, 1]`.
  final double level;

  final ValueChanged<double> onChanged;

  /// The drag is over: the last [onChanged] value is the final one.
  final VoidCallback onChangeEnd;

  final Color color;
  final double height;

  /// How far to drag from silence to full.
  static const double travel = 120;

  @override
  State<PhiLevelBar> createState() => _PhiLevelBarState();
}

class _PhiLevelBarState extends State<PhiLevelBar> {
  /// Where the drag is. Not read back from the widget, since several steps can
  /// arrive before it is rebuilt.
  double _dragged = 0;

  void _onUpdate(DragUpdateDetails details) {
    _dragged = (_dragged - details.delta.dy / PhiLevelBar.travel).clamp(
      0.0,
      1.0,
    );
    widget.onChanged(_dragged);
  }

  void _onStep(double level) {
    widget.onChanged(level);
    widget.onChangeEnd();
  }

  @override
  Widget build(BuildContext context) {
    return FaderSemantics(
      label: widget.label,
      value: widget.level,
      onStep: _onStep,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeUpDown,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          supportedDevices: PhiDragDevices.editing,
          onVerticalDragStart: (_) => _dragged = widget.level,
          onVerticalDragUpdate: _onUpdate,
          onVerticalDragEnd: (_) => widget.onChangeEnd(),
          child: Container(
            height: widget.height,
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: PhiColors.bg2,
              border: Border.all(color: PhiColors.line1),
              borderRadius: PhiRadii.all1,
            ),
            child: FractionallySizedBox(
              widthFactor: widget.level.clamp(0.0, 1.0),
              heightFactor: 1,
              child: ColoredBox(color: widget.color),
            ),
          ),
        ),
      ),
    );
  }
}
