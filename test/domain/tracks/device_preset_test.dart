import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/tracks/device_preset.dart';

import 'track_fixtures.dart';

void main() {
  test('a preset of every device on a track survives JSON', () {
    for (final device in fullTrack().devices) {
      final preset = DevicePreset(device);
      final json = preset.toJson();
      expect(json.keys, isNot(contains('name')));
      expect(json.keys, isNot(contains('active')));
      expect(json['section'], device.section.name);
      expect(DevicePreset.fromJson(json), preset);
    }
  });

  test('a device made from a preset has the sound, not the name', () {
    final keys = fullTrack().instrument!.copyWith(active: false);
    final preset = DevicePreset(keys);
    final device = preset.createDevice(taken: ['fm']);
    expect(device.name, 'fm_2');
    expect(device.active, isTrue);
    expect(device.copyWith(name: 'keys', active: false), keys);
  });

  test('a rack preset avoids the names already on the track', () {
    final track = fullTrack();
    final copy = DevicePreset(nestedRack())
        .createDevice(taken: track.deviceNames);
    expect(
      copy.selfAndNested
          .map((d) => d.name)
          .toSet()
          .intersection(track.deviceNames),
      isEmpty,
    );
  });

  test('a preset refers to its patch or states', () {
    final rack = DevicePreset(nestedRack());
    expect(rack.references, {addr('state.bridge')});
    expect(
      rack
          .withReferenceUpdated(addr('state.bridge'), addr('state.drop'))
          .references,
      {addr('state.drop')},
    );
  });

  test('an unknown section throws', () {
    expect(
      () => DevicePreset.fromJson(const {'section': 'video', 'kind': 'x'}),
      throwsFormatException,
    );
  });
}
