import '../../project/entity_address.dart';

/// One entry of a state's **slots** slice: what one track does when the state
/// is entered (design `docs/design/tracks.md` §9). It plays a slot, or it is
/// stopped.
class SlotSliceEntry {
  const SlotSliceEntry({required this.track, required String this.slotId});

  const SlotSliceEntry.stopped(this.track) : slotId = null;

  /// Reads an entry. Throws a [FormatException] without a valid `track`, or when
  /// `slot` is something else than an id or `null`.
  factory SlotSliceEntry.fromJson(Map<String, Object?> json) {
    final track = json['track'];
    final slot = json['slot'];
    if (track is! String) {
      throw const FormatException('A slot slice entry needs a "track".');
    }
    if (slot != null && (slot is! String || slot.isEmpty)) {
      throw FormatException('"$slot" is not the id of a slot.');
    }
    final address = EntityAddress.parse(track);
    return slot is String
        ? SlotSliceEntry(track: address, slotId: slot)
        : SlotSliceEntry.stopped(address);
  }

  final EntityAddress track;

  /// The `TrackSlot.id` of the slot that plays, or `null` when the track is
  /// stopped.
  final String? slotId;

  /// A copy on [to] when the track is [from].
  SlotSliceEntry withReferenceUpdated(EntityAddress from, EntityAddress to) {
    if (track != from) return this;
    final id = slotId;
    return id == null
        ? SlotSliceEntry.stopped(to)
        : SlotSliceEntry(track: to, slotId: id);
  }

  Map<String, Object?> toJson() => {'track': track.format(), 'slot': slotId};

  @override
  bool operator ==(Object other) =>
      other is SlotSliceEntry && other.track == track && other.slotId == slotId;

  @override
  int get hashCode => Object.hash(track, slotId);

  @override
  String toString() => 'SlotSliceEntry(${toJson()})';
}
