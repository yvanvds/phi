import '../entity_address.dart';
import '../project_registry.dart';
import '../registry_command.dart';
import 'batch_command.dart';
import 'created_ancestors.dart';
import 'remove_group_command.dart';

/// Creates the group at [address] (design §6), optionally carrying an entity
/// [payload] and the [references] it declares — a group bus's fader/sends
/// (issue #165, design `docs/design/mix.md` §3).
///
/// The registry's `createGroup` is idempotent, so [apply] records whether the
/// group already existed; [revert] removes it, and the groups created on the
/// way to it, **only** when this command actually created it. Undoing a no-op
/// create is therefore itself a no-op, and undo never deletes a group some
/// earlier command owns. [payload] and [references] must be JSON-encodable so
/// the command journals (the crash recovery contract) — a group bus carries a
/// plain payload map, as `mix.` entities do.
class CreateGroupCommand implements RegistryCommand {
  CreateGroupCommand(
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

  /// The position of a group this command creates among its siblings, or `null`
  /// for last.
  final int? index;

  bool _created = false;
  CreatedAncestors? _ancestors;

  @override
  String get label => 'create group $address';

  @override
  Set<EntityAddress> get entitiesTouched => {address};

  @override
  void apply() {
    _created = registry.groupAt(address) == null;
    _ancestors = CreatedAncestors.of(registry, address);
    registry.createGroup(address, payload: payload, references: references);
    if (index case final index? when _created) registry.placeAt(address, index);
  }

  @override
  RegistryCommand revert() => BatchCommand('undo $label', [
    if (_created) ...[
      RemoveGroupCommand(registry, address)..apply(),
      ...?_ancestors?.removeUnused(),
    ],
  ]);

  @override
  Map<String, Object?> toJson() => {
    'type': 'create_group',
    'address': address.format(),
    if (payload != null) 'payload': payload,
    if (references.isNotEmpty)
      'references': references.map((r) => r.format()).toList(),
    'index': ?index,
  };
}
