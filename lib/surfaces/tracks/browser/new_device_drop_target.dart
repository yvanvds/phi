import 'package:flutter/widgets.dart';

import '../../../domain/tracks/devices/device_section.dart';
import '../side_drop_target.dart';
import 'new_device_drag.dart';

/// Takes a device from the browser anywhere on [child], unless something in
/// [child] takes it first. A frame shows that it can be let go here.
class NewDeviceDropTarget extends StatelessWidget {
  const NewDeviceDropTarget({
    required this.canDrop,
    required this.onDrop,
    required this.child,
    this.section,
    super.key,
  });

  /// Which devices it takes, or `null` for all. The target around this one gets the
  /// others.
  final DeviceSection? section;

  /// Whether a drop would do anything. If not, it is still taken, and does nothing.
  final bool Function(NewDeviceDrag drag) canDrop;

  /// Carries out a drop at `position`, a global one.
  final void Function(BuildContext context, NewDeviceDrag drag, Offset position)
  onDrop;

  final Widget child;

  @override
  Widget build(BuildContext context) => SideDropTarget<NewDeviceDrag>(
    sides: false,
    accepts: (drag) => section == null || drag.section == section,
    canDrop: (drag, {required trailing}) => canDrop(drag),
    onDrop: (drag, {required trailing, required position}) =>
        onDrop(context, drag, position),
    child: child,
  );
}
