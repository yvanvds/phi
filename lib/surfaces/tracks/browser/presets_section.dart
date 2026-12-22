import 'package:flutter/widgets.dart';

import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/device_preset.dart';
import '../../../domain/tracks/devices/device_catalog.dart';
import '../../../engine/state/tracks/tracks_library.dart';
import 'browser_heading.dart';
import 'browser_hint.dart';
import 'browser_model.dart';
import 'browser_row.dart';
import 'new_device_drag.dart';

/// The presets in the browser, each with the kind of device it is.
class PresetsSection extends StatelessWidget {
  const PresetsSection({
    required this.library,
    required this.model,
    required this.presets,
    super.key,
  });

  final TracksLibrary library;
  final BrowserModel model;

  /// What to show: a part of [TracksLibrary.presets] while searching.
  final List<(EntityAddress, DevicePreset)> presets;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BrowserHeading(model: model, title: BrowserModel.presets),
      if (model.isOpen(BrowserModel.presets)) ...[
        if (presets.isEmpty)
          const BrowserHint('no presets yet: press save on a device'),
        for (final (address, preset) in presets)
          BrowserRow(
            key: BrowserRow.keyFor(address),
            label: address.segments.join('.'),
            drag: NewDeviceDrag(
              section: preset.section,
              create: preset.createDevice,
              preset: address,
            ),
            note: DeviceCatalog.labelOf(preset.createDevice()),
            tooltip: '$address',
            menu: {
              'rename': () => model.renaming = address,
              'delete': () => library.delete(address),
            },
            renaming: model.renaming == address,
            onRename: (name) => library.rename(address, name),
            onRenameDone: () => model.renaming = null,
          ),
      ],
    ],
  );
}
