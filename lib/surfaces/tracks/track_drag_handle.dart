import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import 'track_drag.dart';

/// The grip that drags a column to another place, or into or out of a group.
class TrackDragHandle extends StatelessWidget {
  const TrackDragHandle({required this.drag, super.key});

  final TrackDrag drag;

  static const double _size = 14;

  @override
  Widget build(BuildContext context) => Draggable<TrackDrag>(
    data: drag,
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
          drag.address.name,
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
