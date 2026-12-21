import '../../project/commands/batch_command.dart';
import '../../project/commands/update_entity_payload_command.dart';
import '../../project/entity_address.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';
import '../../state_machine/slices/slot_slice_entry.dart';
import '../../state_machine/store/state_tree.dart';
import 'slot_location.dart';

/// Makes every state that names the slot at [from] name it at [to], after the
/// slot moved to another track.
///
/// A track plays one slot at a time, so what a state said about the other track
/// makes way for the slot that arrives there.
///
/// Edits to a state are not in any undo history. That is why [revert] changes
/// only these entries, and does not put back the state as it was.
class FollowSlotCommand implements RegistryCommand {
  FollowSlotCommand(this.registry, this.from, this.to);

  final ProjectRegistry registry;
  final SlotLocation from;
  final SlotLocation to;

  /// The entry that made way in each state, and its place in the list.
  Map<EntityAddress, (int, SlotSliceEntry)> _replaced = const {};
  RegistryCommand _updates = BatchCommand('', const []);

  @override
  String get label => 'follow $from to $to';

  @override
  Set<EntityAddress> get entitiesTouched => _updates.entitiesTouched;

  @override
  void apply() {
    final replaced = <EntityAddress, (int, SlotSliceEntry)>{};
    _updates = _rewrite(from, to, (state, entries) {
      final index = entries.indexWhere((entry) => entry.track == to.track);
      if (index >= 0) replaced[state] = (index, entries.removeAt(index));
    });
    _replaced = replaced;
  }

  @override
  RegistryCommand revert() => _rewrite(to, from, (state, entries) {
    // Only there when the state was captured again after [apply].
    entries.removeWhere((entry) => entry.track == from.track);
    if (_replaced[state] case (final index, final entry)?) {
      entries.insert(index.clamp(0, entries.length), entry);
    }
  });

  @override
  Map<String, Object?> toJson() => _updates.toJson();

  /// Renames the slot at [old] to [now] in every state that names it, once
  /// [makeRoom] has changed the other entries. Returns the commands, already
  /// applied.
  RegistryCommand _rewrite(
    SlotLocation old,
    SlotLocation now,
    void Function(EntityAddress state, List<SlotSliceEntry> entries) makeRoom,
  ) {
    final named = SlotSliceEntry(track: old.track, slotId: old.slotId);
    final renamed = SlotSliceEntry(track: now.track, slotId: now.slotId);
    final updates = <RegistryCommand>[];
    for (final (address, state) in StateTree(registry).all) {
      final entries = [...?state.slices.slots];
      if (!entries.contains(named)) continue;
      makeRoom(address, entries);
      entries[entries.indexOf(named)] = renamed;
      updates.add(
        UpdateEntityPayloadCommand(
          registry,
          address,
          state.copyWith(slices: state.slices.copyWith(slots: entries)),
        )..apply(),
      );
    }
    return BatchCommand(label, updates);
  }
}
