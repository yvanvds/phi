import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/synth/fm_synth.dart';
import 'package:phi/domain/synth/sample_recipe.dart';
import 'package:phi/domain/synth/sampler_synth.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/device_names.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/instrument_kind.dart';

import '../track_fixtures.dart';

void main() {
  test('every instrument kind survives JSON', () {
    final instruments = [
      InstrumentDevice.synth(const SineSynth(voiceCount: 3)),
      InstrumentDevice.synth(const VaSynth()),
      InstrumentDevice.synth(const FmSynth(patchIndex: 7)),
      InstrumentDevice.synth(
        const SamplerSynth(recipe: SampleRecipe(file: 'assets/kick.wav')),
      ),
      InstrumentDevice.external(channel: 10, name: 'moog', active: false),
    ];
    expect(instruments.map((i) => i.kind), InstrumentKind.values);
    for (final instrument in instruments) {
      expect(InstrumentDevice.fromJson(instrument.toJson()), instrument);
    }
  });

  test('an external channel is 1 to 16', () {
    expect(() => InstrumentDevice.external(channel: 0), throwsRangeError);
    expect(() => InstrumentDevice.external(channel: 17), throwsRangeError);
    expect(InstrumentDevice.external(channel: 16).withChannel(1).channel, 1);
    for (final channel in [null, 0, 17]) {
      expect(
        () => InstrumentDevice.fromJson({
          'name': 'x',
          'kind': 'external',
          'params': {'channel': channel},
        }),
        throwsFormatException,
      );
    }
  });

  test('every effect kind survives JSON under a valid default name', () {
    for (final kind in FxKind.values) {
      final device = EffectDevice(
        FxDefinition(kind: kind, params: const {'impact': 0.5}),
      );
      expect(DeviceNames.check(device.name), isNull, reason: device.name);
      expect(EffectDevice.fromJson(device.toJson()), device);
    }
    expect(
      EffectDevice(const FxDefinition(kind: FxKind.highpass)).name,
      'filter',
    );
  });

  test('a parameter edit keeps the name and switch', () {
    final device = EffectDevice(
      FxDefinition(kind: FxKind.patcherInsert, patch: addr('patch.a')),
      name: 'grain',
      active: false,
    );
    final edited = device.withFx(device.fx.withParam('impact', 1));
    expect(edited.name, 'grain');
    expect(edited.active, isFalse);
    expect(edited.references, {addr('patch.a')});
  });

  test('a malformed patch address throws instead of vanishing', () {
    expect(
      () => EffectDevice.fromJson(const {
        'name': 'x',
        'kind': 'patcherInsert',
        'patch': 'Not An Address',
      }),
      throwsFormatException,
    );
  });
}
