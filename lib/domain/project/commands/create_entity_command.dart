import '../entity_address.dart';
import '../project_registry.dart';
import '../registry_command.dart';
import 'batch_command.dart';
import 'created_ancestors.dart';
import 'remove_entity_command.dart';

/// Creates an entity at [address], carrying [payload] and declaring
/// [references] (the addresses it points at, §4). [revert] removes it, so a
/// create followed by an undo leaves the tree — and the back-reference index —
/// as they were.
///
/// If [address] has missing ancestor groups, [apply] creates them (`mkdir -p`)
/// and [revert] removes those that nothing else uses since.
class CreateEntityCommand implements RegistryCommand {
  CreateEntityCommand(
    this.registry,
    this.address, {
    this.payload,
    this.references = const {},
    this.index,
  });

  final ProjectRegistry registry;
  final EntityAddress address;
  final Object? payload;
  final Set<EntityAddress> references;

  /// The entity's position among its siblings, or `null` for last.
  final int? index;

  CreatedAncestors? _ancestors;

  @override
  String get label => 'create $address';

  @override
  Set<EntityAddress> get entitiesTouched => {address};

  @override
  void apply() {
    _ancestors = CreatedAncestors.of(registry, address);
    registry.createEntity(address, payload: payload, references: references);
    if (index case final index?) registry.placeAt(address, index);
  }

  @override
  RegistryCommand revert() => BatchCommand('undo $label', [
    RemoveEntityCommand(registry, address)..apply(),
    ...?_ancestors?.removeUnused(),
  ]);

  @override
  Map<String, Object?> toJson() => {
    'type': 'create_entity',
    'address': address.format(),
    if (payload != null) 'payload': payload,
    if (references.isNotEmpty)
      'references': references.map((r) => r.format()).toList(),
    'index': ?index,
  };
}
