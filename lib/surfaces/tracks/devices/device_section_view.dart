import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/devices/track_device.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import 'device_add_button.dart';
import 'device_cards.dart';
import 'device_tools.dart';

/// One section of a device line: its title with the `+`, and its devices.
class DeviceSectionView extends StatelessWidget {
  const DeviceSectionView({
    required this.controller,
    required this.track,
    required this.section,
    required this.devices,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final DeviceSection section;
  final List<TrackDevice> devices;
  final DeviceTools tools;

  /// On [section] of the device line.
  static Key keyFor(DeviceSection section) =>
      Key('DeviceSectionView.${section.name}');

  static const double _minWidth = 140;

  String get _title => switch (section) {
    DeviceSection.midi => 'MIDI EFFECTS',
    DeviceSection.instrument => 'INSTRUMENT',
    DeviceSection.effects => 'AUDIO EFFECTS',
  };

  @override
  Widget build(BuildContext context) => Container(
    key: keyFor(section),
    constraints: const BoxConstraints(minWidth: _minWidth),
    padding: const EdgeInsets.symmetric(horizontal: PhiSpacing.s2),
    decoration: const BoxDecoration(
      border: Border(right: BorderSide(color: PhiColors.line1)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_title, style: PhiType.caption()),
            const SizedBox(width: PhiSpacing.s1),
            DeviceAddButton(
              key: DeviceAddButton.keyFor(section),
              controller: controller,
              track: track,
              section: section,
              customTransforms: tools.customTransforms,
            ),
          ],
        ),
        const SizedBox(height: PhiSpacing.s1),
        Expanded(
          child: DeviceCards(
            controller: controller,
            track: track,
            section: section,
            devices: devices,
            tools: tools,
          ),
        ),
      ],
    ),
  );
}
