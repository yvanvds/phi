import 'package:flutter/widgets.dart';

import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/track_strip_node.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import 'track_column.dart';
import 'track_drop_spot.dart';
import 'track_group_frame.dart';

/// The columns of the tracks and groups directly in [group], or at the top level
/// for `null`.
class TrackNodeColumns extends StatelessWidget {
  const TrackNodeColumns({
    required this.controller,
    required this.nodes,
    this.group,
    super.key,
  });

  final TracksController controller;
  final List<TrackStripNode> nodes;
  final TrackStrip? group;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, node) in nodes.indexed)
        if (node.strip.isGroup)
          TrackGroupFrame(
            key: ObjectKey(node.strip),
            controller: controller,
            node: node,
            parent: group,
          )
        else
          TrackColumn(
            key: ObjectKey(node.strip),
            controller: controller,
            strip: node.strip,
            leading: TrackDropSpot(group: group, before: node.strip),
            trailing: TrackDropSpot(
              group: group,
              before: nodes.elementAtOrNull(i + 1)?.strip,
            ),
          ),
    ],
  );
}
