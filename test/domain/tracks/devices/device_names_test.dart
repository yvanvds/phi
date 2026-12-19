import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/name_validator.dart';
import 'package:phi/domain/tracks/devices/device_name_problem.dart';
import 'package:phi/domain/tracks/devices/device_names.dart';
import 'package:phi/domain/tracks/devices/midi_device_kind.dart';

void main() {
  test('check names the problem', () {
    expect(DeviceNames.check('filter'), isNull);
    for (final name in ['', 'My Filter', '2nd', 'class', 'con']) {
      expect(DeviceNames.check(name), DeviceNameProblem.invalid, reason: name);
    }
    for (final name in ['play', 'stop', 'note', 'volume', 'launch']) {
      expect(DeviceNames.check(name), DeviceNameProblem.reserved);
    }
    expect(
      DeviceNames.check('filter', taken: ['filter']),
      DeviceNameProblem.taken,
    );
    expect(
      DeviceNames.check('kick', childTracks: ['kick']),
      DeviceNameProblem.childTrack,
    );
  });

  test('unique numbers a clash from 2', () {
    expect(DeviceNames.unique('filter', const []), 'filter');
    expect(DeviceNames.unique('filter', ['filter']), 'filter_2');
    expect(DeviceNames.unique('filter', ['filter', 'filter_2']), 'filter_3');
    expect(DeviceNames.unique('volume', const []), 'volume_2');
  });

  test('unique stays within the length limit', () {
    final long = 'a' * NameValidator.maxLength;
    final name = DeviceNames.unique(long, [long]);
    expect(name, endsWith('_2'));
    expect(NameValidator.isValid(name), isTrue);
  });

  test('every MIDI effect kind makes a usable name', () {
    for (final kind in MidiDeviceKind.values) {
      final name = DeviceNames.fromKind(kind.name);
      expect(DeviceNames.check(name), isNull, reason: name);
    }
    expect(DeviceNames.fromKind('spectralMap'), 'spectral_map');
  });
}
