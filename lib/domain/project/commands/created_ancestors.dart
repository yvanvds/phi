import '../entity_address.dart';
import '../project_registry.dart';
import 'remove_group_command.dart';

/// The groups that filling an address creates on the way to it, so that the
/// undo can remove them again.
class CreatedAncestors {
  /// The groups above [address] that are missing now. Make this before filling
  /// [address].
  CreatedAncestors.of(this._registry, EntityAddress address)
    : _groups = [
        for (var group = address.parent; group != null; group = group.parent)
          if (!_registry.contains(group)) group,
      ];

  final ProjectRegistry _registry;

  /// Innermost first.
  final List<EntityAddress> _groups;

  /// Removes these groups, and returns the commands that did. A group stays
  /// when something else has moved into it, or given it a payload, since.
  List<RemoveGroupCommand> removeUnused() {
    final removed = <RemoveGroupCommand>[];
    for (final address in _groups) {
      final group = _registry.groupAt(address);
      if (group == null || !group.isEmpty || group.payload != null) continue;
      removed.add(RemoveGroupCommand(_registry, address)..apply());
    }
    return removed;
  }
}
