import 'package:flutter/widgets.dart';

import '../../engine/state/tracks/tracks_controller.dart';
import 'side_drop_target.dart';
import 'track_drag.dart';
import 'track_drop_spot.dart';

/// Takes a dragged column. Its left half is the place [leading], its right half
/// [trailing]; without [trailing] all of it is [leading].
class TrackDropTarget extends StatelessWidget {
  const TrackDropTarget({
    required this.controller,
    required this.leading,
    required this.child,
    this.trailing,
    this.forReturns = false,
    super.key,
  });

  final TracksController controller;
  final TrackDropSpot leading;
  final TrackDropSpot? trailing;

  /// Whether this is among the returns. Those and the tracks do not mix.
  final bool forReturns;

  final Widget child;

  TrackDropSpot _spot({required bool trailing}) =>
      trailing ? this.trailing! : leading;

  @override
  Widget build(BuildContext context) => SideDropTarget<TrackDrag>(
    sides: trailing != null,
    accepts: (drag) => drag.isReturn == forReturns,
    canDrop: (drag, {required trailing}) {
      final spot = _spot(trailing: trailing);
      return controller.canMove(
        drag.address,
        group: spot.group?.address,
        before: spot.before?.address,
      );
    },
    onDrop: (drag, {required trailing, required position}) {
      final spot = _spot(trailing: trailing);
      controller.move(
        drag.address,
        group: spot.group?.address,
        before: spot.before?.address,
      );
    },
    child: child,
  );
}
