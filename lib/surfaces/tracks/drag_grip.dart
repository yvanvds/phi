import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';

/// The grip that drags [data] to a drop target, with [label] under the pointer.
class DragGrip<T extends Object> extends StatelessWidget {
  const DragGrip({required this.data, required this.label, super.key});

  final T data;
  final String label;

  static const double _size = 14;

  @override
  Widget build(BuildContext context) => Draggable<T>(
    data: data,
    dragAnchorStrategy: pointerDragAnchorStrategy,
    feedback: Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: PhiSpacing.s2,
          vertical: PhiSpacing.s1,
        ),
        decoration: BoxDecoration(
          color: PhiColors.bg3,
          border: Border.all(color: PhiColors.line2),
          borderRadius: PhiRadii.all1,
        ),
        child: Text(
          label,
          style: PhiType.monoS().copyWith(color: PhiColors.fg0),
        ),
      ),
    ),
    childWhenDragging: const Icon(
      Icons.drag_indicator,
      size: _size,
      color: PhiColors.line2,
    ),
    child: const MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Icon(Icons.drag_indicator, size: _size, color: PhiColors.fg3),
    ),
  );
}
