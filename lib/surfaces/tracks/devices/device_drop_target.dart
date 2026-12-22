import 'package:flutter/widgets.dart';

import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../browser/new_device_drag.dart';
import '../browser/new_device_drop.dart';
import '../side_drop_target.dart';
import 'device_drag.dart';

/// Takes a device dragged to another place in [section] of [track], or in a
/// [chain] of a MIDI rack on it, and a new one from the browser.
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
  Widget build(BuildContext context) => SideDropTarget<Object>(
    // A new instrument takes the place of the old one.
    sides: device != null && section != DeviceSection.instrument,
    accepts: (drag) => switch (drag) {
      DeviceDrag() => drag.track == track && drag.section == section,
      NewDeviceDrag() => drag.section == section,
      _ => false,
    },
    canDrop: (drag, {required trailing}) => switch (drag) {
      DeviceDrag() => controller.canMoveDevice(
        track,
        drag.name,
        chain: chain,
        before: trailing ? next : device,
      ),
      NewDeviceDrag() => NewDeviceDrop.canAdd(
        controller,
        drag,
        track,
        chain: chain,
      ),
      _ => false,
    },
    onDrop: (drag, {required trailing, required position}) {
      final before = trailing ? next : device;
      switch (drag) {
        case DeviceDrag():
          controller.moveDevice(track, drag.name, chain: chain, before: before);
        case NewDeviceDrag():
          NewDeviceDrop.add(
            context,
            controller,
            drag,
            track,
            chain: chain,
            before: before,
          );
      }
    },
    child: child,
  );
}
