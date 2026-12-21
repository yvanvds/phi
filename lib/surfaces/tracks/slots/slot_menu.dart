import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/launch_quantisation.dart';
import '../../../engine/state/tracks/tracks_controller.dart';

/// The menu of a slot.
abstract final class SlotMenu {
  /// Opens it at [position], a global one, and carries out what is picked.
  /// Whether that was *rename*, which is up to the caller.
  static Future<bool> show(
    BuildContext context, {
    required Offset position,
    required TracksController controller,
    required SlotLocation slot,
  }) async {
    final cell = controller.cellOf(slot);
    final settings = cell == null ? null : controller.slotIn(cell);
    if (settings == null) return false;
    final hasClip = controller.clipAt(settings.clip) != null;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    var rename = false;
    final picked = await showMenu<VoidCallback>(
      context: context,
      color: PhiColors.bg2,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          enabled: hasClip,
          value: () => rename = true,
          child: const Text('rename clip'),
        ),
        PopupMenuItem(
          enabled: hasClip && controller.slotCountOf(settings.clip) > 1,
          value: () => controller.makeUnique(slot),
          child: const Text('make unique'),
        ),
        PopupMenuItem(
          value: () => controller.emptySlot(slot),
          child: const Text('empty'),
        ),
        const PopupMenuDivider(color: PhiColors.line2),
        CheckedPopupMenuItem(
          checked: settings.loop,
          value: () => controller.changeSlot(slot, loop: !settings.loop),
          child: const Text('loop'),
        ),
        const PopupMenuDivider(color: PhiColors.line2),
        for (final launch in LaunchQuantisation.values)
          CheckedPopupMenuItem(
            checked: settings.launch == launch,
            value: () => controller.changeSlot(slot, launch: launch),
            child: Text(_labelOf(launch)),
          ),
      ],
    );
    picked?.call();
    return rename;
  }

  static String _labelOf(LaunchQuantisation launch) => switch (launch) {
    LaunchQuantisation.bar => 'launch on the bar',
    LaunchQuantisation.beat => 'launch on the beat',
    LaunchQuantisation.none => 'launch at once',
  };
}
