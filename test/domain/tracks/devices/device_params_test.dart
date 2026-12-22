import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/fx/fx_param_spec.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/project/name_validator.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/device_catalog.dart';
import 'package:phi/domain/tracks/devices/device_names.dart';
import 'package:phi/domain/tracks/devices/device_params.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/devices/track_device.dart';

import '../track_fixtures.dart';

/// The parameters live code finds on a device (issue #696).
void main() {
  T set<T extends TrackDevice>(T device, String param, double value) =>
      DeviceParams.named(device, param)!.withValue(value) as T;

  final everyKind = <TrackDevice>[
    for (final section in DeviceSection.values)
      for (final choice in DeviceCatalog.forSection(section)) choice.create(),
    nestedRack(),
  ];

  test('every device can be switched on and off', () {
    for (final device in everyKind) {
      expect(DeviceParams.valuesOf(device)['active'], 1);
      final off = set(device, 'active', 0);
      expect(off.active, isFalse);
      expect(set(off, 'active', 1), device);
    }
  });

  test('names are snake case, differ, and hide no verb', () {
    for (final device in everyKind) {
      final names = [for (final param in DeviceParams.of(device)) param.name];
      expect(names.toSet(), hasLength(names.length), reason: device.kindName);
      for (final name in names) {
        expect(NameValidator.isValid(name), isTrue, reason: name);
        expect(DeviceNames.reserved, isNot(contains(name)));
      }
    }
  });

  test('setting a parameter changes it and nothing else', () {
    for (final device in everyKind) {
      for (final param in DeviceParams.of(device)) {
        if (param.name == 'active') continue;
        final value = param.value == param.max
            ? param.min!
            : (param.max ?? param.value + 1);
        final changed = DeviceParams.valuesOf(param.withValue(value));
        expect(changed, {...DeviceParams.valuesOf(device), param.name: value});
      }
    }
  });

  test('an effect has the parameters of its editor, and impact', () {
    final delay = EffectDevice(const FxDefinition(kind: FxKind.lowpassDelay));
    expect(
      DeviceParams.of(delay),
      hasLength(2 + fxParamsFor(FxKind.lowpassDelay).length),
    );
    expect(DeviceParams.valuesOf(delay), containsPair('impact', 1));
  });

  test('the frequency of a filter is its cutoff', () {
    final filter = EffectDevice(const FxDefinition(kind: FxKind.lowpass));
    expect(set(filter, 'cutoff', 800).fx.params, {'frequency': 800});
    expect(DeviceParams.named(filter, 'frequency'), isNull);
  });

  test('a value goes no further than the range', () {
    final synth = InstrumentDevice.synth(const VaSynth());
    double cutoff(double value) =>
        (set(synth, 'cutoff', value).synth! as VaSynth).filter.cutoff;
    expect(cutoff(5), 20);
    expect(cutoff(1e6), 20000);
  });

  test('a whole number is rounded', () {
    final device = set(transposeDevice(0), 'semitones', 6.6);
    expect(
      ((device as TrackDevice) as MidiTransformDevice).transform,
      isA<TransposeTransform>().having((t) => t.semitones, 'semitones', 7),
    );
  });
}
