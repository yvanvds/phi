import 'package:flutter/widgets.dart';

import '../../../domain/fx/fx_definition.dart';
import '../../../domain/fx/fx_kind.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/devices/effect_device.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import 'browser_heading.dart';
import 'browser_hint.dart';
import 'browser_model.dart';
import 'browser_row.dart';
import 'new_device_drag.dart';

/// The patches in the browser, each with where it is used: `fx bass` when it is an
/// effect there, `src bass` when it makes its sound there.
class PatchesSection extends StatelessWidget {
  const PatchesSection({
    required this.controller,
    required this.model,
    required this.patches,
    this.openPatch,
    super.key,
  });

  final TracksController controller;
  final BrowserModel model;

  /// What to show.
  final List<EntityAddress> patches;

  /// Shows a patch in the Patcher. `null` disables that.
  final ValueChanged<EntityAddress>? openPatch;

  static const String openLabel = 'open in Patcher';

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      BrowserHeading(model: model, title: BrowserModel.patches),
      if (model.isOpen(BrowserModel.patches)) ...[
        if (patches.isEmpty)
          const BrowserHint('no patches yet: make one in the Patcher'),
        for (final patch in patches) _row(patch),
      ],
    ],
  );

  Widget _row(EntityAddress patch) {
    final effect = controller.placeOfPatchEffect(patch)?.segments.join('.');
    final source = controller.sourcePlaceOf(patch)?.segments.join('.');
    final openPatch = this.openPatch;
    return BrowserRow(
      key: BrowserRow.keyFor(patch),
      label: patch.segments.join('.'),
      drag: NewDeviceDrag(
        section: DeviceSection.effects,
        patch: patch,
        create: () => EffectDevice(
          FxDefinition(kind: FxKind.patcherInsert, patch: patch),
          name: patch.name,
        ),
      ),
      note: effect == null && source == null
          ? null
          : [
              if (effect != null) 'fx $effect',
              if (source != null) 'src $source',
            ].join(' · '),
      tooltip: [
        '$patch',
        if (effect != null) 'an effect on $effect',
        if (source != null) 'plays on $source',
      ].join('\n'),
      menu: {openLabel: openPatch == null ? null : () => openPatch(patch)},
    );
  }
}
