import '../../project/entity_address.dart';
import '../../project/registry_command.dart';
import 'slot_location.dart';

/// What else in the project names slots by id. `SlotCommands` asks it when a
/// slot gets a new location.
///
/// `StateSlotReferences` answers for the states (design
/// `docs/design/tracks.md` §9).
abstract interface class SlotReferences {
  /// The slot ids named for [track], those of deleted slots included. A new
  /// slot there never gets one of these.
  Set<String> idsNamedOn(EntityAddress track);

  /// The commands that make everything naming [from] name [to] instead. They
  /// become part of the move's undo step.
  List<RegistryCommand> commandsForMove(SlotLocation from, SlotLocation to);
}
