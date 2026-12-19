import 'package:flutter/widgets.dart';

import 'drag_grip.dart';
import 'track_drag.dart';

/// The grip that drags a column to another place, or into or out of a group.
class TrackDragHandle extends StatelessWidget {
  const TrackDragHandle({required this.drag, super.key});

  final TrackDrag drag;

  @override
  Widget build(BuildContext context) =>
      DragGrip<TrackDrag>(data: drag, label: drag.address.name);
}
