import '../../../domain/project/entity_address.dart';

/// Recognises a rename or regroup in a before/after pair of address sets, so
/// what is live at the old addresses can be kept under the new ones.
///
/// The registry notifies after every single change. Addresses that vanish and
/// appear together therefore belong to one move of a node and everything in it.
/// Groups the move had to create on the way appear as well.
abstract final class SubtreeMove {
  /// Old → new address for each of [gone], or empty when [gone] and [appeared]
  /// are not one move.
  static Map<EntityAddress, EntityAddress> match(
    Set<EntityAddress> gone,
    Set<EntityAddress> appeared,
  ) {
    if (gone.isEmpty || appeared.isEmpty) return const {};
    final from = gone.reduce(
      (a, b) => a.segments.length <= b.segments.length ? a : b,
    );
    if (gone.any((a) => a != from && !a.isDescendantOf(from))) return const {};
    for (final to in appeared) {
      final inside = appeared.where((a) => a == to || a.isDescendantOf(to));
      if (inside.length != gone.length) continue;
      final moved = {
        for (final address in gone)
          address: EntityAddress(
            kind: to.kind,
            segments: [
              ...to.segments,
              ...address.segments.skip(from.segments.length),
            ],
          ),
      };
      if (moved.values.every(appeared.contains)) return moved;
    }
    return const {};
  }
}
