import '../entity_address.dart';
import '../project_registry.dart';
import '../registry_command.dart';
import 'batch_command.dart';
import 'create_entity_command.dart';

/// Removes the *entity* at [address], capturing its payload and references
/// during [apply] so [revert] can put it back exactly — including its place
/// among its siblings and its edges in the back-reference index (design §4, §6).
///
/// Targets a single entity; `RemoveGroupCommand` takes a whole subtree. If
/// nothing (or a group) sits at [address], [apply] is the registry's tolerant
/// no-op and [revert] restores nothing.
///
/// **Delete warnings** are a *pre-flight* concern, not this command's job: a
/// surface calls `registry.impactOfRemoving(address)` and decides whether to
/// proceed before ever running this command.
class RemoveEntityCommand implements RegistryCommand {
  RemoveEntityCommand(this.registry, this.address);

  final ProjectRegistry registry;
  final EntityAddress address;

  Object? _payload;
  Set<EntityAddress> _references = const {};
  int _index = 0;
  bool _had = false;

  @override
  String get label => 'delete $address';

  @override
  Set<EntityAddress> get entitiesTouched => {address};

  @override
  void apply() {
    final entity = registry.entityAt(address);
    _had = entity != null;
    _payload = entity?.payload;
    _references = entity?.references ?? const {};
    _index = registry.indexOf(address);
    registry.remove(address);
  }

  @override
  RegistryCommand revert() {
    if (!_had) return BatchCommand('undo $label', const []);
    return CreateEntityCommand(
      registry,
      address,
      payload: _payload,
      references: _references,
      index: _index,
    )..apply();
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'remove_entity',
    'address': address.format(),
  };
}
