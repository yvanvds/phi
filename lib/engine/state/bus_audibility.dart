import '../../domain/project/entity_address.dart';

/// Which buses of a mix tree sound, given their mute and solo (design
/// `docs/design/mix.md` §5). Shared by the `mix.` and `track.` buses.
///
/// - A muted bus silences everything below it, a soloed bus inside it included.
/// - When any bus is soloed, only the soloed ones, their descendants and their
///   ancestors sound.
///
/// Returns are not part of the tree: they are exempt from solo and follow their
/// own mute alone, so leave them out.
abstract final class BusAudibility {
  /// The addresses in [tree] that sound. An address is its tree path.
  static Set<EntityAddress> audible(
    Map<EntityAddress, ({bool muted, bool soloed})> tree,
  ) {
    final muted = [
      for (final entry in tree.entries)
        if (entry.value.muted) entry.key,
    ];
    final soloed = [
      for (final entry in tree.entries)
        if (entry.value.soloed) entry.key,
    ];
    return {
      for (final address in tree.keys)
        if (!muted.any((bus) => _isInside(address, bus)) &&
            (soloed.isEmpty ||
                soloed.any(
                  (bus) => _isInside(address, bus) || _isInside(bus, address),
                )))
          address,
    };
  }

  static bool _isInside(EntityAddress address, EntityAddress bus) =>
      address == bus || address.isDescendantOf(bus);
}
