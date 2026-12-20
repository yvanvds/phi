import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/devices/track_device.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import 'device_card.dart';
import 'device_drop_target.dart';
import 'device_tools.dart';

/// The cards of [devices] side by side: one section of a device line, or one
/// [chain] of a MIDI rack. A device can be dropped on either side of each card,
/// and on the room after the last one.
///
/// In a section the cards fill the height, and what does not fit scrolls inside
/// them. In a chain every card is as tall as what is in it.
class DeviceCards extends StatelessWidget {
  const DeviceCards({
    required this.controller,
    required this.track,
    required this.section,
    required this.devices,
    required this.tools,
    this.chain,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final DeviceSection section;
  final List<TrackDevice> devices;
  final DeviceTools tools;
  final RackChainLocation? chain;

  /// The room after the last card.
  static const double endWidth = 32;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: chain == null
        ? CrossAxisAlignment.stretch
        : CrossAxisAlignment.start,
    children: [
      for (final (i, device) in devices.indexed)
        DeviceDropTarget(
          key: ValueKey(device.name),
          controller: controller,
          track: track,
          section: section,
          chain: chain,
          device: device.name,
          next: devices.elementAtOrNull(i + 1)?.name,
          child: Padding(
            padding: const EdgeInsets.only(right: PhiSpacing.s1),
            child: DeviceCard(
              controller: controller,
              track: track,
              device: device,
              tools: tools,
              fillHeight: chain == null,
            ),
          ),
        ),
      DeviceDropTarget(
        controller: controller,
        track: track,
        section: section,
        chain: chain,
        child: const SizedBox(width: endWidth, height: 44),
      ),
    ],
  );
}
