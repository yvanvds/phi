import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_spacing.dart';
import '../../design/tokens/phi_type.dart';
import '../../design/tokens/phi_voices.dart';
import '../../design/widgets/button/phi_mini_button.dart';
import '../../design/widgets/dialog/delete_impact_dialog.dart';
import '../../design/widgets/inline_editable_text/inline_editable_text.dart';
import '../../engine/state/tracks/track_strip.dart';
import '../../engine/state/tracks/tracks_controller.dart';
import '../../engine/state/tracks/tracks_detail.dart';
import 'slots/slot_grid_scope.dart';
import 'track_color_swatches.dart';
import 'track_drag.dart';
import 'track_drag_handle.dart';

/// The top of a column: the drag handle, the colour, the name and the menu, which
/// a right-click opens too. A press on it selects the track; a click on the name
/// of the selected track renames it.
class TrackColumnHeader extends StatelessWidget {
  const TrackColumnHeader({
    required this.controller,
    required this.strip,
    super.key,
  });

  final TracksController controller;
  final TrackStrip strip;

  static const Key menuKey = Key('TrackColumnHeader.menu');

  static const Key backgroundKey = Key('TrackColumnHeader.background');

  /// The background of the selected track.
  static const Color selectedColor = PhiColors.bg4;

  Future<void> _openMenu(BuildContext context, Offset position) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final picked = await showMenu<VoidCallback>(
      context: context,
      color: PhiColors.bg2,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          enabled: false,
          child: TrackColorSwatches(
            selected: strip.payload.color,
            onPicked: (color) => controller.setColor(strip.address, color),
          ),
        ),
        PopupMenuItem(
          value: () => controller.duplicate(strip.address),
          child: const Text('duplicate'),
        ),
        PopupMenuItem(
          value: () => _delete(context),
          child: const Text('delete'),
        ),
      ],
    );
    if (context.mounted) picked?.call();
  }

  /// Deletes the track, after a warning when something still refers to it.
  Future<void> _delete(BuildContext context) async {
    final impact = controller.impactOfDeleting(strip.address);
    if (impact.hasReferrers) {
      final confirmed = await DeleteImpactDialog.show(
        context,
        title: 'delete ${strip.name}',
        message:
            '${strip.name} is still used by the items below. Deleting it also '
            'removes the sends to it.',
        referrers: [for (final referrer in impact.referrers) '$referrer'],
      );
      if (!confirmed || !context.mounted) return;
    }
    controller.delete(strip.address);
  }

  @override
  Widget build(BuildContext context) {
    final color = strip.payload.color;
    final selected = identical(controller.selected, strip);
    return Listener(
      onPointerDown: (event) {
        if (event.buttons != kPrimaryButton) return;
        // `Delete` must not empty a slot now that a track is selected.
        SlotGridScope.of(context).focus.unfocus();
        controller.select(strip);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (details) =>
            _openMenu(context, details.globalPosition),
        child: ColoredBox(
          key: backgroundKey,
          color: selected ? selectedColor : Colors.transparent,
          child: Row(
            children: [
              TrackDragHandle(
                drag: TrackDrag(strip.address, isReturn: strip.isReturn),
              ),
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.symmetric(horizontal: PhiSpacing.s1),
                decoration: BoxDecoration(
                  color: PhiVoices.colorForToken(color),
                  shape: BoxShape.circle,
                ),
              ),
              Expanded(
                child: Tooltip(
                  message: '${strip.address}',
                  child: InlineEditableText(
                    value: strip.name,
                    // While a slot is selected, a click shows the devices.
                    editable:
                        selected && controller.detail == TracksDetail.devices,
                    onChanged: (name) => controller.rename(strip.address, name),
                    overflow: TextOverflow.ellipsis,
                    style: PhiType.monoS().copyWith(
                      color: strip.muted ? PhiColors.fg3 : PhiColors.fg0,
                    ),
                  ),
                ),
              ),
              Builder(
                builder: (context) => PhiMiniButton(
                  key: menuKey,
                  label: '⋯',
                  onPressed: () {
                    final box = context.findRenderObject()! as RenderBox;
                    _openMenu(
                      context,
                      box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
