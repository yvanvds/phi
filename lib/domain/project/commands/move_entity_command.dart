import '../entity_address.dart';
import '../project_command.dart';
import '../project_registry.dart';
import '../reference_source.dart';
import '../registry_entity.dart';
import '../registry_group.dart';
import '../registry_node.dart';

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
class MoveEntityCommand implements ProjectCommand {
  MoveEntityCommand(this.registry, this.from, this.to, {this.held = const {}});

  final ProjectRegistry registry;
  final EntityAddress from;
  final EntityAddress to;

  /// For a move that is the inverse of an earlier one: the references that were
  /// there before it, as [ProjectRegistry.move] takes them. Journaled, so a
  /// replay leaves the same references alone.
  final Map<EntityAddress, Set<EntityAddress>> held;

  Set<EntityAddress> _rewritten = const {};
  int _index = 0;

  /// The groups above [to] that [apply] created, innermost first.
  List<EntityAddress> _createdGroups = const [];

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
    _createdGroups = [
      for (var group = to.parent; group != null; group = group.parent)
        if (!registry.contains(group)) group,
    ];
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
  void revert() {
    final unmerged = {
      for (final MapEntry(key: referrer, value: payload) in _merged.entries)
        if (_payloadAt(payload.address) == payload.after)
          referrer: payload.before,
    };
    registry.move(to, from, held: _heldBefore);
    unmerged.forEach((referrer, payload) {
      if (registry.groupAt(referrer) != null) {
        registry.updateGroupPayload(referrer, payload);
      } else {
        registry.updateEntityPayload(referrer, payload);
      }
    });
    if (registry.indexOf(from) != _index) {
      registry.reorderChild(
        kind: from.kind,
        group: from.parent,
        childName: from.name,
        index: _index,
      );
    }
    for (final address in _createdGroups) {
      final group = registry.groupAt(address);
      if (group != null && group.isEmpty && group.payload == null) {
        registry.remove(address);
      }
    }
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
  };
}

/// A payload before and after the move merged its references, and the
/// referrer's [address] after the move.
typedef _MergedPayload = ({
  EntityAddress address,
  ReferenceSource before,
  Object? after,
});
