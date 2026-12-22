import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/devices/instrument_device.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../engine/state/tracks/track_strip.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../devices/patch_move_prompt.dart';
import 'new_device_drag.dart';

/// What dropping a [NewDeviceDrag] does (design `docs/design/tracks.md` §7).
abstract final class NewDeviceDrop {
  /// Whether [add] would do anything: the device fits there, and is not a patch
  /// that is an effect on [track] already.
  static bool canAdd(
    TracksController controller,
    NewDeviceDrag drag,
    EntityAddress track, {
    RackChainLocation? chain,
  }) {
    final patch = drag.patch;
    return controller.acceptsDevice(track, drag.section, chain: chain) &&
        (patch == null || controller.placeOfPatchEffect(patch) != track);
  }

  /// Adds the device to [track], in front of the device [before] or last in its
  /// section or [chain]. It asks first when a patch would leave another place.
  static Future<void> add(
    BuildContext context,
    TracksController controller,
    NewDeviceDrag drag,
    EntityAddress track, {
    RackChainLocation? chain,
    String? before,
  }) async {
    if (!canAdd(controller, drag, track, chain: chain)) return;
    final device = drag.create();
    if (!await PatchMovePrompt.confirm(context, controller, device, track)) {
      return;
    }
    if (drag.preset case final preset?) {
      controller.addPreset(track, preset, chain: chain, before: before);
    } else {
      controller.addDevice(track, device, chain: chain, before: before);
    }
  }

  /// Whether [onColumn] would do anything.
  static bool canDropOnColumn(
    TracksController controller,
    NewDeviceDrag drag,
    TrackStrip strip,
  ) => drag.patch != null || canAdd(controller, drag, strip.address);

  /// Adds the device to the track of [strip], and shows its devices. For a patch, a
  /// menu at [position], a global one, asks whether it is an effect there or makes
  /// its sound there.
  static Future<void> onColumn(
    BuildContext context,
    TracksController controller,
    NewDeviceDrag drag,
    TrackStrip strip,
    Offset position,
  ) async {
    if (!canDropOnColumn(controller, drag, strip)) return;
    final patch = drag.patch;
    if (patch != null) {
      final asEffect = await _askRole(
        context,
        position,
        canBeEffect: canAdd(controller, drag, strip.address),
        canBeSource: controller.sourcePlaceOf(patch) != strip.address,
      );
      if (asEffect == null) return;
      if (!asEffect) return controller.placePatch(patch, strip.address);
      if (!context.mounted) return;
    }
    controller.select(strip);
    await add(context, controller, drag, strip.address);
  }

  static Future<bool?> _askRole(
    BuildContext context,
    Offset position, {
    required bool canBeEffect,
    required bool canBeSource,
  }) {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    return showMenu<bool>(
      context: context,
      color: PhiColors.bg2,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          enabled: canBeEffect,
          value: true,
          child: const Text('use as an effect'),
        ),
        PopupMenuItem(
          enabled: canBeSource,
          value: false,
          child: const Text('play here'),
        ),
      ],
    );
  }

  /// Whether a new track can be made for it: an instrument plays there, and a patch
  /// makes its sound there. An effect alone has nothing to work on.
  static bool canMakeTrack(NewDeviceDrag drag) =>
      drag.patch != null || drag.section == DeviceSection.instrument;

  /// Makes a new track for it, last in [group] or at the top level.
  static void makeTrack(
    TracksController controller,
    NewDeviceDrag drag, {
    EntityAddress? group,
  }) {
    if (drag.patch case final patch?) {
      return controller.addTrackForPatch(patch, group: group);
    }
    if (drag.create() case final InstrumentDevice instrument) {
      controller.addTrackWith(instrument, group: group);
    }
  }
}
