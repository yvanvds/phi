import '../../project/entity_address.dart';
import '../../project/project_registry.dart';
import '../../project/registry_entity.dart';
import '../../project/registry_group.dart';
import '../../project/registry_kinds.dart';
import '../../project/registry_node.dart';
import '../track.dart';
import '../track_tree.dart';
import 'slot_location.dart';

/// Which slots use which clips (design `docs/design/tracks.md` §5): the ghost
/// look and its count, and the clips *Delete unused clips* removes.
///
/// A snapshot of the registry at construction. Make a new one after a change.
class ClipUsage {
  factory ClipUsage(ProjectRegistry registry) {
    final slots = <EntityAddress, List<SlotLocation>>{};
    for (final (address, payload) in TrackTree(registry).all) {
      if (payload is! Track) continue;
      for (final slot in payload.slots) {
        if (slot == null) continue;
        slots
            .putIfAbsent(slot.clip, () => [])
            .add(SlotLocation(address, slot.id));
      }
    }
    return ClipUsage._(slots, [
      for (final clip in _clips(registry))
        if (registry.referrersOf(clip).isEmpty) clip,
    ]);
  }

  ClipUsage._(this._slots, List<EntityAddress> unused)
    : unused = List.unmodifiable(unused);

  final Map<EntityAddress, List<SlotLocation>> _slots;

  /// The clips nothing points at, in registry order: no slot, and no state or
  /// other entity either.
  final List<EntityAddress> unused;

  /// The slots on [clip], in track order and then top to bottom.
  List<SlotLocation> slotsOf(EntityAddress clip) =>
      List.unmodifiable(_slots[clip] ?? const []);

  /// How many slots use [clip].
  int countOf(EntityAddress clip) => _slots[clip]?.length ?? 0;

  /// Whether [clip] is used in two or more slots, and so looks like a ghost in
  /// all of them.
  bool isGhost(EntityAddress clip) => countOf(clip) > 1;

  static Iterable<EntityAddress> _clips(ProjectRegistry registry) sync* {
    Iterable<EntityAddress> visit(
      RegistryNode node,
      EntityAddress address,
    ) sync* {
      if (node is RegistryEntity) yield address;
      if (node is! RegistryGroup) return;
      for (final child in node.children) {
        yield* visit(child, address.child(child.name));
      }
    }

    for (final node in registry.childrenOfKind(RegistryKinds.clip)) {
      yield* visit(
        node,
        EntityAddress(kind: RegistryKinds.clip, segments: [node.name]),
      );
    }
  }
}
