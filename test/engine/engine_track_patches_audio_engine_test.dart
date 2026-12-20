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
      registry.createEntity(patch, payload: PatchPayload.empty.toJson());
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
