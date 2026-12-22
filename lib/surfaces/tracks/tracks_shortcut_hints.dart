import '../../domain/shortcuts/shortcut_hint.dart';
import '../../domain/shortcuts/shortcut_hint_section.dart';

/// The keys and gestures of the slots on the Tracks surface, for the shortcuts
/// overlay and the user docs. The keys are handled in `slots/slot_grid.dart`, the
/// drags in `slots/slot_drag.dart`: change this table with them.
abstract final class TracksShortcutHints {
  static const String _slots = 'slots focused';

  static const ShortcutHintSection section = ShortcutHintSection(
    title: 'Tracks',
    hints: [
      ShortcutHint(
        keys: ['Arrows'],
        action: 'Select another slot',
        note: _slots,
      ),
      ShortcutHint(
        keys: ['Enter'],
        action: 'Launch the selected slot',
        note: _slots,
      ),
      ShortcutHint(
        keys: ['Delete', 'Backspace'],
        action: 'Empty the selected slot',
        note: _slots,
      ),
      ShortcutHint(
        keys: ['Ctrl+D'],
        action: 'Duplicate the selected slot into the next empty row',
        note: _slots,
      ),
      ShortcutHint(keys: ['Drag a slot'], action: 'Move it'),
      ShortcutHint(
        keys: ['Ctrl+drag a slot'],
        action: 'Copy it, as a new clip',
      ),
      ShortcutHint(
        keys: ['Alt+drag a slot'],
        action: 'Ghost it: another slot on the same clip',
      ),
      ShortcutHint(keys: ['Right-click a slot'], action: 'Slot menu'),
    ],
  );
}
