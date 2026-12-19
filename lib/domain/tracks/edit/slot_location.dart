import '../../project/entity_address.dart';

/// A filled slot in the project: the [track] it is on and its [slotId] there.
/// This is how a state names a slot (design `docs/design/tracks.md` §9).
class SlotLocation {
  const SlotLocation(this.track, this.slotId);

  final EntityAddress track;

  /// The `TrackSlot.id`, unique within [track] only.
  final String slotId;

  @override
  bool operator ==(Object other) =>
      other is SlotLocation && other.track == track && other.slotId == slotId;

  @override
  int get hashCode => Object.hash(track, slotId);

  @override
  String toString() => '$track#$slotId';
}
