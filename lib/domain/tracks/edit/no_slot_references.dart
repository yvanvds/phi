import '../../project/entity_address.dart';
import '../../project/registry_command.dart';
import 'slot_location.dart';
import 'slot_references.dart';

/// [SlotReferences] for a project in which nothing names slots.
class NoSlotReferences implements SlotReferences {
  const NoSlotReferences();

  @override
  Set<String> idsNamedOn(EntityAddress track) => const {};

  @override
  List<RegistryCommand> commandsForMove(SlotLocation from, SlotLocation to) =>
      const [];
}
