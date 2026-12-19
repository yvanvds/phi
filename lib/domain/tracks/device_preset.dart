import '../project/entity_address.dart';
import '../project/reference_source.dart';
import 'devices/device_section.dart';
import 'devices/effect_device.dart';
import 'devices/instrument_device.dart';
import 'devices/midi_device.dart';
import 'devices/track_device.dart';

/// The payload of a `preset.` entity: one device's kind and parameters (design
/// `docs/design/tracks.md` §3).
///
/// Putting a preset on a track **copies** it ([createDevice]); there is no link
/// afterwards. The saved device's own name and on/off switch are dropped. A
/// MIDI rack keeps those of the devices inside it.
class DevicePreset implements ReferenceSource {
  /// The preset that saves [device].
  DevicePreset(TrackDevice device)
    : _device = device.copyWith(name: device.defaultName, active: true);

  /// Reads a preset. Throws a [FormatException] on an unknown section or kind.
  factory DevicePreset.fromJson(Map<String, Object?> json) {
    final section = DeviceSection.values.firstWhere(
      (section) => section.name == json['section'],
      orElse: () => throw FormatException(
        'Unknown preset section: "${json['section']}".',
      ),
    );
    return DevicePreset(switch (section) {
      DeviceSection.midi => MidiDevice.fromJson(json),
      DeviceSection.instrument => InstrumentDevice.fromJson(json),
      DeviceSection.effects => EffectDevice.fromJson(json),
    });
  }

  final TrackDevice _device;

  /// The section a device made from this preset fits.
  DeviceSection get section => _device.section;

  /// The saved kind (`scale`, `va`, `lowpassDelay`).
  String get kindName => _device.kindName;

  /// A new device from this preset, with names that are not in [taken]: pass
  /// the track's `deviceNames`, and on a group also its child tracks' names.
  TrackDevice createDevice({Iterable<String> taken = const []}) =>
      _device.withNamesApartFrom(taken);

  @override
  Set<EntityAddress> get references => _device.references;

  @override
  DevicePreset withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      DevicePreset(_device.withReferenceUpdated(from, to));

  Map<String, Object?> toJson() => {
    'section': section.name,
    ..._device.toJson()
      ..remove('name')
      ..remove('active'),
  };

  @override
  bool operator ==(Object other) =>
      other is DevicePreset && other._device == _device;

  @override
  int get hashCode => _device.hashCode;

  @override
  String toString() => 'DevicePreset(${toJson()})';
}
