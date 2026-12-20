import 'package:flutter/widgets.dart';

import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../side_drop_target.dart';
import 'device_drag.dart';

/// Takes a device dragged to another place in [section] of [track], or in a
/// [chain] of a MIDI rack on it.
///
/// With a [device], its left half is the place in front of it, and its right
/// half the one in front of [next]. Without, it is the last place.
class DeviceDropTarget extends StatelessWidget {
  const DeviceDropTarget({
    required this.controller,
    required this.track,
    required this.section,
    required this.child,
    this.chain,
    this.device,
    this.next,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final DeviceSection section;
  final RackChainLocation? chain;
  final String? device;
  final String? next;
  final Widget child;

  @override
  Widget build(BuildContext context) => SideDropTarget<DeviceDrag>(
    sides: device != null,
    accepts: (drag) => drag.track == track && drag.section == section,
    canDrop: (drag, {required trailing}) => controller.canMoveDevice(
      track,
      drag.name,
      chain: chain,
      before: trailing ? next : device,
    ),
    onDrop: (drag, {required trailing}) => controller.moveDevice(
      track,
      drag.name,
      chain: chain,
      before: trailing ? next : device,
    ),
    child: child,
  );
}
