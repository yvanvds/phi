import '../../project/commands/create_group_command.dart';
import '../../project/commands/move_entity_command.dart';
import '../../project/commands/remove_entity_command.dart';
import '../../project/commands/remove_group_command.dart';
import '../../project/entity_address.dart';
import '../../project/name_slug.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';
import '../../project/registry_kinds.dart';

/// Builds the commands that organise the clips and presets of a project (design
/// `docs/design/tracks.md` §7). It never changes the registry itself: the caller
/// runs each command through its `UndoScope`, which records it.
///
/// - Every method returns **one** undo step, or `null` when nothing would change
///   or nothing is there.
/// - A name that is taken gets a number.
class LibraryCommands {
  const LibraryCommands(this.registry);

  final ProjectRegistry registry;

  /// A new empty group of clips, last at the top level.
  CreateGroupCommand addClipGroup() =>
      CreateGroupCommand(registry, _free(RegistryKinds.clip, null, 'group'));

  /// Renames the clip, group or preset at [address] to the slug of [name].
  /// Everything that refers to it follows.
  MoveEntityCommand? rename(EntityAddress address, String name) {
    if (!registry.contains(address) || name.trim().isEmpty) return null;
    return _move(
      address,
      _free(
        address.kind,
        address.parent,
        NameSlug.of(name, fallback: address.kind),
        current: address,
      ),
    );
  }

  /// Moves the clip or group at [address] into [group], or to the top level for
  /// `null`, after what is there.
  MoveEntityCommand? move(EntityAddress address, EntityAddress? group) {
    if (!registry.contains(address) || address.parent == group) return null;
    if (group != null) {
      if (registry.groupAt(group) == null) return null;
      if (group == address || group.isDescendantOf(address)) return null;
    }
    return _move(address, _free(address.kind, group, address.name));
  }

  /// Deletes what is at [address], a group with everything in it. What refers to
  /// it keeps doing so.
  RegistryCommand? delete(EntityAddress address) {
    if (registry.groupAt(address) != null) {
      return RemoveGroupCommand(registry, address);
    }
    return registry.contains(address)
        ? RemoveEntityCommand(registry, address)
        : null;
  }

  MoveEntityCommand? _move(EntityAddress from, EntityAddress to) =>
      from == to ? null : MoveEntityCommand(registry, from, to);

  /// [name] in [group], or the first of `<name>_2`, `<name>_3`, … that is free.
  /// The address that is being renamed, [current], counts as free.
  EntityAddress _free(
    String kind,
    EntityAddress? group,
    String name, {
    EntityAddress? current,
  }) {
    EntityAddress at(String name) =>
        group?.child(name) ?? EntityAddress(kind: kind, segments: [name]);
    var address = at(name);
    for (var n = 2; address != current && registry.contains(address); n++) {
      address = at(NameSlug.numbered(name, n));
    }
    return address;
  }
}
