import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/mix/mix_strip.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/edit/patch_effects.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';

import 'test_doubles/fake_fx_gateway.dart';
import 'test_doubles/fake_midi_gateway.dart';
import 'test_doubles/fake_patcher_gateway.dart';
import 'test_doubles/fake_synth_gateway.dart';
import 'test_doubles/fake_yse_gateway.dart';

/// Patches on tracks (issue #694, design `docs/design/tracks.md` §11), as a
/// source and as an effect, through the real [PhiEngine] with fake gateways.
void main() {
  EntityAddress at(String dotted) => EntityAddress.parse(dotted);
  final bass = at('track.bass');
  final grain = at('patch.grain');

  late FakeYseGateway yse;
  late FakeFxGateway fxs;
  late FakeMidiGateway midi;
  late FakePatcherGateway patchers;
  late PhiEngine engine;
  late ProjectRegistry registry;
  late TracksController tracks;
  late List<ProjectCommand> journal;

  setUp(() {
    yse = FakeYseGateway();
    fxs = FakeFxGateway();
    midi = FakeMidiGateway();
    patchers = FakePatcherGateway();
    engine = PhiEngine(
      yse,
      midiGateway: midi,
      synthGateway: FakeSynthGateway(),
      fxGateway: fxs,
      patcherGateway: patchers,
      telemetryInterval: const Duration(milliseconds: 20),
    )..start();
    registry = ProjectRegistry()
      ..createEntity(bass, payload: Track())
      ..createGroup(at('track.drums'), payload: TrackGroup())
      ..createEntity(at('track.drums.kick'), payload: Track())
      ..createEntity(at('track.verb'), payload: ReturnTrack())
      ..createEntity(
        at('mix.strip'),
        payload: const MixStrip(voice: 1).toJson(),
      )
      ..createEntity(grain, payload: PatchPayload.empty.toJson());
    journal = [];
    engine.bindProject(registry, recordCommand: journal.add);
    tracks = TracksController(registry: registry, live: engine.tracks);
  });

  tearDown(() async {
    tracks.dispose();
    await engine.dispose();
    registry.dispose();
    await midi.dispose();
    await yse.dispose();
  });

  int channelOf(String track) => engine.tracks.channelIdAt(at(track))!;

  group('as a source', () {
    FakeInstance source() =>
        patchers.instances[engine.patches.instanceIdOf(grain)]!;

    void play(String bus) {
      engine.patchLibrary.place(grain, at(bus));
      expect(engine.patchLibrary.start(grain), isTrue);
    }

    /// How often the source was mounted or unmounted.
    int mounts() => patchers.calls
        .where((call) => RegExp('^(un)?mount').hasMatch(call))
        .length;

    test('the picker lists master, the tracks in order, and the old mix', () {
      expect(
        [
          for (final bus in engine.patchBusOptions())
            (bus.group, bus.label, '${bus.address}'),
        ],
        [
          (null, 'master', 'mix.master'),
          ('tracks', 'bass', 'track.bass'),
          ('tracks', 'drums', 'track.drums'),
          ('tracks', 'drums.kick', 'track.drums.kick'),
          ('tracks', 'verb', 'track.verb'),
          ('mix', 'strip', 'mix.strip'),
        ],
      );
    });

    test('it plays on the channel of a track, a group and a return', () {
      for (final bus in [
        'track.bass',
        'track.drums',
        'track.drums.kick',
        'track.verb',
      ]) {
        play(bus);
        expect(source().mounted, isTrue);
        expect(source().mountedBus, channelOf(bus), reason: bus);
      }
    });

    test('it plays on without a gap while its track is renamed, grouped and '
        'put back', () {
      play('track.bass');
      final channel = channelOf('track.bass');
      final before = mounts();

      tracks
        ..rename(bass, 'sub')
        ..move(at('track.sub'), group: at('track.drums'));
      expect(engine.patches.placementOf(grain), at('track.drums.sub'));
      tracks.undoScope
        ..undo()
        ..undo();
      expect(engine.patches.placementOf(grain), bass);
      tracks.undoScope.redo();
      expect(engine.patches.placementOf(grain), at('track.sub'));

      expect(source().mountedBus, channel);
      expect(mounts(), before);
      expect(engine.lastPatchNotice.value, isNull);
    });

    test('it stops with a notice when its track is deleted', () {
      play('track.bass');
      tracks.delete(bass);
      expect(source().mounted, isFalse);
      expect(engine.patches.isRunning(grain), isFalse);
      expect(engine.lastPatchNotice.value!.bus, bass);
      expect(engine.patchLibrary.start(grain), isFalse);

      // Back, but silent until it is started again.
      tracks.undoScope.undo();
      expect(source().mounted, isFalse);
      expect(engine.patchLibrary.start(grain), isTrue);
      expect(source().mountedBus, channelOf('track.bass'));
    });
  });

  group('as an effect', () {
    EffectDevice device() => EffectDevice(
      FxDefinition(kind: FxKind.patcherInsert, patch: grain),
      name: 'grain',
    );

    /// The channels that run the patch.
    List<int> runningOn() => [
      for (final chain in fxs.chains)
        if (chain.attached)
          for (final handle in chain.walkFromHead())
            if (handle.patchInstanceId != null) ...[
              if (handle.patchInstanceId == engine.patches.instanceIdOf(grain))
                chain.busChannelId,
            ],
    ];

    test('it moves between tracks, a group and a return', () {
      for (final track in ['track.bass', 'track.drums', 'track.verb']) {
        tracks.addDevice(at(track), device());
        expect(runningOn(), [channelOf(track)], reason: track);
        expect(PatchEffects(registry).placeOf(grain), at(track));
      }
      tracks.undoScope.undo();
      expect(runningOn(), [channelOf('track.drums')]);
    });

    test('it goes when its track is deleted, and the patch stays', () {
      tracks.addDevice(bass, device());
      tracks.delete(bass);
      expect(runningOn(), isEmpty);
      expect(engine.patches.isOpen(grain), isTrue);
      expect(tracks.placeOfPatchEffect(grain), isNull);

      tracks.undoScope.undo();
      expect(runningOn(), [channelOf('track.bass')]);
    });

    test('it moves from a track to an insert of the old mix and back', () {
      tracks.addDevice(bass, device());
      final strip = engine.channels.value.single;
      expect(engine.busHoldingInsert(grain), bass);

      engine.addPatchInsert(strip, grain);
      expect(TrackTree(registry).trackAt(bass)!.effects, isEmpty);
      expect(runningOn(), [strip.id]);
      expect(engine.busHoldingInsert(at('fx.grain')), at('mix.strip'));
      expect(journal, isNotEmpty);

      tracks.addDevice(bass, device());
      expect(engine.channelInserts(strip), isEmpty);
      expect(runningOn(), [channelOf('track.bass')]);
    });

    test('it never runs twice, also when an undo brings a device back', () {
      tracks
        ..addDevice(bass, device())
        ..removeDevice(bass, 'grain');
      final strip = engine.channels.value.single;
      engine.addPatchInsert(strip, grain);
      tracks.undoScope.undo();
      expect(TrackTree(registry).trackAt(bass)!.effects, hasLength(1));
      expect(runningOn(), [strip.id]);

      engine.removeChannelInsert(strip, 0);
      expect(runningOn(), [channelOf('track.bass')]);

      // Not through a command: two tracks with the same patch.
      registry.updateEntityPayload(
        at('track.drums.kick'),
        Track(effects: [device()]),
      );
      expect(runningOn(), [channelOf('track.bass')]);
    });
  });
}
