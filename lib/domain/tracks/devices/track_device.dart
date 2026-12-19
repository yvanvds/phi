import '../../project/entity_address.dart';
import '../../project/reference_source.dart';
import 'device_names.dart';
import 'device_section.dart';

/// One device on a track's device line (design `docs/design/tracks.md` §3–§4):
/// a MIDI effect, an instrument or an audio effect.
///
/// A device is part of its track's payload, not an entity. Its [name] is how
/// live code finds it (`track.bass.filter.cutoff`), so it is unique within the
/// track, devices inside a MIDI rack included.
///
/// Immutable. [toJson] is `{name, kind, active, …}`, with the kind's own fields
/// under `params`.
abstract class TrackDevice implements ReferenceSource {
  const TrackDevice({required this.name, this.active = true});

  /// The device's name on its track.
  final String name;

  /// Whether the device is switched on.
  final bool active;

  /// The section it belongs in.
  DeviceSection get section;

  /// The saved kind (`scale`, `va`, `lowpassDelay`).
  String get kindName;

  /// The name a new device of this kind gets, before [DeviceNames.unique].
  String get defaultName;

  /// The devices inside this one: a MIDI rack's, else none.
  Iterable<TrackDevice> get nested => const [];

  /// This device and everything nested in it, depth first.
  Iterable<TrackDevice> get selfAndNested sync* {
    yield this;
    for (final device in nested) {
      yield* device.selfAndNested;
    }
  }

  /// A copy with a new [name] or [active]; everything else is kept.
  TrackDevice copyWith({String? name, bool? active});

  /// A copy whose name, and every nested name, is valid and not in [taken]:
  /// what putting a copy of a device on a track needs. Free names are kept.
  TrackDevice withNamesApartFrom(Iterable<String> taken) =>
      copyWith(name: DeviceNames.unique(name, taken));

  @override
  Set<EntityAddress> get references => const {};

  @override
  TrackDevice withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      this;

  Map<String, Object?> toJson();
}
