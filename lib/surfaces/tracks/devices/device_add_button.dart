import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/button/phi_mini_button.dart';
import '../../../design/widgets/dialog/confirm_dialog.dart';
import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_catalog.dart';
import '../../../domain/tracks/devices/device_choice.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/edit/patch_effects.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../engine/state/tracks/tracks_controller.dart';

/// The `+` that adds a device to [section] of [track], or to a [chain] of a MIDI
/// rack on it, from a menu of what fits there ([DeviceCatalog]). It asks first
/// when a patch would leave the place where it is an effect now.
class DeviceAddButton extends StatelessWidget {
  const DeviceAddButton({
    required this.controller,
    required this.track,
    required this.section,
    this.chain,
    this.customTransforms,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final DeviceSection section;
  final RackChainLocation? chain;
  final CustomTransformRegistry? customTransforms;

  /// On the button of a section, or of a rack chain.
  static Key keyFor(DeviceSection section, {RackChainLocation? chain}) =>
      Key('DeviceAddButton.${chain ?? section.name}');

  Future<void> _openMenu(BuildContext context) async {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final corner = button.localToGlobal(
      button.size.bottomLeft(Offset.zero),
      ancestor: overlay,
    );
    final choices = DeviceCatalog.forSection(
      section,
      customTransforms: customTransforms,
      patches: controller.patchesFor(track),
    );
    final picked = await showMenu<DeviceChoice>(
      context: context,
      color: PhiColors.bg2,
      position: RelativeRect.fromRect(
        corner & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        for (final (i, choice) in choices.indexed) ...[
          if (choice.group != null &&
              (i == 0 || choices[i - 1].group != choice.group))
            PopupMenuItem(
              enabled: false,
              height: 22,
              child: Text(
                choice.group!.toUpperCase(),
                style: PhiType.caption(),
              ),
            ),
          PopupMenuItem(
            value: choice,
            height: 30,
            child: Text(
              choice.label,
              style: PhiType.monoS().copyWith(color: PhiColors.fg0),
            ),
          ),
        ],
      ],
    );
    if (picked == null) return;
    final device = picked.create();
    final patch = PatchEffects.patchOf(device);
    final place = patch == null ? null : controller.placeOfPatchEffect(patch);
    if (place != null) {
      if (!context.mounted) return;
      final from = place.segments.join('.');
      final confirmed = await ConfirmDialog.show(
        context,
        title: 'move patch',
        message:
            '${patch!.segments.join('.')} is an effect on $from. Using it on '
            '${track.segments.join('.')} removes it from $from.',
        confirmLabel: 'move',
      );
      if (!confirmed) return;
    }
    controller.addDevice(track, device, chain: chain);
  }

  @override
  Widget build(BuildContext context) => PhiMiniButton(
    label: '+',
    tooltip: switch (section) {
      DeviceSection.midi => 'Add a MIDI effect',
      DeviceSection.instrument => 'Choose the instrument',
      DeviceSection.effects => 'Add an audio effect',
    },
    onPressed: () => _openMenu(context),
  );
}
