import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/engine/bridge/real_fx_gateway.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/bridge/real_synth_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:yse/yse.dart';

import 'test_doubles/fake_midi_gateway.dart';
import 'test_doubles/offline_yse_gateway.dart';
import 'test_support/wall_clock_wait.dart';

/// A patch has a left and a right (issue #710): a [PhiEngine] on the real
/// audio engine, rendered offline, with `patch.source` playing and
/// `patch.effect` processing it. Every output is measured on its own, at the
/// meters of the bus and of the master.
void main() {
  EntityAddress at(String dotted) => EntityAddress.parse(dotted);
  final bass = at('track.bass');
  final master = at('mix.master');
  final source = at('patch.source');
  final effect = at('patch.effect');

  const silence = 1e-4;

  /// What a patch plays at on each side, as a source.
  const panned = math.sqrt1_2;

  late OfflineYseGateway yse;
  late RealPatcherGateway patchers;
  late FakeMidiGateway midi;
  late PhiEngine engine;
  late ProjectRegistry registry;
  late TracksController tracks;

  setUp(() {
    yse = OfflineYseGateway()..requestedSampleRate = 48000;
    patchers = RealPatcherGateway(busResolver: yse.busResolver());
    midi = FakeMidiGateway();
    engine = PhiEngine(
      yse,
      patcherGateway: patchers,
      midiGateway: midi,
      synthGateway: RealSynthGateway(busResolver: yse.busResolver()),
      fxGateway: RealFxGateway(
        busResolver: yse.busResolver(),
        patcherInsertSource: patchers,
      ),
      telemetryInterval: const Duration(hours: 1),
    )..start();
    registry = ProjectRegistry()..createEntity(bass, payload: Track());
    for (final patch in [source, effect]) {
      registry.createEntity(patch, payload: PatchPayload.empty.toJson());
    }
    engine.bindProject(registry);
    tracks = TracksController(registry: registry, live: engine.tracks);
  });

  tearDown(() async {
    tracks.dispose();
    await engine.dispose();
    registry.dispose();
    await midi.dispose();
  });

  int instance(EntityAddress patch) => engine.patches.instanceIdOf(patch)!;

  void cord(int patch, int from, int outlet, int to, int inlet) =>
      patchers.connect(
        patch,
        fromHandleId: from,
        outlet: outlet,
        toHandleId: to,
        inlet: inlet,
      );

  /// Fills `patch.source`: a sine at [left] into the left inlet of its `~dac`,
  /// one at [right] into the right. Null leaves the inlet without a cord.
  void buildSource({double? left, double? right}) {
    final id = instance(source);
    final dac = patchers.createObject(id, Obj.dDac);
    for (final (inlet, level) in [left, right].indexed) {
      if (level == null) continue;
      final sine = patchers.createObject(id, Obj.dSine, args: '440');
      final gain = patchers.createObject(id, Obj.dMultiply, args: '$level');
      cord(id, sine, 0, gain, 0);
      cord(id, gain, 0, dac, inlet);
    }
  }

  /// Fills `patch.effect`: for each of [cords], an `~adc` outlet times a gain
  /// into a `~dac` inlet.
  void buildEffect(List<({int from, double gain, int to})> cords) {
    final id = instance(effect);
    final adc = patchers.createObject(id, Obj.dAdc);
    final dac = patchers.createObject(id, Obj.dDac);
    for (final (:from, :gain, :to) in cords) {
      final times = patchers.createObject(id, Obj.dMultiply, args: '$gain');
      cord(id, adc, from, times, 0);
      cord(id, times, 0, dac, to);
    }
  }

  void play(EntityAddress bus) {
    engine.patchLibrary.place(source, bus);
    expect(engine.patchLibrary.start(source), isTrue);
    bool ready() => patchers.isSourceReady(instance(source));
    waitUntil(ready, step: () => yse.render(1));
    expect(ready(), isTrue);
  }

  /// The loudest reading of each of the first [outputs] outputs of [channel],
  /// or of the master, once what was just changed has settled.
  List<double> listen({int? channel, int outputs = 2}) {
    yse.render(60);
    final peaks = List.filled(outputs, 0.0);
    yse.render(
      60,
      onBlock: () {
        for (var i = 0; i < outputs; i++) {
          final peak = channel == null
              ? yse.masterPeakOutput(i)
              : yse.channelPeakOutput(channel, i);
          peaks[i] = math.max(peaks[i], peak);
        }
      },
    );
    return peaks;
  }

  Matcher reads(List<double> levels) => pairwiseCompare<double, double>(
    levels,
    (expected, actual) => expected == 0
        ? actual < silence
        : (actual - expected).abs() < expected * 0.02,
    'reads within 2% of, or silent at',
  );

  /// The buses a patch can play on, and the gateway channel behind each.
  final buses = <String, ({EntityAddress address, int? channel}) Function()>{
    'a track': () => (address: bass, channel: engine.tracks.channelIdAt(bass)),
    'a Mix strip': () =>
        (address: at('mix.old'), channel: engine.addChannel(name: 'old').id),
    'the master': () => (address: master, channel: null),
  };

  group('as a source', () {
    for (final MapEntry(key: name, value: open) in buses.entries) {
      test('left plays left and right plays right on $name', () {
        final bus = open();
        buildSource(left: 0.5, right: 0.2);
        play(bus.address);
        final expected = reads([0.5 * panned, 0.2 * panned]);
        expect(listen(channel: bus.channel), expected);
        expect(listen(), expected, reason: 'at the master');
      });

      test('only the left inlet wired is silent on the right on $name', () {
        final bus = open();
        buildSource(left: 0.5);
        play(bus.address);
        expect(listen(channel: bus.channel), reads([0.5 * panned, 0]));
      });
    }

    test('a patch wired to the right inlet alone plays on the right', () {
      buildSource(right: 0.5);
      play(bass);
      expect(listen(), reads([0, 0.5 * panned]));
    });

    test('one signal into both inlets is as loud as a mono sound', () {
      buildSource(left: 0.5, right: 0.5);
      play(bass);
      final patch = listen();
      engine.patchLibrary.stop(source);
      expect(listen(), reads([0, 0]));

      // The engine's own idea of a centred mono source: a patcher with one
      // output, mounted the plain way. This is how every patch used to play.
      final mono = Patcher(mainOutputs: 1);
      final sine = mono.createObject(Obj.dSine, args: '440');
      final gain = mono.createObject(Obj.dMultiply, args: '0.5');
      final dac = mono.createObject(Obj.dDac);
      mono
        ..connect(sine, outlet: 0, to: gain, inlet: 0)
        ..connect(gain, outlet: 0, to: dac, inlet: 0);
      final sound = Sound.fromPatcher(mono)..play();
      waitUntil(() => sound.isReady, step: () => yse.render(1));
      expect(patch, reads(listen()));
      sound.dispose();
      mono.dispose();
    });
  });

  group('as an effect', () {
    /// Puts `patch.effect` on the bus [name] names and returns its channel.
    int insertOn(String name) {
      if (name == 'a Mix strip') {
        final strip = engine.addChannel(name: 'old');
        engine.addPatchInsert(strip, effect);
        play(at('mix.old'));
        return strip.id;
      }
      tracks.addDevice(
        bass,
        EffectDevice(
          FxDefinition(kind: FxKind.patcherInsert, patch: effect),
          name: 'effect',
        ),
      );
      play(bass);
      return engine.tracks.channelIdAt(bass)!;
    }

    for (final name in ['a track', 'a Mix strip']) {
      test('each side goes through its own side of the patch on $name', () {
        buildSource(left: 0.5, right: 0.2);
        buildEffect([
          (from: 0, gain: 0.5, to: 0),
          (from: 1, gain: 0.25, to: 1),
        ]);
        final heard = listen(channel: insertOn(name));
        expect(heard, reads([0.5 * panned * 0.5, 0.2 * panned * 0.25]));
      });

      test('a silent side stays silent on $name', () {
        buildSource(left: 0.5);
        buildEffect([(from: 0, gain: 0.5, to: 0), (from: 1, gain: 1, to: 1)]);
        final heard = listen(channel: insertOn(name));
        expect(heard, reads([0.5 * panned * 0.5, 0]));
      });

      test('the right goes silent, not dry, with no cord into the right '
          'inlet on $name', () {
        buildSource(left: 0.5, right: 0.2);
        buildEffect([(from: 0, gain: 1, to: 0)]);
        final heard = listen(channel: insertOn(name));
        expect(heard, reads([0.5 * panned, 0]));
      });
    }

    test('crossed cords swap the sides', () {
      buildSource(left: 0.5, right: 0.2);
      buildEffect([(from: 0, gain: 1, to: 1), (from: 1, gain: 1, to: 0)]);
      final heard = listen(channel: insertOn('a track'));
      expect(heard, reads([0.2 * panned, 0.5 * panned]));
    });
  });

  group('on other speaker layouts', () {
    /// Changes the speaker layout while `patch.source` plays on the track, as
    /// the settings do under an open project.
    ///
    /// The track has to be heard first (issue #721). The engine places the
    /// speakers of a channel that is in the mix along with the new layout, but
    /// one it is still setting up on its worker thread can miss them. That
    /// channel then plays the same level from every speaker, and keeps doing so
    /// (yvanvds/dart-yse#172).
    void changeLayout(ChannelType layout, int outputs) {
      final channel = engine.tracks.channelIdAt(bass)!;
      bool heard() => yse.channelPeakOutput(channel, 0) > silence;
      waitUntil(heard, step: () => yse.render(1));
      expect(heard(), isTrue, reason: 'the track should be in the mix');
      System.instance.setChannelConfiguration(layout, outputs);
      yse.render(1);
      expect(yse.masterOutputCount, outputs);
    }

    test('a source is spread over four speakers, left to the left', () {
      buildSource(left: 0.5);
      play(bass);
      changeLayout(ChannelType.quad, 4);
      final [frontLeft, frontRight, backLeft, backRight] = listen(
        channel: engine.tracks.channelIdAt(bass),
        outputs: 4,
      );
      expect(frontLeft, greaterThan(4 * frontRight));
      expect(backLeft, greaterThan(4 * backRight));
    });

    test('a single output plays both sides of a source, and an effect takes '
        'its left side only', () {
      buildSource(left: 0.5, right: 0.2);
      play(bass);
      changeLayout(ChannelType.mono, 1);
      final channel = engine.tracks.channelIdAt(bass)!;
      final dry = listen(channel: channel, outputs: 1);
      expect(dry, reads([(0.5 + 0.2) * panned]));
      buildEffect([(from: 0, gain: 0.1, to: 0), (from: 1, gain: 1, to: 1)]);
      tracks.addDevice(
        bass,
        EffectDevice(
          FxDefinition(kind: FxKind.patcherInsert, patch: effect),
          name: 'effect',
        ),
      );
      expect(listen(channel: channel, outputs: 1), reads([dry.single * 0.1]));
    });

    test('outputs beyond the second pass an effect dry', () {
      buildSource(left: 0.5, right: 0.5);
      play(bass);
      changeLayout(ChannelType.quad, 4);
      final channel = engine.tracks.channelIdAt(bass)!;
      final dry = listen(channel: channel, outputs: 4);
      expect(dry, everyElement(greaterThan(0.01)));
      buildEffect([(from: 0, gain: 0.1, to: 0), (from: 1, gain: 0.1, to: 1)]);
      tracks.addDevice(
        bass,
        EffectDevice(
          FxDefinition(kind: FxKind.patcherInsert, patch: effect),
          name: 'effect',
        ),
      );
      expect(
        listen(channel: channel, outputs: 4),
        reads([dry[0] * 0.1, dry[1] * 0.1, dry[2], dry[3]]),
      );
    });
  });
}
