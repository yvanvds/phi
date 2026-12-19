import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/builtin_transform_catalog.dart';
import 'package:phi/domain/midi/custom_transform_registry.dart';
import 'package:phi/domain/midi/midi_transform.dart';
import 'package:phi/domain/midi/midi_transform_kind.dart';
import 'package:phi/domain/midi/transforms/custom_transform.dart';
import 'package:phi/domain/midi/transforms/domain_subscription_transform.dart';
import 'package:phi/domain/midi/transforms/splitting_transform.dart';
import 'package:phi/domain/midi/transforms/stub_transform.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/midi/transforms/unbound_custom_transform.dart';
import 'package:phi/domain/midi/transforms/voice_routing_transform.dart';
import 'package:phi/domain/tracks/devices/midi_device.dart';
import 'package:phi/domain/tracks/devices/midi_device_kind.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';

import '../track_fixtures.dart';

void main() {
  test('every built-in transform but route and split is a device', () {
    final kinds = <MidiDeviceKind>{};
    for (final entry in BuiltinTransformCatalog.entries) {
      final transform = entry.build();
      final kind = MidiTransformDevice.kindOf(transform);
      if (transform is VoiceRoutingTransform ||
          transform is SplittingTransform) {
        expect(kind, isNull, reason: entry.name);
        expect(() => MidiTransformDevice(transform), throwsArgumentError);
        continue;
      }
      final device = MidiTransformDevice(transform);
      kinds.add(device.kind);
      expect(MidiDevice.fromJson(device.toJson()), device, reason: entry.name);
    }
    expect(
      kinds,
      MidiDeviceKind.values.toSet()
        ..removeAll([MidiDeviceKind.custom, MidiDeviceKind.rack]),
    );
  });

  test('domain subscription and stubs are refused', () {
    for (final transform in <MidiTransform>[
      const DomainSubscriptionTransform(domainName: 'drum', label: 'd'),
      const StubTransform(kind: MidiTransformKind.struct, label: 's'),
    ]) {
      expect(() => MidiTransformDevice(transform), throwsArgumentError);
    }
    for (final kind in ['voice_routing', 'splitting', 'domain_subscription']) {
      expect(
        () => MidiDevice.fromJson({'name': 'x', 'kind': kind}),
        throwsFormatException,
      );
    }
  });

  test('the name and switch reach the transform', () {
    final device = transposeDevice(3).copyWith(name: 'up', active: false);
    expect(device.transform.label, 'up');
    expect(device.transform.active, isFalse);
    expect((device.transform as TransposeTransform).semitones, 3);
    final edited = device.withTransform(
      device.transform.withParam('semitones', 5),
    );
    expect(edited.name, 'up');
    expect(edited.active, isFalse);
    expect(edited, isNot(device));
  });

  test('a live-coded device keeps its definition through a reload', () {
    final registry = CustomTransformRegistry();
    addTearDown(registry.dispose);
    final definition = registry.register(
      name: 'Octave Up',
      kind: MidiTransformKind.pitch,
      transform: (notes) => notes,
    );
    final device = MidiTransformDevice(definition.instantiate());
    expect(device.name, 'octave_up');
    expect(device.kind, MidiDeviceKind.custom);

    final loaded = MidiDevice.fromJson(device.toJson()) as MidiTransformDevice;
    expect(loaded.transform, isA<UnboundCustomTransform>());
    expect(loaded.resolve(null), same(loaded.transform));
    expect(loaded.toJson(), device.toJson());

    final bound = loaded.resolve(registry);
    expect((bound as CustomTransform).definition, same(definition));
  });

  test('a rack renames nested devices that clash', () {
    final rack = nestedRack().withNamesApartFrom(['rack', 'up', 'inversion']);
    expect(rack.selfAndNested.map((d) => d.name), [
      'rack_2',
      'up_2',
      'inner',
      'inversion_2',
    ]);
  });
}
