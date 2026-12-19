import '../entity_address.dart';
import '../project_registry.dart';
import '../registry_command.dart';
import '../registry_entity.dart';
import '../registry_group.dart';
import '../registry_node.dart';
import 'batch_command.dart';
import 'create_entity_command.dart';
import 'create_group_command.dart';

/// Removes the group at [address] with everything in it; [revert] puts it all
/// back in its place. The inverse of a `CreateGroupCommand`.
///
/// When no group sits at [address], [apply] does nothing.
class RemoveGroupCommand implements RegistryCommand {
  RemoveGroupCommand(this.registry, this.address);

  final ProjectRegistry registry;
  final EntityAddress address;

  /// What recreates the removed nodes, a group before its children.
  List<RegistryCommand> _restore = const [];

  @override
  String get label => 'delete group $address';

  @override
  Set<EntityAddress> get entitiesTouched => {
    address,
    for (final command in _restore) ...command.entitiesTouched,
  };

  @override
  void apply() {
    final group = registry.groupAt(address);
    _restore = [
      if (group != null)
        ..._recreate(group, address, index: registry.indexOf(address)),
    ];
    if (group != null) registry.remove(address);
  }

  @override
  RegistryCommand revert() => BatchCommand('undo $label', _restore)..apply();

  Iterable<RegistryCommand> _recreate(
    RegistryNode node,
    EntityAddress at, {
    int? index,
  }) sync* {
    if (node is RegistryEntity) {
      yield CreateEntityCommand(
        registry,
        at,
        payload: node.payload,
        references: node.references,
      );
    }
    if (node is! RegistryGroup) return;
    yield CreateGroupCommand(
      registry,
      at,
      payload: node.payload,
      references: node.references,
      index: index,
    );
    for (final child in node.children) {
      yield* _recreate(child, at.child(child.name));
    }
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'remove_group',
    'address': address.format(),
  };
}
