import '../entity_address.dart';
import '../project_command.dart';
import '../project_registry.dart';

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
class MoveEntityCommand implements ProjectCommand {
  MoveEntityCommand(this.registry, this.from, this.to);

  final ProjectRegistry registry;
  final EntityAddress from;
  final EntityAddress to;

  Set<EntityAddress> _rewritten = const {};
  int _index = 0;

  /// The groups above [to] that [apply] created, innermost first.
  List<EntityAddress> _createdGroups = const [];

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
    _rewritten = registry.move(from, to);
  }

  @override
  void revert() {
    registry.move(to, from);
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

  @override
  Map<String, Object?> toJson() => {
    'type': 'move',
    'from': from.format(),
    'to': to.format(),
  };
}
