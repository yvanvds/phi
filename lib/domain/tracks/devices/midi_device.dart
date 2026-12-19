import '../../project/entity_address.dart';
import 'device_section.dart';
import 'midi_device_kind.dart';
import 'midi_rack_device.dart';
import 'midi_transform_device.dart';
import 'track_device.dart';

/// A MIDI effect: a [MidiTransformDevice] or a [MidiRackDevice].
abstract class MidiDevice extends TrackDevice {
  const MidiDevice({required super.name, super.active});

  /// Reads a MIDI effect. Throws a [FormatException] on an unknown kind, or one
  /// that tracks do not offer.
  factory MidiDevice.fromJson(Map<String, Object?> json) =>
      MidiDeviceKind.parse(json['kind']) == MidiDeviceKind.rack
      ? MidiRackDevice.fromJson(json)
      : MidiTransformDevice.fromJson(json);

  MidiDeviceKind get kind;

  /// Whether live notes run through this device. When `false` it is *clip only*:
  /// live input skips it. Does not depend on [active].
  bool get worksOnSingleNotes;

  @override
  String get kindName => kind.name;

  @override
  DeviceSection get section => DeviceSection.midi;

  @override
  MidiDevice copyWith({String? name, bool? active});

  @override
  MidiDevice withNamesApartFrom(Iterable<String> taken) =>
      super.withNamesApartFrom(taken) as MidiDevice;

  @override
  MidiDevice withReferenceUpdated(EntityAddress from, EntityAddress to) => this;
}
