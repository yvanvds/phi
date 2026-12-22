import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/remove_entity_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_send.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:phi/engine/state/tracks/track_strip.dart';

import 'test_doubles/fake_fx_gateway.dart';
import 'test_doubles/fake_midi_gateway.dart';
import 'test_doubles/fake_midi_transport.dart';
import 'test_doubles/fake_patcher_gateway.dart';
import 'test_doubles/fake_synth_gateway.dart';
import 'test_doubles/fake_yse_gateway.dart';

/// `track.` entities as engine channels, instruments and effects (issue #686,
/// design `docs/design/tracks.md` §3–§4), through the real [PhiEngine] with
/// fake gateways.
void main() {
  EntityAddress at(String dotted) => EntityAddress.parse(dotted);

  late FakeYseGateway yse;
  late FakeSynthGateway synths;
  late FakeFxGateway fxs;
  late FakeMidiGateway midi;
  late FakePatcherGateway patcher;
  late PhiEngine engine;
  late ProjectRegistry registry;

  setUp(() {
    yse = FakeYseGateway();
    synths = FakeSynthGateway();
    fxs = FakeFxGateway();
    midi = FakeMidiGateway();
    patcher = FakePatcherGateway();
    engine = PhiEngine(
      yse,
      midiGateway: midi,
      synthGateway: synths,
      fxGateway: fxs,
      patcherGateway: patcher,
      telemetryInterval: const Duration(milliseconds: 20),
    );
    registry = ProjectRegistry();
    engine.start();
    engine.bindProject(registry);
  });

  tearDown(() async {
    await engine.dispose();
    registry.dispose();
    await midi.dispose();
    await yse.dispose();
  });

  TrackStrip strip(String address) => engine.tracks.stripAt(at(address))!;
  int idOf(String address) => engine.tracks.channelIdAt(at(address))!;
  FakeChannel channel(String address) => yse.channels[idOf(address)]!;
  FakeMaterialisedSynth synthOf(String address) =>
      (engine.tracks.instruments.at(at(address))! as SynthTrackInstrument).synth
          as FakeMaterialisedSynth;
  Iterable<FakeFxChain> placedChains() => fxs.chains.where((c) => c.attached);

  InstrumentDevice va({double gain = 0.5, bool active = true}) =>
      InstrumentDevice.synth(VaSynth(gain: gain), active: active);
  EffectDevice lowpass({
    Map<String, double> params = const {},
    String? name,
    bool active = true,
  }) => EffectDevice(
    FxDefinition(kind: FxKind.lowpass, params: params),
    name: name,
    active: active,
  );
  EffectDevice delay() =>
      EffectDevice(const FxDefinition(kind: FxKind.basicDelay));

  void addTrack(String address, [Track? track]) =>
      registry.createEntity(at(address), payload: track ?? Track());
  void update(String address, Object payload) =>
      registry.updateEntityPayload(at(address), payload);

  group('channels', () {
    test('each track, group and return has one, named by its address', () {
      registry
        ..createGroup(at('track.drums'), payload: TrackGroup(volume: 0.5))
        ..createEntity(at('track.drums.kick'), payload: Track(volume: 0.7))
        ..createEntity(at('track.verb'), payload: ReturnTrack(volume: 0.6));

      expect(channel('track.drums').name, 'track.drums');
      expect(channel('track.drums').volume, 0.5);
      expect(channel('track.drums.kick').name, 'track.drums.kick');
      expect(channel('track.drums.kick').parentId, idOf('track.drums'));
      expect(channel('track.drums.kick').volume, 0.7);
      expect(channel('track.verb').isReturn, isTrue);
      expect(channel('track.verb').volume, 0.6);

      final drums = engine.tracks.tree.value.single;
      expect(drums.strip, same(strip('track.drums')));
      expect(drums.children.single.strip, same(strip('track.drums.kick')));
      expect(engine.tracks.returns.value, [strip('track.verb')]);
    });

    test('a track list is only republished when its structure changes', () {
      addTrack('track.bass');
      addTrack('track.keys');
      var published = 0;
      engine.tracks.tree.addListener(() => published++);

      update('track.bass', Track(volume: 0.3));
      expect(published, 0);

      registry.reorderChild(kind: 'track', childName: 'keys', index: 0);
      expect(published, 1);
      expect(engine.tracks.tree.value.first.strip, strip('track.keys'));
    });

    test('mute silences a group, solo keeps its path, returns are exempt', () {
      registry
        ..createGroup(at('track.drums'), payload: TrackGroup())
        ..createEntity(at('track.drums.kick'), payload: Track(soloed: true))
        ..createEntity(at('track.drums.hat'), payload: Track())
        ..createEntity(at('track.bass'), payload: Track())
        ..createEntity(at('track.verb'), payload: ReturnTrack());

      expect(channel('track.drums').volume, 1);
      expect(channel('track.drums.kick').volume, 1);
      expect(channel('track.drums.hat').volume, 0);
      expect(channel('track.bass').volume, 0);
      expect(channel('track.verb').volume, 1);

      registry.updateGroupPayload(at('track.drums'), TrackGroup(muted: true));
      expect(channel('track.drums').volume, 0);
      expect(channel('track.drums.kick').volume, 0);
    });
  });

  group('sends', () {
    test('a send reaches a return that comes later in the project', () {
      addTrack(
        'track.bass',
        Track(
          sends: [TrackSend(to: at('track.verb'), level: 0.4, preFader: true)],
        ),
      );
      expect(channel('track.bass').sends, isEmpty);

      registry.createEntity(at('track.verb'), payload: ReturnTrack());
      final send = channel('track.bass').sends[0]!;
      expect(send.returnId, idOf('track.verb'));
      expect(send.level, 0.4);
      expect(send.preFader, isTrue);

      registry.remove(at('track.verb'));
      expect(channel('track.bass').sends, isEmpty);
    });

    test('a track can have more than the four sends of an old strip', () {
      for (var i = 0; i < 6; i++) {
        registry.createEntity(at('track.r$i'), payload: ReturnTrack());
      }
      addTrack(
        'track.bass',
        Track(
          sends: [for (var i = 0; i < 6; i++) TrackSend(to: at('track.r$i'))],
        ),
      );
      expect(channel('track.bass').sends, hasLength(6));
    });

    test('a send that closes a loop is left out until the loop is gone', () {
      registry
        ..createEntity(at('track.a'), payload: ReturnTrack())
        ..createEntity(at('track.b'), payload: ReturnTrack());
      update('track.b', ReturnTrack(sends: [TrackSend(to: at('track.a'))]));
      update('track.a', ReturnTrack(sends: [TrackSend(to: at('track.b'))]));
      // The first in the project wins.
      expect(channel('track.a').sends, hasLength(1));
      expect(channel('track.b').sends, isEmpty);

      update('track.a', ReturnTrack());
      expect(channel('track.a').sends, isEmpty);
      expect(channel('track.b').sends, hasLength(1));
    });
  });

  group('live levels', () {
    test('a drag is heard, is not saved, and outlives a re-sync', () {
      addTrack('track.bass', Track(volume: 0.8));
      engine.tracks.setLiveVolume(at('track.bass'), 0.3);
      expect(channel('track.bass').volume, 0.3);
      expect(strip('track.bass').volume, 0.3);
      expect(registry.entityAt(at('track.bass'))!.payload, Track(volume: 0.8));

      addTrack('track.keys');
      update('track.bass', Track(volume: 0.8, color: 'voice2'));
      expect(strip('track.bass').volume, 0.3);
      expect(channel('track.bass').volume, 0.3);

      // The command at the end of the drag, and undoing it.
      final command = UpdateEntityPayloadCommand(
        registry,
        at('track.bass'),
        Track(volume: 0.3),
      )..apply();
      expect(channel('track.bass').volume, 0.3);
      command.revert();
      expect(strip('track.bass').volume, 0.8);
      expect(channel('track.bass').volume, 0.8);
    });

    test('a live mute is not saved, until the saved one changes', () {
      registry.createGroup(at('track.low'), payload: TrackGroup());
      addTrack('track.low.bass', Track(volume: 0.8));
      engine.applyLiveBusLevel(at('track.low'), volume: 0.6, muted: true);
      expect(channel('track.low').volume, 0);
      expect(channel('track.low.bass').volume, 0);
      expect(strip('track.low').volume, 0.6);
      expect(registry.groupAt(at('track.low'))!.payload, TrackGroup());

      update('track.low.bass', Track(volume: 0.8, color: 'voice2'));
      expect(strip('track.low').muted, isTrue);

      registry
        ..updateGroupPayload(at('track.low'), TrackGroup(muted: true))
        ..updateGroupPayload(at('track.low'), TrackGroup());
      expect(strip('track.low').muted, isFalse);
      expect(channel('track.low').volume, 0.6);
      expect(channel('track.low.bass').volume, 0.8);
    });

    test('a send drag behaves the same', () {
      registry.createEntity(at('track.verb'), payload: ReturnTrack());
      final sends = [TrackSend(to: at('track.verb'), level: 0.5)];
      addTrack('track.bass', Track(sends: sends));

      engine.tracks.setLiveSendLevel(at('track.bass'), 0, 0.2);
      expect(channel('track.bass').sends[0]!.level, 0.2);
      update('track.bass', Track(sends: sends, muted: true));
      expect(channel('track.bass').sends[0]!.level, 0.2);
      expect(strip('track.bass').sends.single.level, 0.2);

      update('track.bass', Track(sends: [sends.single.copyWith(level: 0.9)]));
      expect(channel('track.bass').sends[0]!.level, 0.9);
    });

    test('meters follow the engine, returns included, and keep their level '
        'through a re-sync', () async {
      addTrack('track.bass');
      registry.createEntity(at('track.verb'), payload: ReturnTrack());
      channel('track.bass').peak = 0.5;
      channel('track.verb').peak = 0.25;
      await engine.telemetry.first;
      expect(strip('track.bass').peak.value, 0.5);
      expect(strip('track.verb').peak.value, 0.25);

      final before = strip('track.bass');
      addTrack('track.keys');
      expect(strip('track.bass'), same(before));
      expect(before.peak.value, 0.5);
    });
  });

  group('instruments', () {
    test('every track has its own synth in its own channel, past 16', () {
      for (var i = 0; i < 20; i++) {
        addTrack('track.t$i', Track(instrument: va()));
      }
      expect(synths.synths, hasLength(20));
      for (var i = 0; i < 20; i++) {
        expect(synthOf('track.t$i').boundBus, idOf('track.t$i'));
      }
    });

    test('a parameter edit is live, another kind builds a new synth', () {
      addTrack('track.keys', Track(instrument: va()));
      final first = synthOf('track.keys');
      var changes = 0;
      engine.tracks.instruments.addListener(() => changes++);

      update('track.keys', Track(instrument: va(gain: 0.9)));
      expect(synthOf('track.keys'), same(first));
      expect(first.definition, const VaSynth(gain: 0.9));
      expect(first.materialiseCount, 1);
      expect(changes, 0);

      // A player must be able to let go of the old synth first.
      final disposedAtNotice = <bool>[];
      engine.tracks.instruments.addListener(
        () => disposedAtNotice.add(first.isDisposed),
      );
      update(
        'track.keys',
        Track(instrument: InstrumentDevice.synth(const SineSynth())),
      );
      expect(synthOf('track.keys'), isNot(same(first)));
      expect(disposedAtNotice, [false]);
      expect(first.isDisposed, isTrue);
      expect(changes, 1);
    });

    test('switching one off silences it and keeps it ready', () {
      addTrack('track.keys', Track(instrument: va()));
      final synth = synthOf('track.keys')..noteOn(60);

      update('track.keys', Track(instrument: va(active: false)));
      expect(engine.tracks.instruments.at(at('track.keys')), isNull);
      expect(synth.heldNotes, isEmpty);
      expect(synth.isDisposed, isFalse);

      update('track.keys', Track(instrument: va()));
      expect(synthOf('track.keys'), same(synth));
    });

    test('a transport reaches only its own track', () {
      addTrack('track.a', Track(instrument: va()));
      addTrack(
        'track.b',
        Track(instrument: InstrumentDevice.external(channel: 10)),
      );
      final instruments = engine.tracks.instruments;
      final onA =
          midi.createTransport(clockName: 'a', tempo: 120) as FakeMidiTransport;
      final onB =
          midi.createTransport(clockName: 'b', tempo: 120) as FakeMidiTransport;

      instruments.at(at('track.a'))!.connect(onA);
      instruments.at(at('track.b'))!.connect(onB);
      expect(onA.connectedSynths, [synthOf('track.a')]);
      expect(onA.midiOutConnected, isFalse);
      expect(onB.connectedSynths, isEmpty);
      expect(onB.midiOutConnected, isTrue);
      expect(instruments.at(at('track.b'))!.channel, 9);
      expect(synths.synths, hasLength(1));

      instruments.at(at('track.a'))!.disconnect(onA);
      expect(onA.connectedSynths, isEmpty);
    });

    test('panic releases the notes', () {
      addTrack('track.keys', Track(instrument: va()));
      final synth = synthOf('track.keys')..noteOn(60);
      engine.panic();
      expect(synth.heldNotes, isEmpty);
    });
  });

  group('effects', () {
    test('tracks, groups and returns carry theirs in order', () {
      registry
        ..createGroup(
          at('track.drums'),
          payload: TrackGroup(effects: [delay()]),
        )
        ..createEntity(
          at('track.verb'),
          payload: ReturnTrack(effects: [delay()]),
        );
      addTrack('track.bass', Track(effects: [lowpass(), delay()]));

      final bass = placedChains().singleWhere(
        (c) => c.busChannelId == idOf('track.bass'),
      );
      expect(bass.walkFromHead().map((h) => h.kind), [
        FxKind.lowpass,
        FxKind.basicDelay,
      ]);
      expect(
        placedChains().map((c) => c.busChannelId),
        containsAll([idOf('track.drums'), idOf('track.verb')]),
      );
    });

    test('edit, switch, rename and reorder keep the live effects', () {
      addTrack(
        'track.bass',
        Track(
          effects: [
            lowpass(params: {'frequency': 400}),
            delay(),
          ],
        ),
      );
      final [filter, echo] = fxs.handles;

      update(
        'track.bass',
        Track(
          effects: [
            delay(),
            lowpass(params: {'frequency': 900}, name: 'tone', active: false),
          ],
        ),
      );
      expect(fxs.handles, [filter, echo]);
      expect(filter.materialiseCount, 1);
      expect(filter.definition.params, {'frequency': 900, 'bypass': 1});
      expect(placedChains().single.walkFromHead(), [echo, filter]);
    });

    test('another kind builds only that effect again', () {
      addTrack('track.bass', Track(effects: [lowpass(), delay()]));
      final [filter, echo] = fxs.handles;
      update(
        'track.bass',
        Track(
          effects: [
            EffectDevice(const FxDefinition(kind: FxKind.highpass)),
            delay(),
          ],
        ),
      );
      expect(filter.isDisposed, isTrue);
      expect(echo.isDisposed, isFalse);
      expect(placedChains().single.walkFromHead(), [fxs.lastHandle, echo]);
    });

    test('undoing the first edit of a parameter brings its default back', () {
      addTrack('track.bass', Track(effects: [lowpass()]));
      final command = UpdateEntityPayloadCommand(
        registry,
        at('track.bass'),
        Track(
          effects: [
            lowpass(params: {'frequency': 200}),
          ],
        ),
      )..apply();
      final edited = fxs.handles.single;
      command.revert();
      expect(edited.isDisposed, isTrue);
      expect(fxs.lastHandle!.definition.params, {'bypass': 0});
      expect(placedChains().single.walkFromHead(), [fxs.lastHandle]);
    });

    test('a patch effect leaves the chain when its patch is deleted', () {
      registry.createEntity(
        at('patch.grain'),
        payload: PatchPayload.empty.toJson(),
      );
      addTrack(
        'track.bass',
        Track(
          effects: [
            EffectDevice(
              FxDefinition(
                kind: FxKind.patcherInsert,
                patch: at('patch.grain'),
              ),
            ),
          ],
        ),
      );
      expect(
        fxs.lastHandle!.patchInstanceId,
        engine.patches.instanceIdOf(at('patch.grain')),
      );
      expect(placedChains(), hasLength(1));

      registry.remove(at('patch.grain'));
      expect(placedChains(), isEmpty);
    });
  });

  group('structure', () {
    Track full() => Track(
      volume: 0.8,
      sends: [TrackSend(to: at('track.verb'), level: 0.5)],
      instrument: va(),
      effects: [lowpass()],
    );

    setUp(() {
      registry.createEntity(at('track.verb'), payload: ReturnTrack());
      addTrack('track.bass', full());
    });

    /// Everything live on `track.bass`, to compare by identity.
    List<Object> live(String address) => [
      strip(address),
      idOf(address),
      synthOf(address),
      fxs.handles.single,
      placedChains().single,
    ];

    test('regrouping and undoing it keep the sound', () {
      registry.createGroup(at('track.low'), payload: TrackGroup());
      final before = live('track.bass');
      engine.tracks.setLiveVolume(at('track.bass'), 0.2);

      final move = MoveEntityCommand(
        registry,
        at('track.bass'),
        at('track.low.bass'),
      )..apply();
      expect(live('track.low.bass'), before);
      expect(channel('track.low.bass').parentId, idOf('track.low'));
      expect(channel('track.low.bass').volume, 0.2);
      expect(engine.tracks.stripAt(at('track.bass')), isNull);

      move.revert();
      expect(live('track.bass'), before);
      expect(channel('track.bass').parentId, isNull);
    });

    test('renaming a track, or the group around it, keeps the sound', () {
      final before = live('track.bass');
      registry
        ..move(at('track.bass'), at('track.sub'))
        // Makes the group on the way.
        ..move(at('track.sub'), at('track.low.sub'))
        ..move(at('track.low'), at('track.deep'));
      expect(live('track.deep.sub'), before);
      expect(channel('track.deep.sub').parentId, idOf('track.deep'));
      expect(engine.tracks.tree.value.single.strip.name, 'deep');
    });

    test('renaming a return keeps the sends to it', () {
      final id = idOf('track.verb');
      registry.move(at('track.verb'), at('track.hall'));
      expect(idOf('track.hall'), id);
      expect(channel('track.bass').sends[0]!.returnId, id);
    });

    test('removing takes everything down, undo brings it back', () {
      final id = idOf('track.bass');
      final synth = synthOf('track.bass');
      final remove = RemoveEntityCommand(registry, at('track.bass'))..apply();
      expect(yse.channels, isNot(contains(id)));
      expect(synth.isDisposed, isTrue);
      expect(fxs.handles.single.isDisposed, isTrue);
      expect(placedChains(), isEmpty);
      expect(engine.tracks.tree.value, isEmpty);

      remove.revert();
      expect(channel('track.bass').volume, 0.8);
      expect(channel('track.bass').sends, hasLength(1));
      expect(synthOf('track.bass').boundBus, idOf('track.bass'));
      expect(placedChains().single.busChannelId, idOf('track.bass'));
    });

    test('everything comes back after an audio session restart', () async {
      registry.createGroup(at('track.low'), payload: TrackGroup());
      registry.move(at('track.bass'), at('track.low.bass'));
      engine.tracks.setLiveVolume(at('track.low.bass'), 0.2);
      final shown = strip('track.low.bass');
      final oldSynth = synthOf('track.low.bass');

      expect(
        await engine.switchAudioDevice(const AudioSettings(sampleRate: 96000)),
        isTrue,
      );
      expect(yse.calls, contains('close'));
      expect(oldSynth.isDisposed, isTrue);
      expect(strip('track.low.bass'), same(shown));
      expect(channel('track.low.bass').volume, 0.2);
      expect(channel('track.low.bass').parentId, idOf('track.low'));
      expect(channel('track.low.bass').sends[0]!.returnId, idOf('track.verb'));
      expect(synthOf('track.low.bass').boundBus, idOf('track.low.bass'));
      expect(placedChains().single.busChannelId, idOf('track.low.bass'));
    });

    test('another project starts clean', () {
      final other = ProjectRegistry();
      addTearDown(other.dispose);
      other.createEntity(at('track.bass'), payload: Track(volume: 0.1));
      final old = strip('track.bass');
      engine.bindProject(other);
      expect(strip('track.bass'), isNot(same(old)));
      expect(strip('track.bass').volume, 0.1);
      expect(engine.tracks.returns.value, isEmpty);
      expect(engine.tracks.instruments.at(at('track.bass')), isNull);
    });
  });
}
