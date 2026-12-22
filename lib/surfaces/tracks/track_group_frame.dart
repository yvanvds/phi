import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/track_strip_node.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'browser/new_device_drop.dart';
import 'browser/new_device_drop_target.dart';
import 'track_column.dart';
import 'track_drop_spot.dart';
import 'track_drop_target.dart';
import 'track_node_columns.dart';

/// A group: a frame around its own column and the columns in it.
///
/// A column dropped on the left half of the group's own column goes in front of
/// the group, on the right half first in the group, and on the edge of the frame
/// last in the group. There, an instrument or a patch from the browser becomes a new
/// track in the group.
class TrackGroupFrame extends StatelessWidget {
  const TrackGroupFrame({
    required this.controller,
    required this.node,
    this.parent,
    super.key,
  });

  final TracksController controller;
  final TrackStripNode node;

  /// The group this one is in.
  final TrackStrip? parent;

  /// The room at the right of the columns, to drop a column on.
  static const double edge = 14;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(right: PhiSpacing.s1),
    child: TrackDropTarget(
      controller: controller,
      leading: TrackDropSpot(group: node.strip),
      child: NewDeviceDropTarget(
        canDrop: NewDeviceDrop.canMakeTrack,
        onDrop: (context, drag, _) => NewDeviceDrop.makeTrack(
          controller,
          drag,
          group: node.strip.address,
        ),
        child: Container(
          padding: const EdgeInsets.only(left: PhiSpacing.s0, right: edge),
          decoration: BoxDecoration(
            border: Border.all(color: PhiColors.line2),
            borderRadius: PhiRadii.all1,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TrackColumn(
                controller: controller,
                strip: node.strip,
                leading: TrackDropSpot(group: parent, before: node.strip),
                trailing: TrackDropSpot(
                  group: node.strip,
                  before: node.children.firstOrNull?.strip,
                ),
              ),
              TrackNodeColumns(
                controller: controller,
                nodes: node.children,
                group: node.strip,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
