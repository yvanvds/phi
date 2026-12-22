import '../../domain/shortcuts/shortcut_hint.dart';
import '../../domain/shortcuts/shortcut_hint_section.dart';

/// The shortcuts of the piano roll, on the MIDI and the Tracks surface (issue
/// #487), declared next to its handlers (`PianoRollEditor._onKey` and its
/// pointer-signal zoom).
///
/// FFI-free and Flutter-free: the shell's keyboard shortcuts overlay renders
/// [section], and the user docs (#486) are checked against it. Change it in the
/// same commit as the handler.
abstract final class PianoRollShortcutHints {
  static const String _roll = 'piano roll focused';

  static const ShortcutHintSection section = ShortcutHintSection(
    title: 'Piano roll',
    hints: [
      ShortcutHint(
        keys: ['Up', 'Down'],
        action: 'Move the caret one pitch',
        note: _roll,
      ),
      ShortcutHint(
        keys: ['Left', 'Right'],
        action: 'Move the caret one snap step',
        note: _roll,
      ),
      ShortcutHint(
        keys: ['Enter'],
        action: 'Drop a note at the caret',
        note: _roll,
      ),
      ShortcutHint(
        keys: ['Delete', 'Backspace'],
        action: 'Delete the selected notes',
        note: _roll,
      ),
      ShortcutHint(
        keys: ['Ctrl+C', 'Ctrl+X'],
        action: 'Copy / cut the selected notes',
        note: _roll,
      ),
      ShortcutHint(
        keys: ['Ctrl+V'],
        action: 'Paste at the caret, or after the copied notes',
        note: _roll,
      ),
      ShortcutHint(
        keys: ['Esc'],
        action: 'Clear the caret, then the selection',
        note: _roll,
      ),
      ShortcutHint(
        keys: ['Ctrl+=', 'Ctrl+-'],
        action: 'Zoom in / out horizontally',
        note: _roll,
      ),
      ShortcutHint(keys: ['Wheel'], action: 'Scroll through the pitches'),
      ShortcutHint(keys: ['Ctrl+wheel'], action: 'Zoom horizontally'),
      ShortcutHint(keys: ['Ctrl+Shift+wheel'], action: 'Zoom vertically'),
      ShortcutHint(keys: ['Middle-drag'], action: 'Scroll in both directions'),
    ],
  );
}
