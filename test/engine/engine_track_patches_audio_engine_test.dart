import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/engine/bridge/real_fx_gateway.dart';
import 'package:phi/engine/bridge/real_materialised_synth.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/bridge/real_synth_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:phi/engine/state/tracks/track_strip_node.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:yse/yse.dart';

import 'test_doubles/fake_midi_gateway.dart';
import 'test_doubles/offline_yse_gateway.dart';
import 'test_support/wall_clock_wait.dart';

/// Patches on tracks are heard (issue #694): a [PhiEngine] on the real audio
/// engine, rendered offline and measured at the meters of two tracks, `bass` and
/// `keys`, and of the master.
void main() {
  EntityAddress at(String dotted) => EntityAddress.parse(dotted);
  final bass = at('track.bass');
  final keys = at('track.keys');
  final drone = at('patch.drone');
  final quiet = at('patch.quiet');

  /// What `patch.quiet` multiplies its input by.
  const factor = 0.1;
  const silence = 1e-4;

  late OfflineYseGateway yse;
  late RealPatcherGateway patchers;
  late FakeMidiGateway midi;
  late PhiEngine engine;
  late ProjectRegistry registry;
  late TracksController tracks;

  /// Fills [patch] with [source] → `~* [amount]` → `~dac`, on the left and on
  /// the right. Each side of an `~adc` is an outlet of its own.
  void build(
    EntityAddress patch,
    String source,
    double amount, {
    String? args,
  }) {
    final id = engine.patches.instanceIdOf(patch)!;
    final from = patchers.createObject(id, source, args: args ?? '');
    final dac = patchers.createObject(id, Obj.dDac);
    for (final side in [0, 1]) {
      final gain = patchers.createObject(id, Obj.dMultiply, args: '$amount');
      patchers
        ..connect(
          id,
          fromHandleId: from,
          outlet: source == Obj.dAdc ? side : 0,
          toHandleId: gain,
          inlet: 0,
        )
        ..connect(
          id,
          fromHandleId: gain,
          outlet: 0,
          toHandleId: dac,
          inlet: side,
        );
    }
  }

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
    registry = ProjectRegistry();
    for (final track in [bass, keys]) {
      registry.createEntity(
        track,
        payload: Track(
          instrument: InstrumentDevice.synth(const SineSynth(voiceCount: 2)),
        ),
      );
    }
    for (final patch in [drone, quiet]) {
      registry.createEntity(patch, payload: PatchPayload.empty);
    }
    engine.bindProject(registry);
    tracks = TracksController(registry: registry, live: engine.tracks);
    build(drone, Obj.dSine, 0.5, args: '440');
    build(quiet, Obj.dAdc, factor);
  });

  tearDown(() async {
    tracks.dispose();
    await engine.dispose();
    registry.dispose();
    await midi.dispose();
  });

  /// The loudest meter readings over a stretch of sound, after what was just
  /// changed has settled. Of the tracks' [output] alone, when given.
  ({double bass, double keys, double master}) listen({int? output}) {
    yse.render(60);
    final nodes = engine.tracks.tree.value;
    final (first, second) = (nodes.first, nodes.last);
    double peakOf(TrackStripNode track) => output == null
        ? track.strip.peak.value
        : yse.channelPeakOutput(
            engine.tracks.channelIdAt(track.strip.address)!,
            output,
          );
    var (a, b, master) = (0.0, 0.0, 0.0);
    yse.render(
      60,
      onBlock: () {
        engine.tracks.updateMeters();
        a = math.max(a, peakOf(first));
        b = math.max(b, peakOf(second));
        master = math.max(master, yse.masterPeak);
      },
    );
    return (bass: a, keys: b, master: master);
  }

  void startDrone() {
    engine.patchLibrary.place(drone, bass);
    expect(engine.patchLibrary.start(drone), isTrue);
    final id = engine.patches.instanceIdOf(drone)!;
    waitUntil(() => patchers.isSourceReady(id), step: () => yse.render(1));
    expect(patchers.isSourceReady(id), isTrue);
  }

  /// Holds a note on both tracks.
  void holdNotes() {
    final instruments = [
      for (final track in [bass, keys]) engine.tracks.instruments.at(track)!,
    ];
    // The engine makes the voices on another thread, and drops a note that
    // comes before them.
    bool ready() => instruments.every(
      (instrument) =>
          ((instrument as SynthTrackInstrument).synth as RealMaterialisedSynth)
              .synth
              .voiceCount ==
          2,
    );
    waitUntil(ready, step: () => yse.render(4));
    expect(ready(), isTrue, reason: 'voices should clone');
    for (final instrument in instruments) {
      instrument.noteOn(60, velocity: 1);
    }
  }

  void addQuietTo(EntityAddress track) => tracks.addDevice(
    track,
    EffectDevice(
      FxDefinition(kind: FxKind.patcherInsert, patch: quiet),
      name: 'quiet',
    ),
  );

  Matcher about(double value) => closeTo(value, value * 0.1);

  group('a patch as a source', () {
    test('is heard on its track and the master, and nowhere else', () {
      expect(listen().master, lessThan(silence));
      startDrone();
      final heard = listen();
      expect(heard.bass, greaterThan(0.05));
      expect(heard.master, greaterThan(0.05));
      expect(heard.keys, lessThan(silence));
    });

    test('follows the fader, the mute and the effects of its track', () {
      startDrone();
      final full = listen();

      registry.updateEntityPayload(bass, Track(volume: 0.5));
      final half = listen();
      expect(half.bass, about(full.bass * 0.5));
      expect(half.master, about(full.master * 0.5));

      registry.updateEntityPayload(bass, Track());
      addQuietTo(bass);
      expect(listen(output: 0).bass, about(full.bass * factor));

      registry.updateEntityPayload(bass, Track(muted: true));
      final muted = listen();
      expect(muted.bass, lessThan(silence));
      expect(muted.master, lessThan(silence));
    });

    test('is still heard after its track is renamed, not once it is gone', () {
      startDrone();
      final before = listen();
      tracks.rename(bass, 'sub');
      expect(listen().bass, about(before.bass));
      tracks.delete(at('track.sub'));
      expect(listen().master, lessThan(silence));
    });
  });

  group('a renamed or moved patch (issue #731)', () {
    final kit = at('patch.kit');

    /// The left peak of `track.bass` in each block, for [blocks] of them.
    List<double> peaks(int blocks) {
      final channel = engine.tracks.channelIdAt(bass)!;
      final heard = <double>[];
      yse.render(
        blocks,
        onBlock: () => heard.add(yse.channelPeakOutput(channel, 0)),
      );
      return heard;
    }

    /// Runs each of [moves] while the sound on `track.bass` plays, and expects
    /// no block after it to be softer than the steady sound was.
    void expectNoGap(List<void Function()> moves) {
      yse.render(60);
      final steady = peaks(40).reduce(math.min);
      expect(steady, greaterThan(0.01));
      for (final move in moves) {
        move();
        expect(peaks(40).reduce(math.min), greaterThan(steady * 0.9));
      }
    }

    late final moves = <void Function()>[
      () => engine.patchLibrary.rename(drone, 'hum'),
      () => engine.patchLibrary.regroup(at('patch.hum'), kit),
      () => engine.patchLibrary.rename(kit, 'rig'),
      () => engine.patchLibrary.regroup(at('patch.rig.hum'), null),
    ];

    test('plays on without a gap as a source', () {
      registry.createGroup(kit);
      startDrone();
      final id = engine.patches.instanceIdOf(drone);
      expectNoGap(moves);
      expect(engine.patches.isRunning(at('patch.hum')), isTrue);
      expect(engine.patches.instanceIdOf(at('patch.hum')), id);

      engine.patchLibrary.stop(at('patch.hum'));
      expect(listen().bass, lessThan(silence));
    });

    test('plays on without a gap as an effect, and still is one', () {
      registry.createGroup(kit);
      startDrone();
      final dry = listen(output: 0);
      addQuietTo(bass);
      expect(listen(output: 0).bass, about(dry.bass * factor));
      expectNoGap([
        () => engine.patchLibrary.rename(quiet, 'soft'),
        () => engine.patchLibrary.regroup(at('patch.soft'), kit),
        () => engine.patchLibrary.rename(kit, 'rig'),
      ]);
      expect(listen(output: 0).bass, about(dry.bass * factor));
    });

    test('plays on when it uses the patch that is renamed', () async {
      // `patch.user` plays an instance of `patch.tone`.
      final tone = at('patch.tone');
      registry.createEntity(tone, payload: PatchPayload.empty);
      final id = engine.patches.instanceIdOf(tone)!;
      final sine = patchers.createObject(id, Obj.dSine, args: '440');
      final out = patchers.createObject(id, Obj.dOutlet, args: '0');
      patchers.connect(
        id,
        fromHandleId: sine,
        outlet: 0,
        toHandleId: out,
        inlet: 0,
      );
      final user = at('patch.user');
      registry.createEntity(user, payload: PatchPayload.empty);
      final editor = engine.patchLibrary.editorFor(user)!;
      editor.createObject(
        desc: editor.objectTypes().singleWhere((d) => d.type == Obj.patcher),
        position: Offset.zero,
        args: tone.format(),
      );
      await pumpEventQueue();
      final native = engine.patches.instanceIdOf(user)!;
      final dac = patchers.createObject(native, Obj.dDac);
      patchers.connect(
        native,
        fromHandleId: patchers
            .enumerate(native)
            .objects
            .singleWhere((o) => o.type == Obj.patcher)
            .handleId,
        outlet: 0,
        toHandleId: dac,
        inlet: 0,
      );
      engine.patchLibrary.place(user, bass);
      expect(engine.patchLibrary.start(user), isTrue);
      waitUntil(
        () => patchers.isSourceReady(native),
        step: () => yse.render(1),
      );

      expectNoGap([
        () => engine.patchLibrary.rename(tone, 'pitch'),
        () => engine.patchLibrary.rename(user, 'player'),
      ]);
      await pumpEventQueue();
      expectNoGap([]);
      final player = engine.patchLibrary.editorFor(at('patch.player'))!;
      expect(player.abstractionReferences, {at('patch.pitch')});
    });
  });

  group('a patch as an effect', () {
    /// Hears `patch.quiet` at [output] on one track, on the other, and back.
    void expectMoves(int output) {
      holdNotes();
      final dry = listen(output: output);
      expect(dry.bass, greaterThan(0.05));
      expect(dry.keys, greaterThan(0.05));

      addQuietTo(bass);
      final onBass = listen(output: output);
      expect(onBass.bass, about(dry.bass * factor));
      expect(onBass.keys, about(dry.keys));

      addQuietTo(keys);
      final onKeys = listen(output: output);
      expect(onKeys.bass, about(dry.bass));
      expect(onKeys.keys, about(dry.keys * factor));

      tracks.undoScope.undo();
      final undone = listen(output: output);
      expect(undone.bass, about(dry.bass * factor));
      expect(undone.keys, about(dry.keys));
    }

    test(
      'changes the sound of the track it is on, and only that one after a '
      'move',
      () => expectMoves(0),
    );

    test('changes the right output too', () => expectMoves(1));

    test('can still be on a track when the engine stops and starts', () async {
      addQuietTo(bass);
      yse.render(10);
      // As a save does: the restart rebuilds the patch from its payload.
      engine.flushPatchPayloads();
      await engine.stop();
      engine.start();
      holdNotes();
      final heard = listen(output: 0);
      expect(heard.bass, about(heard.keys * factor));
    });

    test('on a Mix strip plays on while it is renamed and moved (#734)', () {
      final strip = engine.addChannel(name: 'old');
      engine.patchLibrary.place(drone, at('mix.old'));
      expect(engine.patchLibrary.start(drone), isTrue);
      final id = engine.patches.instanceIdOf(drone)!;
      waitUntil(() => patchers.isSourceReady(id), step: () => yse.render(1));

      /// The softest and the loudest block of the strip, once settled or from
      /// now on.
      (double, double) heard({bool settle = true}) {
        if (settle) yse.render(60);
        final peaks = <double>[];
        yse.render(
          40,
          onBlock: () => peaks.add(yse.channelPeakOutput(strip.id, 0)),
        );
        return (peaks.reduce(math.min), peaks.reduce(math.max));
      }

      final (_, dry) = heard();
      expect(dry, greaterThan(0.05));
      engine.addPatchInsert(strip, quiet);
      final (soft, loud) = heard();
      expect(loud, about(dry * factor));

      final kit = at('patch.kit');
      registry.createGroup(kit);
      for (final move in <void Function()>[
        () => engine.patchLibrary.rename(quiet, 'soft'),
        () => engine.patchLibrary.regroup(at('patch.soft'), kit),
        () => engine.patchLibrary.rename(kit, 'rig'),
      ]) {
        move();
        final (min, max) = heard(settle: false);
        expect(min, greaterThan(soft * 0.9));
        expect(max, lessThan(loud * 1.1));
      }
    });

    test(
      'can still be an insert on a Mix strip when the engine stops',
      () async {
        final strip = engine.addChannel(name: 'old');
        final id = strip.id;
        engine.addPatchInsert(strip, quiet);
        expect(yse.hasInsert(id), isTrue);
        yse.render(10);
        await engine.stop();
      },
    );
  });
}
