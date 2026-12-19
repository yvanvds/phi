/// A chain inside a MIDI rack: the [rack]'s device name on its track and the
/// [chain]'s index. Nested racks are named the same way, as device names are
/// unique on the track.
class RackChainLocation {
  const RackChainLocation(this.rack, this.chain);

  final String rack;
  final int chain;

  @override
  bool operator ==(Object other) =>
      other is RackChainLocation && other.rack == rack && other.chain == chain;

  @override
  int get hashCode => Object.hash(rack, chain);

  @override
  String toString() => '$rack[$chain]';
}
