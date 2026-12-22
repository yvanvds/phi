import 'package:flutter/widgets.dart';

import '../../../domain/tracks/devices/device_choice.dart';
import '../../../domain/tracks/devices/device_section.dart';
import 'browser_heading.dart';
import 'browser_model.dart';
import 'browser_row.dart';
import 'new_device_drag.dart';

/// The devices in the browser, by type.
class DevicesSection extends StatelessWidget {
  const DevicesSection({required this.model, required this.devices, super.key});

  final BrowserModel model;

  /// What to show. A type without devices is left out.
  final Map<DeviceSection, List<DeviceChoice>> devices;

  /// The heading of the devices in [section].
  static String titleOf(DeviceSection section) => switch (section) {
    DeviceSection.midi => BrowserModel.midiEffects,
    DeviceSection.instrument => BrowserModel.instruments,
    DeviceSection.effects => BrowserModel.audioEffects,
  };

  /// On the row of the device called [label].
  static Key rowKey(DeviceSection section, String label) =>
      BrowserRow.keyFor('${section.name}.$label');

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BrowserHeading(model: model, title: BrowserModel.devices),
      if (model.isOpen(BrowserModel.devices))
        for (final MapEntry(key: section, value: choices) in devices.entries)
          if (choices.isNotEmpty) ...[
            BrowserHeading(model: model, title: titleOf(section), depth: 1),
            if (model.isOpen(titleOf(section)))
              for (final choice in choices)
                BrowserRow(
                  key: rowKey(section, choice.label),
                  label: choice.label,
                  drag: NewDeviceDrag(section: section, create: choice.create),
                  depth: 3,
                ),
          ],
    ],
  );
}
