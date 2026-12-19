import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/midi/graph/state_match_condition.dart';
import 'package:phi/domain/mix/mix_strip.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/tracks/device_preset.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/edit/device_commands.dart';
import 'package:phi/domain/tracks/edit/patch_effects.dart';
import 'package:phi/domain/tracks/edit/rack_chain_location.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_tree.dart';

import '../track_fixtures.dart';
import 'edit_session.dart';

void main() {
  final bass = addr('track.bass');
  final drums = addr('track.drums');
  final verb = addr('track.verb');

  late EditSession session;
  late ProjectRegistry registry;
  late DeviceCommands commands;

  EffectDevice effect(FxKind kind, {String? name}) =>
      EffectDevice(FxDefinition(kind: kind), name: name);
  final sine = InstrumentDevice.synth(const SineSynth());

  // bass: transpose, rack [up | inner [inversion | -]] → keys → delay, patch.
  // drums: a group nothing was set on yet, holding kick.
  void build(ProjectRegistry registry) {
    for (final target in ['patch.grain', 'state.bridge', 'state.verse']) {
      registry.createEntity(addr(target));
    }
    registry
      ..createEntity(bass, payload: fullTrack())
      ..createEntity(addr('track.drums.kick'), payload: Track())
      ..createEntity(verb, payload: ReturnTrack());
  }

  setUp(() {
    session = EditSession(build);
    registry = session.registry;
    commands = DeviceCommands(registry);
  });
  tearDown(() => session.dispose());

  Track track() => TrackTree(registry).trackAt(bass)!;
  List<String> names(EntityAddress address) => [
    for (final device in TrackTree(registry).payloadAt(address)!.allDevices)
      device.name,
  ];

  test('the fixture reads as expected', () {
    expect(names(bass), [
      'transpose',
      'rack',
      'up',
      'inner',
      'inversion',
      'keys',
      'delay',
      'patch',
    ]);
  });

  test('a device goes into its own section, under a free name', () {
    session
      ..run(commands.addDevice(bass, transposeDevice(5)))
      ..run(commands.addDevice(bass, effect(FxKind.basicDelay), index: 0))
      ..run(commands.addDevice(verb, effect(FxKind.phaser)));
    expect(track().midi.map((d) => d.name), [
      'transpose',
      'rack',
      'transpose_2',
    ]);
    expect(track().effects.map((d) => d.name), ['delay_2', 'delay', 'patch']);
    expect(names(verb), ['phaser']);
  });

  test('an instrument replaces the one that is there', () {
    session.run(commands.addDevice(bass, sine.copyWith(name: 'keys')));
    expect(track().instrument, sine.copyWith(name: 'keys'));
    session.run(commands.removeDevice(bass, 'keys'));
    expect(track().instrument, isNull);
    session.run(commands.addDevice(bass, sine));
    expect(track().instrument, sine);
  });

  test('a device only goes where its type fits', () {
    const inRack = RackChainLocation('inner', 1);
    expect(commands.accepts(bass, DeviceSection.midi), isTrue);
    expect(commands.accepts(bass, DeviceSection.midi, chain: inRack), isTrue);
    expect(
      commands.accepts(bass, DeviceSection.effects, chain: inRack),
      isFalse,
    );
    expect(commands.accepts(verb, DeviceSection.effects), isTrue);
    expect(commands.accepts(verb, DeviceSection.midi), isFalse);
    expect(commands.accepts(drums, DeviceSection.instrument), isFalse);
    expect(commands.accepts(addr('track.no'), DeviceSection.effects), isFalse);

    expect(() => commands.addDevice(verb, sine), throwsArgumentError);
    expect(
      () => commands.addDevice(drums, transposeDevice(1)),
      throwsArgumentError,
    );
    expect(
      () => commands.addDevice(bass, effect(FxKind.phaser), chain: inRack),
      throwsArgumentError,
    );
    expect(
      () => commands.addDevice(
        bass,
        transposeDevice(1),
        chain: const RackChainLocation('inner', 2),
      ),
      throwsArgumentError,
    );
  });

  test('a group nothing was set on yet can get effects, and undo it', () {
    session
      ..run(
        commands.addDevice(
          drums,
          EffectDevice(
            FxDefinition(
              kind: FxKind.patcherInsert,
              patch: addr('patch.grain'),
            ),
          ),
        ),
      )
      // 'kick' is a track in this group, so the device gets another name.
      ..run(commands.addDevice(drums, effect(FxKind.phaser, name: 'kick')));
    expect(names(drums), ['patch', 'kick_2']);
  });

  test('devices reorder within their section and between rack chains', () {
    session
      ..run(commands.moveDevice(bass, 'transpose', 1))
      ..run(commands.moveDevice(bass, 'delay', 1));
    expect(track().midi.map((d) => d.name), ['rack', 'transpose']);
    expect(track().effects.map((d) => d.name), ['patch', 'delay']);

    session
      ..run(
        commands.moveDevice(
          bass,
          'transpose',
          0,
          chain: const RackChainLocation('inner', 1),
        ),
      )
      ..run(commands.moveDevice(bass, 'up', 0));
    expect(names(bass).take(5), [
      'up',
      'rack',
      'inner',
      'inversion',
      'transpose',
    ]);
  });

  test('a move that changes nothing is no step, and a rack stays out of '
      'itself', () {
    expect(commands.moveDevice(bass, 'transpose', 0), isNull);
    expect(commands.moveDevice(bass, 'keys', 3), isNull);
    expect(
      () => commands.moveDevice(
        bass,
        'rack',
        0,
        chain: const RackChainLocation('inner', 1),
      ),
      throwsArgumentError,
    );
    expect(
      () => commands.moveDevice(
        bass,
        'delay',
        0,
        chain: const RackChainLocation('rack', 0),
      ),
      throwsArgumentError,
    );
  });

  test('removing a rack removes what is in it', () {
    session
      ..run(commands.removeDevice(bass, 'inversion'))
      ..run(commands.removeDevice(bass, 'rack'))
      ..run(commands.removeDevice(bass, 'patch'));
    expect(names(bass), ['transpose', 'keys', 'delay']);
    expect(registry.referrersOf(addr('patch.grain')), isEmpty);
    expect(registry.referrersOf(addr('state.bridge')), isEmpty);
  });

  test('renaming follows the name rules', () {
    session
      ..run(commands.renameDevice(bass, 'inversion', 'mirror'))
      ..run(commands.renameDevice(bass, 'keys', 'lead'));
    expect(track().deviceNamed('mirror'), isNotNull);
    expect(track().instrument!.name, 'lead');
    expect(commands.renameDevice(bass, 'lead', 'lead'), isNull);
    for (final refused in ['delay', 'volume', 'Not Valid']) {
      expect(
        () => commands.renameDevice(bass, 'lead', refused),
        throwsArgumentError,
      );
    }
    commands.addDevice(drums, effect(FxKind.phaser))!.apply();
    expect(
      () => commands.renameDevice(drums, 'phaser', 'kick'),
      throwsArgumentError,
    );
  });

  test('every device can be switched', () {
    session
      ..run(commands.setDeviceActive(bass, 'up', active: false))
      ..run(commands.setDeviceActive(bass, 'keys', active: false))
      ..run(commands.setDeviceActive(bass, 'delay', active: true));
    expect(track().deviceNamed('up')!.active, isFalse);
    expect(track().instrument!.active, isFalse);
    expect(track().deviceNamed('delay')!.active, isTrue);
    expect(commands.setDeviceActive(bass, 'up', active: false), isNull);
  });

  test('parameters change in place', () {
    final delay = track().deviceNamed('delay')! as EffectDevice;
    final rack = track().deviceNamed('inner')! as MidiRackDevice;
    session
      ..run(
        commands.changeDevice(
          bass,
          delay.withFx(delay.fx.withParam('impact', 0.9)),
        ),
      )
      ..run(commands.changeDevice(bass, transposeDevice(-2, name: 'up')))
      ..run(
        commands.changeDevice(
          bass,
          rack.withChains([
            ...rack.chains,
            MidiRackChain(
              condition: StateMatchCondition(addr('state.verse')),
              devices: [transposeDevice(1, name: 'extra')],
            ),
          ]),
        ),
      );
    expect(
      (track().deviceNamed('delay')! as EffectDevice).fx.params['impact'],
      0.9,
    );
    expect(track().deviceNamed('up'), transposeDevice(-2, name: 'up'));
    expect(track().deviceNamed('extra'), isNotNull);
    expect(registry.referrersOf(addr('state.verse')), {bass});

    expect(commands.changeDevice(bass, track().instrument!), isNull);
    // Another section, a name that is not there, a nested name that is taken.
    expect(
      () => commands.changeDevice(bass, effect(FxKind.phaser, name: 'up')),
      throwsArgumentError,
    );
    expect(() => commands.changeDevice(bass, sine), throwsArgumentError);
    expect(
      () => commands.changeDevice(
        bass,
        rack.withChains([
          MidiRackChain(devices: [transposeDevice(1, name: 'delay')]),
        ]),
      ),
      throwsArgumentError,
    );
  });

  test('a preset saves a device and is copied back out', () {
    session
      ..run(commands.savePreset(bass, 'delay'))
      ..run(commands.savePreset(bass, 'rack', presetName: 'Delay'))
      ..run(commands.savePreset(bass, 'keys', presetName: 'Glass Bells'));
    expect(registry.childrenOfKind('preset').map((node) => node.name), [
      'delay',
      'delay_2',
      'glass_bells',
    ]);
    expect(
      registry.entityAt(addr('preset.delay'))!.payload,
      isA<DevicePreset>(),
    );

    session
      ..run(commands.insertPreset(bass, addr('preset.delay'), index: 0))
      ..run(commands.insertPreset(bass, addr('preset.delay_2')))
      ..run(commands.insertPreset(verb, addr('preset.delay')));
    expect(track().effects.map((d) => d.name), ['delay_2', 'delay', 'patch']);
    expect(track().midi.last.name, 'rack_2');

    // A copy: changing it changes neither the preset nor the other device.
    final copy = track().deviceNamed('delay_2')! as EffectDevice;
    final saved = registry.entityAt(addr('preset.delay'))!.payload;
    final first = track().deviceNamed('delay');
    session.run(
      commands.changeDevice(bass, copy.withFx(copy.fx.withParam('taps', 5))),
    );
    expect(registry.entityAt(addr('preset.delay'))!.payload, saved);
    expect(track().deviceNamed('delay'), first);

    expect(
      () => commands.insertPreset(verb, addr('preset.glass_bells')),
      throwsArgumentError,
    );
    expect(
      () => commands.insertPreset(bass, addr('preset.nope')),
      throwsArgumentError,
    );
    expect(() => commands.savePreset(bass, 'nope'), throwsArgumentError);
  });

  group('a patch is an effect in only one place', () {
    final grain = addr('patch.grain');
    final wrapper = addr('fx.grain');

    late EditSession session;

    tearDown(() => session.dispose());

    EffectDevice patchDevice() => EffectDevice(
      FxDefinition(kind: FxKind.patcherInsert, patch: grain),
      name: 'grain',
    );

    /// `bass` has the patch when [onTrack]; the `mix.` strip and group bus have
    /// it when [onMix].
    DeviceCommands build({bool onTrack = false, bool onMix = false}) {
      final strip = MixStrip(
        voice: 1,
        inserts: [addr('fx.crush'), if (onMix) wrapper],
      );
      session = EditSession((registry) {
        registry
          ..createEntity(grain)
          ..createEntity(
            wrapper,
            payload: FxDefinition(
              kind: FxKind.patcherInsert,
              patch: grain,
            ).toJson(),
          )
          ..createEntity(
            addr('fx.crush'),
            payload: const FxDefinition(kind: FxKind.compressor).toJson(),
          )
          ..createEntity(addr('mix.strip'), payload: strip.toJson())
          ..createGroup(addr('mix.bus'), payload: strip.toJson())
          ..createEntity(
            bass,
            payload: Track(
              effects: [effect(FxKind.phaser), if (onTrack) patchDevice()],
            ),
          )
          ..createEntity(verb, payload: ReturnTrack());
      });
      return DeviceCommands(session.registry);
    }

    List<String> effects(EntityAddress track) => [
      for (final device in TrackTree(
        session.registry,
      ).payloadAt(track)!.effects)
        device.name,
    ];
    EntityAddress? place() => PatchEffects(session.registry).placeOf(grain);

    test('adding it to another track moves it, in one step', () {
      final commands = build(onTrack: true);
      expect(place(), bass);
      session.run(commands.addDevice(verb, patchDevice()));
      expect(effects(bass), ['phaser']);
      expect(effects(verb), ['grain']);
      expect(place(), verb);
    });

    test('adding it to the same track moves it there', () {
      final commands = build(onTrack: true);
      session.run(commands.addDevice(bass, patchDevice(), index: 0));
      expect(effects(bass), ['grain', 'phaser']);
    });

    test('it leaves the inserts of the old mix, whose fx stays', () {
      final commands = build(onMix: true);
      expect(place(), addr('mix.strip'));
      session.run(commands.addDevice(bass, patchDevice()));
      expect(place(), bass);
      final registry = session.registry;
      for (final payload in [
        registry.entityAt(addr('mix.strip'))!.payload,
        registry.groupAt(addr('mix.bus'))!.payload,
      ]) {
        final strip = MixStrip.fromJson((payload! as Map).cast());
        expect(strip.inserts, [addr('fx.crush')]);
      }
      expect(registry.contains(wrapper), isTrue);
    });

    test('a preset moves it too', () {
      final commands = build(onTrack: true);
      session
        ..run(commands.savePreset(bass, 'grain'))
        ..run(commands.insertPreset(verb, addr('preset.grain')));
      expect(effects(bass), ['phaser']);
      expect(effects(verb), ['patch']);
    });
  });
}
