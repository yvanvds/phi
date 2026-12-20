import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/midi/custom_transform_registry.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/tracks/devices/device_catalog.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_kind.dart';
import 'package:phi/domain/tracks/devices/midi_device.dart';
import 'package:phi/domain/tracks/devices/midi_device_kind.dart';

void main() {
  test('offers every kind once, under its own label, in its own section', () {
    for (final section in DeviceSection.values) {
      final choices = DeviceCatalog.forSection(section);
      for (final choice in choices) {
        final device = choice.create();
        expect(device.section, section);
        expect(DeviceCatalog.labelOf(device), choice.label);
        // Two picks are two devices that can be on one track.
        expect(choice.create(), isNot(same(device)));
      }
      expect({for (final c in choices) c.label}, hasLength(choices.length));
    }

    Set<String> kinds(DeviceSection section) => {
      for (final choice in DeviceCatalog.forSection(section))
        choice.create().kindName,
    };
    expect(kinds(DeviceSection.midi), {
      for (final kind in MidiDeviceKind.values)
        if (kind != MidiDeviceKind.custom) kind.name,
    });
    expect(kinds(DeviceSection.instrument), {
      for (final kind in InstrumentKind.values) kind.name,
    });
    // A patch needs a `patch.` first.
    expect(kinds(DeviceSection.effects), {
      for (final kind in FxKind.values)
        if (kind != FxKind.patcherInsert) kind.name,
    });
  });

  test('labels are words', () {
    expect(
      [
        for (final choice in DeviceCatalog.forSection(DeviceSection.effects))
          if ((choice.create() as EffectDevice).kind == FxKind.lowpassDelay)
            choice.label,
      ],
      ['lowpass delay'],
    );
  });

  test('live-coded transforms are MIDI effects, named after themselves', () {
    final registry = CustomTransformRegistry()
      ..register(name: 'octave up', transform: (notes) => notes);
    addTearDown(registry.dispose);
    final choice = DeviceCatalog.forSection(
      DeviceSection.midi,
      customTransforms: registry,
    ).last;
    expect(choice.label, 'octave up');
    final device = choice.create() as MidiDevice;
    expect(device.name, 'octave_up');
    expect(device.kind, MidiDeviceKind.custom);

    // Still so after a reopen, before its script has run.
    expect(
      DeviceCatalog.labelOf(MidiDevice.fromJson(device.toJson())),
      'octave up',
    );
  });

  test('patches are audio effects, and say where they are one now', () {
    final choices = DeviceCatalog.forSection(
      DeviceSection.effects,
      patches: {
        EntityAddress.parse('patch.fx.swirl'): null,
        EntityAddress.parse('patch.grain'): EntityAddress.parse('track.bass'),
      },
    ).where((choice) => choice.group == 'patches').toList();
    expect(
      [for (final choice in choices) choice.label],
      ['fx.swirl', 'grain · on bass'],
    );
    final device = choices.first.create() as EffectDevice;
    expect(device.name, 'swirl');
    expect(device.kind, FxKind.patcherInsert);
    expect(device.fx.patch, EntityAddress.parse('patch.fx.swirl'));
  });
}
