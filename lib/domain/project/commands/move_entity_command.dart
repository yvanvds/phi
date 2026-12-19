import '../entity_address.dart';
import '../project_registry.dart';
import '../reference_source.dart';
import '../registry_command.dart';
import '../registry_entity.dart';
import '../registry_group.dart';
import '../registry_node.dart';
import 'batch_command.dart';
import 'created_ancestors.dart';
import 'update_entity_payload_command.dart';
import 'update_group_payload_command.dart';

/// Moves (or renames) the node at [from] to [to]; [revert] moves it back. A
/// rename is just a move whose leaf name changes, and a regroup a move whose
/// group path changes (design §4) — one command covers both.
///
/// **Rename = refactor.** The registry rewrites every referent to follow the
/// new address as part of the move, so this single command captures the whole
/// refactor and undoing it restores every rewritten reference. Those referents
/// join [entitiesTouched] (captured on [apply]) so save/autosave dirty-tracking
/// (#121) writes them too, not just the two endpoints.
///
/// [revert] also restores the node's place among its old siblings, and removes
/// the groups the move created on the way to [to] — unless something else has
/// moved into them, or given them a payload, since.
///
/// A reference that already pointed at [to] before the move, left over from a
/// deleted entity, is not the move's: [revert] leaves it there (#701). A
/// [ReferenceSource] payload that pointed at both addresses has them merged by
/// the move, so [revert] puts back the payload it had. If that payload was
/// edited since, the edit is kept and all its references follow.
class MoveEntityCommand implements RegistryCommand {
  MoveEntityCommand(
    this.registry,
    this.from,
    this.to, {
    this.held = const {},
    this.index,
  });

  final ProjectRegistry registry;
  final EntityAddress from;
  final EntityAddress to;

  /// For a move that is the inverse of an earlier one: the references that were
  /// there before it, as [ProjectRegistry.move] takes them. Journaled, so a
  /// replay leaves the same references alone.
  final Map<EntityAddress, Set<EntityAddress>> held;

  /// The node's position among its new siblings, or `null` to leave it where
  /// the move puts it.
  final int? index;

  Set<EntityAddress> _rewritten = const {};
  int _index = 0;
  CreatedAncestors? _ancestors;

  /// The [held] of the move back.
  Map<EntityAddress, Set<EntityAddress>> _heldBefore = const {};

  /// The payloads whose references the move merged, by the referrer's address
  /// before the move.
  Map<EntityAddress, _MergedPayload> _merged = const {};

  @override
  String get label => 'move $from → $to';

  @override
  Set<EntityAddress> get entitiesTouched => {from, to, ..._rewritten};

  @override
  void apply() {
    _index = registry.indexOf(from);
    _ancestors = CreatedAncestors.of(registry, to);
    final moved = <EntityAddress, EntityAddress>{};
    if (from != to) _collectMoved(registry.nodeAt(from), from, to, moved);
    _heldBefore = _referencesIntoDestination(moved);
    final before = {
      for (final MapEntry(key: old, value: now) in moved.entries)
        for (final referrer in registry.referrersOf(now))
          if (registry.referencesOf(referrer).contains(old))
            if (_payloadAt(referrer) case final ReferenceSource payload)
              referrer: payload,
    };
    _rewritten = registry.move(from, to, held: held);
    if (index case final index?) registry.placeAt(to, index);
    _merged = {
      for (final MapEntry(key: referrer, value: payload) in before.entries)
        referrer: (
          address: moved[referrer] ?? referrer,
          before: payload,
          after: _payloadAt(moved[referrer] ?? referrer),
        ),
    };
  }

  @override
  RegistryCommand revert() {
    final unmerged = {
      for (final MapEntry(key: referrer, value: payload) in _merged.entries)
        if (_payloadAt(payload.address) == payload.after)
          referrer: payload.before,
    };
    return BatchCommand('undo $label', [
      MoveEntityCommand(registry, to, from, held: _heldBefore, index: _index)
        ..apply(),
      for (final MapEntry(key: referrer, value: payload) in unmerged.entries)
        (registry.groupAt(referrer) != null
              ? UpdateGroupPayloadCommand(registry, referrer, payload)
              : UpdateEntityPayloadCommand(registry, referrer, payload))
          ..apply(),
      ...?_ancestors?.removeUnused(),
    ]);
  }

  /// Adds old → new address for [node] and everything in it to [moved].
  static void _collectMoved(
    RegistryNode? node,
    EntityAddress old,
    EntityAddress now,
    Map<EntityAddress, EntityAddress> moved,
  ) {
    moved[old] = now;
    if (node is! RegistryGroup) return;
    for (final child in node.children) {
      _collectMoved(child, old.child(child.name), now.child(child.name), moved);
    }
  }

  /// Every referrer of an address the move is about to fill, by its address
  /// after the move, with which of the old and new addresses it points at.
  Map<EntityAddress, Set<EntityAddress>> _referencesIntoDestination(
    Map<EntityAddress, EntityAddress> moved,
  ) {
    final result = <EntityAddress, Set<EntityAddress>>{};
    moved.forEach((old, now) {
      for (final referrer in registry.referrersOf(now)) {
        (result[moved[referrer] ?? referrer] ??= {}).addAll([
          now,
          if (registry.referencesOf(referrer).contains(old)) old,
        ]);
      }
    });
    return result;
  }

  Object? _payloadAt(EntityAddress address) =>
      switch (registry.nodeAt(address)) {
        final RegistryEntity entity => entity.payload,
        final RegistryGroup group => group.payload,
        _ => null,
      };

  @override
  Map<String, Object?> toJson() => {
    'type': 'move',
    'from': from.format(),
    'to': to.format(),
    if (held.isNotEmpty)
      'held': {
        for (final MapEntry(key: referrer, value: addresses) in held.entries)
          referrer.format(): [for (final a in addresses) a.format()],
      },
    'index': ?index,
  };
}

/// A payload before and after the move merged its references, and the
/// referrer's [address] after the move.
typedef _MergedPayload = ({
  EntityAddress address,
  ReferenceSource before,
  Object? after,
});
