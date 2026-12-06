/// A `.preset`'s active slot and which of its slots hold a snapshot, read
/// from the object's GUI cells (issue #477).
///
/// Since libYSE 3.2 (yse 0.3.0, upstream #1229) a `.preset` has `1 + slots`
/// cells: cell 0 is the active slot (`-1` when none), and cell `1 + n` is `1`
/// while slot `n` holds a snapshot and `0` while it is empty. Before that the
/// GUI value was the active slot alone, and occupancy had to be dug out of
/// the object's saved state.
class PresetSlots {
  const PresetSlots({required this.active, required this.stored});

  /// Read the cells a `.preset` reports. A missing or unreadable active cell
  /// is no slot active; an occupancy cell counts as stored only when it reads
  /// `1`.
  factory PresetSlots.fromCells(List<String> cells) {
    if (cells.isEmpty) return empty;
    return PresetSlots(
      active: int.tryParse(cells.first.trim()) ?? -1,
      stored: {
        for (var n = 0; n + 1 < cells.length; n++)
          if (cells[n + 1].trim() == '1') n,
      },
    );
  }

  /// No slot active, none stored.
  static const PresetSlots empty = PresetSlots(active: -1, stored: {});

  /// The slot last stored or recalled, or `-1` for none.
  final int active;

  /// The numbers of the slots that hold a snapshot.
  final Set<int> stored;

  /// Whether [slot] holds a snapshot.
  bool isStored(int slot) => stored.contains(slot);
}
