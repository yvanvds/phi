import '../../project/entity_address.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';
import '../../state_machine/slices/slot_slice_entry.dart';
import '../../state_machine/store/state_tree.dart';
import 'follow_slot_command.dart';
import 'slot_location.dart';
import 'slot_references.dart';

/// The slots that the states of a project name in their slots slice (design
/// `docs/design/tracks.md` §9).
class StateSlotReferences implements SlotReferences {
  const StateSlotReferences(this.registry);

  final ProjectRegistry registry;

  @override
  Set<String> idsNamedOn(EntityAddress track) => {
    for (final (_, state) in StateTree(registry).all)
      for (final entry in state.slices.slots ?? const <SlotSliceEntry>[])
        if (entry.track == track) ?entry.slotId,
  };

  @override
  List<RegistryCommand> commandsForMove(SlotLocation from, SlotLocation to) => [
    if (idsNamedOn(from.track).contains(from.slotId))
      FollowSlotCommand(registry, from, to),
  ];
}
