import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../domain/tracks/edit/slot_cell.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../midi/midi_file_drop_target.dart';
import '../clip/clip_files.dart';
import 'linked_scroll_controllers.dart';
import 'slot_grid_scope.dart';

/// Makes the slots in the columns in [child] one grid: they scroll together, show
/// which clip is under the pointer, and answer to the keys in
/// `TracksShortcutHints`. A MIDI file dropped on a slot becomes its clip.
class SlotGrid extends StatefulWidget {
  const SlotGrid({
    required this.controller,
    required this.files,
    required this.child,
    super.key,
  });

  final TracksController controller;
  final ClipFiles files;
  final Widget child;

  @override
  State<SlotGrid> createState() => _SlotGridState();
}

class _SlotGridState extends State<SlotGrid> {
  final LinkedScrollControllers _scroll = LinkedScrollControllers();
  final FocusNode _focus = FocusNode(debugLabel: 'track slots');
  final ValueNotifier<SlotCell?> _hovered = ValueNotifier(null);
  final ValueNotifier<SlotCell?> _fileOver = ValueNotifier(null);
  final ValueNotifier<SlotLocation?> _renaming = ValueNotifier(null);

  @override
  void dispose() {
    _focus.dispose();
    _hovered.dispose();
    _fileOver.dispose();
    _renaming.dispose();
    super.dispose();
  }

  /// The row that is visible at the global [position], or `null`.
  SlotCell? _cellAt(Offset position) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      position,
      View.of(context).viewId,
    );
    for (final entry in result.path) {
      if (entry.target case RenderMetaData(metaData: final SlotCell cell)) {
        return cell;
      }
    }
    return null;
  }

  /// The key bindings. Keep `TracksShortcutHints` the same.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    // A text field or a list in a column has the keys to itself.
    if (!node.hasPrimaryFocus ||
        event is KeyUpEvent ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final controller = widget.controller;
    final slot = controller.selectedSlot;
    final isRepeat = event is KeyRepeatEvent;
    if (keyboard.isControlPressed) {
      if (event.logicalKey != LogicalKeyboardKey.keyD) {
        return KeyEventResult.ignored;
      }
      if (slot != null && !isRepeat) controller.duplicateSlot(slot);
      return KeyEventResult.handled;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        controller.moveSelection(tracks: -1);
      case LogicalKeyboardKey.arrowRight:
        controller.moveSelection(tracks: 1);
      case LogicalKeyboardKey.arrowUp:
        controller.moveSelection(rows: -1);
      case LogicalKeyboardKey.arrowDown:
        controller.moveSelection(rows: 1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (slot != null && !isRepeat) controller.live.players.launch([slot]);
      case LogicalKeyboardKey.delete || LogicalKeyboardKey.backspace:
        if (slot != null) controller.emptySlot(slot);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    onKeyEvent: _onKey,
    child: SlotGridScope(
      scroll: _scroll,
      focus: _focus,
      hovered: _hovered,
      fileOver: _fileOver,
      renaming: _renaming,
      child: MidiFileDropTarget(
        onHover: (position) =>
            _fileOver.value = position == null ? null : _cellAt(position),
        onFile: (bytes, name, position) {
          final cell = _cellAt(position);
          if (cell != null) widget.files.importInto(cell, bytes, name);
        },
        child: widget.child,
      ),
    ),
  );
}
