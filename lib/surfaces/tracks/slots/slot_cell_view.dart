import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/edit/slot_cell.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../browser/clip_drag.dart';
import '../press_focus.dart';
import 'clip_slot.dart';
import 'empty_slot.dart';
import 'slot_drag.dart';
import 'slot_grid_scope.dart';
import 'slot_menu.dart';
import 'slot_recording.dart';

/// One row of a track. A press selects it, a right-click opens the menu of its
/// slot, and a slot or a clip from the browser can be dropped on it. A `SlotGrid`
/// finds it by its [MetaData] when a MIDI file is dropped there.
class SlotCellView extends StatefulWidget {
  const SlotCellView({
    required this.controller,
    required this.cell,
    required this.color,
    required this.highlighted,
    required this.fileOver,
    required this.queued,
    required this.position,
    required this.recording,
    required this.missingDomain,
    super.key,
  });

  final TracksController controller;
  final SlotCell cell;

  /// The colour of the track.
  final Color color;

  /// Whether another slot on the same clip is selected or under the pointer.
  final bool highlighted;

  /// Whether a MIDI file from the desktop is dragged over it.
  final bool fileOver;

  final bool queued;

  /// Where in the clip the slot plays, in beats. `null` while it does not.
  final ValueListenable<double>? position;

  /// `null` on a track that is not armed.
  final SlotRecording? recording;

  /// The time domain of the track when that is gone, or else `null`.
  final EntityAddress? missingDomain;

  /// On the row [cell].
  static Key keyFor(SlotCell cell) => Key('SlotCell.$cell');

  @override
  State<SlotCellView> createState() => _SlotCellViewState();
}

class _SlotCellViewState extends State<SlotCellView> {
  late bool _selected = _isSelected;

  TracksController get _controller => widget.controller;

  bool get _isSelected => _controller.selectedCell == widget.cell;

  @override
  void didUpdateWidget(SlotCellView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasSelected = _selected;
    _selected = _isSelected;
    if (_selected && !wasSelected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollIntoView());
    }
  }

  void _scrollIntoView() {
    for (final policy in const [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      if (mounted) Scrollable.ensureVisible(context, alignmentPolicy: policy);
    }
  }

  void _select() {
    SlotGridScope.of(context).focus.requestAfterPress();
    _controller.selectCell(widget.cell);
  }

  void _record() {
    SlotGridScope.of(context).focus.requestFocus();
    _controller.toggleRecording(widget.cell);
  }

  Future<void> _openMenu(SlotLocation slot, Offset position) async {
    final scope = SlotGridScope.of(context);
    final rename = await SlotMenu.show(
      context,
      position: position,
      controller: _controller,
      slot: slot,
    );
    if (!mounted) return;
    rename ? scope.renaming.value = slot : scope.focus.requestFocus();
  }

  void _endRename() => SlotGridScope.of(context).renaming.value = null;

  /// Gives the keys back to the slots. Not when a click elsewhere ended the rename:
  /// the keys are not for the slots then.
  void _onRenameSubmitted() {
    final scope = SlotGridScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Unless something else took the focus since.
      if (mounted && FocusManager.instance.primaryFocus is FocusScopeNode) {
        scope.focus.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = SlotGridScope.of(context);
    final cell = widget.cell;
    return MouseRegion(
      onEnter: (_) => scope.hovered.value = cell,
      onExit: (_) {
        if (scope.hovered.value == cell) scope.hovered.value = null;
      },
      child: DragTarget<Object>(
        onWillAcceptWithDetails: (details) => switch (details.data) {
          SlotDrag(:final slot) => _controller.canDropSlot(slot, cell),
          ClipDrag(:final address) => _controller.canPlaceClip(address, cell),
          _ => false,
        },
        onAcceptWithDetails: (details) {
          scope.focus.requestFocus();
          switch (details.data) {
            case SlotDrag(:final slot):
              _controller.dropSlot(slot, cell, SlotDrag.gesture);
            case ClipDrag(:final address):
              _controller.placeClip(address, cell);
          }
        },
        builder: (context, dragged, _) => Container(
          margin: const EdgeInsets.only(bottom: PhiSpacing.s0),
          foregroundDecoration: dragged.isEmpty && !widget.fileOver
              ? null
              : BoxDecoration(
                  border: Border.all(color: PhiColors.lineHot, width: 2),
                ),
          child: MetaData(metaData: cell, child: _content(scope)),
        ),
      ),
    );
  }

  Widget _content(SlotGridScope scope) {
    final cell = widget.cell;
    final slot = _controller.slotIn(cell);
    if (slot == null) {
      return Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _select(),
        child: EmptySlot(
          selected: _selected,
          onCreate: () => _controller.createClip(cell),
          onRecord: widget.recording == null || widget.missingDomain != null
              ? null
              : _record,
        ),
      );
    }
    final location = SlotLocation(cell.track, slot.id);
    return GestureDetector(
      onSecondaryTapUp: (details) =>
          _openMenu(location, details.globalPosition),
      child: ClipSlot(
        location: location,
        slot: slot,
        clip: _controller.clipAt(slot.clip),
        missingDomain: widget.missingDomain,
        uses: _controller.slotCountOf(slot.clip),
        color: widget.color,
        selected: _selected,
        highlighted: widget.highlighted,
        queued: widget.queued,
        position: widget.position,
        recording: widget.recording,
        renaming: scope.renaming.value == location,
        onPressed: _onPressed,
        onLaunch: () => _controller.live.players.launch([location]),
        onRecord: _record,
        onRename: (name) => _controller.library.rename(slot.clip, name),
        onRenameDone: _endRename,
        onRenameSubmitted: _onRenameSubmitted,
      ),
    );
  }

  void _onPressed(PointerDownEvent event) {
    if (event.buttons & (kPrimaryButton | kSecondaryButton) != 0) _select();
  }
}
