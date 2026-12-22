import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_voices.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/edit/slot_cell.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../../engine/state/tracks/track_strip.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import 'slot_cell_view.dart';
import 'slot_grid_scope.dart';
import 'slot_recording.dart';
import 'slot_rows.dart';

/// The slots of one track, one per row.
class TrackSlots extends StatelessWidget {
  const TrackSlots({required this.controller, required this.strip, super.key});

  final TracksController controller;
  final TrackStrip strip;

  EntityAddress? _clipIn(SlotCell? cell) =>
      cell == null ? null : controller.slotIn(cell)?.clip;

  SlotRecording? _recordingOf(TrackSlot? slot) {
    final live = controller.live;
    if (live.input.armed != strip.address) return null;
    final isRecorded =
        slot != null &&
        live.recorder.slot == SlotLocation(strip.address, slot.id);
    if (!isRecorded) return SlotRecording.ready;
    return live.recorder.isRecording
        ? SlotRecording.recording
        : SlotRecording.waiting;
  }

  @override
  Widget build(BuildContext context) {
    final scope = SlotGridScope.of(context);
    final player = controller.live.players.at(strip.address);
    final track = strip.payload as Track;
    final missingDomain = controller.hasDomain(track) ? null : track.domain;
    final color = PhiVoices.colorForToken(track.color);
    return ListenableBuilder(
      listenable: Listenable.merge([
        player,
        controller.live.input,
        controller.live.recorder,
        scope.hovered,
        scope.fileOver,
        scope.renaming,
      ]),
      builder: (context, _) {
        final hovered = _clipIn(scope.hovered.value);
        final selected = _clipIn(controller.selectedCell);
        return SlotRows(
          rowCount: controller.slotRows,
          rowBuilder: (context, row) {
            final cell = SlotCell(strip.address, row);
            final slot = controller.slotIn(cell);
            final isPlaying = slot != null && player?.playing?.id == slot.id;
            return SlotCellView(
              key: SlotCellView.keyFor(cell),
              controller: controller,
              cell: cell,
              color: color,
              highlighted:
                  slot != null &&
                  (slot.clip == hovered || slot.clip == selected) &&
                  controller.slotCountOf(slot.clip) > 1,
              fileOver: scope.fileOver.value == cell,
              queued: slot != null && player?.queued?.id == slot.id,
              position: isPlaying ? player?.coarsePosition : null,
              recording: _recordingOf(slot),
              missingDomain: missingDomain,
            );
          },
        );
      },
    );
  }
}
