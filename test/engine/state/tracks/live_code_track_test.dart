import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/state_machine/slices/slot_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/state_slice_category.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_tree.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/engine/bridge/bus_tap.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';

import '../../../domain/tracks/track_fixtures.dart';
import '../../test_doubles/fake_synth_gateway.dart';
import '../../test_doubles/fake_yse_gateway.dart';
import 'track_players_rig.dart';

/// Tracks played by live code (issue #696): the messages of the `phi` library, as
/// in `python/tests/test_track.py`, through the engine's own dispatcher.
void main() {
  late TrackPlayersRig rig;

  setUp(() => rig = TrackPlayersRig());
  tearDown(() => rig.dispose());

  /// What a script sends to `phi.ctl.track.`[address].
  Future<void> code(String address, BusValue value) async {
    rig.yse.busTap.publish('phi.ctl.track.$address', value);
    await pumpEventQueue();
  }

  Future<void> play(String track, String command) =>
      code('$track.play', BusString(command));

  Track bare({String color = 'voice1'}) =>
      TrackPlayersRig.track(slots: [], color: color);
  String? playing(String track) => rig.player(track).playing?.clip.format();
  FakeChannel channel(String track) =>
      rig.yse.channels[rig.engine.tracks.channelIdAt(addr('track.$track'))!]!;
  FakeMaterialisedSynth synth(String track) =>
      (rig.engine.tracks.instruments.at(addr('track.$track'))!
                  as SynthTrackInstrument)
              .synth
          as FakeMaterialisedSynth;

  group('a clip in no slot', () {
    test('plays, loops, says its name, and stops on the bar', () async {
      rig.add('bass', bare());
      await play('bass', 'clip.a');
      rig.go(1);
      expect(rig.heard('bass'), [60]);
      expect(playing('bass'), 'clip.a');
      final player = rig.player('bass');
      expect(player.isInSlot(player.playing!), isFalse);
      rig.go(9);
      expect(rig.heard('bass'), [60]);

      await code('bass.stop', const BusInt(1));
      rig.go(11);
      expect(playing('bass'), 'clip.a');
      rig.go(12.5);
      expect(playing('bass'), isNull);
      expect(rig.heard('bass'), isEmpty);
    });

    test('waits for the bar, or not at all', () async {
      rig.add('bass', bare());
      await play('bass', 'clip.a');
      rig.go(1.2);
      await play('bass', 'clip.b');
      expect(rig.player('bass').queued?.clip, addr('clip.b'));
      rig.go(4.5);
      expect(playing('bass'), 'clip.b');
      await play('bass', 'clip.c quantize=none');
      rig.go(5);
      expect(playing('bass'), 'clip.c');
    });

    test('plays transposed', () async {
      rig.add('bass', bare());
      await play('bass', 'clip.a transpose=7');
      rig.go(1);
      expect(rig.heard('bass'), [67]);
    });

    test('plays on through edits, a rename of the clip among them', () async {
      rig.add('bass', bare());
      await play('bass', 'clip.a');
      rig
        ..go(1)
        ..change('bass', bare(color: 'voice2'))
        ..registry.move(addr('clip.a'), addr('clip.fills.a'))
        ..go(5);
      expect(playing('bass'), 'clip.fills.a');
      expect(rig.heard('bass'), [60]);

      // It is the same clip: an edit is heard, and deleting it is the end.
      rig
        ..registry.updateEntityPayload(
          addr('clip.fills.a'),
          TrackPlayersRig.clip([61]),
        )
        ..go(6);
      expect(rig.heard('bass'), [61]);
      rig
        ..registry.remove(addr('clip.fills.a'))
        ..go(9);
      expect(playing('bass'), isNull);
    });

    test('is what Play brings back after Stop', () async {
      rig.add('bass', bare());
      await play('bass', 'clip.a');
      rig.go(1);
      await code('stop', const BusInt(1));
      expect(rig.heard('bass'), isEmpty);
      rig
        ..players.play()
        ..go(20);
      expect(playing('bass'), 'clip.a');
    });

    group('in a captured state', () {
      final now = addr('state.now');
      final bass = addr('track.bass');
      final lead = addr('track.lead');
      final pad = addr('track.pad');

      /// Captures what plays now in the state `now`, over what it already held.
      List<SlotSliceEntry> capture() {
        expect(
          rig.engine.stateMachine.captureSlice(now, StateSliceCategory.slots),
          isTrue,
        );
        return StateTree(rig.registry).all
            .firstWhere((state) => state.$1 == now)
            .$2
            .slices
            .slots!;
      }

      setUp(() {
        rig.registry.createEntity(now, payload: const StateDocument());
        for (final name in ['bass', 'lead', 'pad']) {
          rig.add(
            name,
            TrackPlayersRig.track(slots: [TrackPlayersRig.slot('b')]),
          );
        }
      });

      test('leaves its track out', () async {
        await play('bass', 'clip.a');
        await play('lead', 'clip.b');
        rig.go(1);
        expect(playing('bass'), 'clip.a');
        expect(capture(), [
          SlotSliceEntry(track: lead, slotId: 'b'),
          SlotSliceEntry.stopped(pad),
        ]);
      });

      test('takes its track out of a state that had it', () async {
        await play('bass', 'clip.b');
        rig.go(1);
        final others = [
          SlotSliceEntry.stopped(lead),
          SlotSliceEntry.stopped(pad),
        ];
        expect(capture(), [
          SlotSliceEntry(track: bass, slotId: 'b'),
          ...others,
        ]);

        // The clip of the slot, but not as the slot plays it.
        await play('bass', 'clip.b transpose=7 quantize=none');
        rig.go(2);
        expect(playing('bass'), 'clip.b');
        expect(capture(), others);
      });

      test('counts only once it plays', () async {
        rig.go(1);
        await play('bass', 'clip.a');
        expect(rig.player('bass').playing, isNull);
        expect(capture().first, SlotSliceEntry.stopped(bass));
      });
    });

    test('many leave nothing behind', () async {
      rig.add('bass', bare());
      for (var i = 0; i < 20; i++) {
        await play('bass', 'clip.a transpose=$i quantize=none');
        rig.go(i.toDouble());
      }
      expect(rig.player('bass').looseClips.length, lessThan(5));
    });
  });

  group('a clip in a slot', () {
    test('plays from it', () async {
      rig.add('bass', TrackPlayersRig.track());
      await play('bass', 'clip.b');
      rig.go(1);
      expect(rig.player('bass').playing!.id, 'b');
    });

    test('with another transpose is a copy of it', () async {
      rig.add(
        'bass',
        TrackPlayersRig.track(
          slots: [TrackPlayersRig.slot('a', transpose: 3, loop: false)],
        ),
      );
      await play('bass', 'clip.a transpose=3');
      rig.go(1);
      expect(rig.player('bass').playing!.id, 'a');
      await play('bass', 'clip.a transpose=5 quantize=none');
      rig.go(2);
      final player = rig.player('bass');
      expect(player.isInSlot(player.playing!), isFalse);
      expect(player.playing!.loop, isFalse);
      expect(rig.heard('bass'), [65]);
    });

    test('is launched by its row', () async {
      rig.add(
        'bass',
        TrackPlayersRig.track(slots: [])
            .copyWith(slots: [null, TrackPlayersRig.slot('b')]),
      );
      await code('bass.launch', const BusString('1'));
      await code('bass.launch', const BusString('3'));
      rig.go(1);
      expect(playing('bass'), isNull);
      await code('bass.launch', const BusString('2 quantize=none'));
      rig.go(2);
      expect(rig.player('bass').playing!.id, 'b');
    });
  });

  test('stopping a group stops its tracks and no others', () async {
    for (final track in ['bass', 'drums.kick', 'drums.low.tom']) {
      rig.add(track, bare());
      await play(track, 'clip.a');
    }
    rig.go(1);
    await code('drums.stop', const BusString('quantize=none'));
    rig.go(2);
    expect(playing('drums.kick'), isNull);
    expect(playing('drums.low.tom'), isNull);
    expect(playing('bass'), 'clip.a');
  });

  test('a command for what is gone does nothing', () async {
    rig.add('bass', bare());
    await play('bas', 'clip.a');
    await play('bass', 'clip.x');
    await code('bas.stop', const BusInt(1));
    await code('bass.filter.cutoff', const BusFloat(800));
    rig.go(1);
    expect(playing('bass'), isNull);
  });

  group('notes', () {
    test('go through the MIDI effects, and off releases what sounds', () async {
      rig.add('bass', TrackPlayersRig.track(midi: [transposeDevice(12)]));
      await code('bass.note', const BusFloatList([60, 127]));
      await code('bass.note', const BusFloatList([64, 100]));
      expect(synth('bass').noteLog, ['on:72@1.00', 'on:76@0.79']);
      rig.change('bass', TrackPlayersRig.track(midi: [transposeDevice(0)]));
      await code('bass.off', const BusFloatList([60]));
      expect(synth('bass').heldNotes, {76});
      await code('bass.off', const BusFloatList([]));
      expect(synth('bass').heldNotes, isEmpty);
    });

    test('can be released after the track was renamed', () async {
      rig.add('bass', bare());
      await code('bass.note', const BusFloatList([60, 100]));
      rig.registry.move(addr('track.bass'), addr('track.low'));
      await code('low.off', const BusFloatList([]));
      expect(synth('low').heldNotes, isEmpty);
    });

    test('reach an external instrument', () async {
      rig.add(
        'bass',
        TrackPlayersRig.track(
          instrument: InstrumentDevice.external(channel: 3),
        ),
      );
      await code('bass.note', const BusFloatList([60, 100]));
      expect(rig.midi.isOpen, isTrue);
    });
  });

  group('volume', () {
    /// What a script does to `track.<name>.volume`.
    Future<void> volume(String track, double value) async {
      rig.yse.publishChannelVolume('track.$track', value);
      await pumpEventQueue();
    }

    double fader(String track) =>
        rig.engine.tracks.stripAt(addr('track.$track'))!.volume;

    test('reaches the channel itself, and the fader follows', () async {
      rig.add('bass', bare());
      rig.yse.calls.clear();
      await volume('bass', 0.4);
      expect(channel('bass').volume, 0.4);
      expect(fader('bass'), 0.4);
      expect(rig.yse.calls, isEmpty, reason: 'nothing is sent back');
      expect(rig.registry.entityAt(addr('track.bass'))!.payload, bare());
    });

    test('does not open a muted track, and is there after', () async {
      rig.add('bass', bare().copyWith(muted: true));
      await volume('bass', 0.4);
      expect(channel('bass').volume, 0);
      expect(fader('bass'), 0.4);
      rig.change('bass', bare());
      expect(channel('bass').volume, 0.4);
      await volume('bass', 0.5);
      expect(channel('bass').volume, 0.5);
    });

    test('follows a rename, and two tracks that swap names', () async {
      rig
        ..add('a', bare(color: 'voice2'))
        ..add('b', bare(color: 'voice3'));
      final channelOfA = channel('a');
      rig.registry
        ..move(addr('track.a'), addr('track.x'))
        ..move(addr('track.b'), addr('track.a'))
        ..move(addr('track.x'), addr('track.b'));
      await volume('b', 0.2);
      expect(channelOfA.volume, 0.2);
      expect(channel('a').volume, 1);
    });

    test('of a removed track goes nowhere', () async {
      rig.add('bass', bare());
      final gone = channel('bass');
      rig.registry.remove(addr('track.bass'));
      expect(gone.busName, isNull);
      rig.add('bass', bare());
      expect(channel('bass').busName, 'track.bass');
    });

    test('of a group', () async {
      rig.add('drums.kick', bare());
      await volume('drums', 0.3);
      expect(channel('drums').volume, 0.3);
    });
  });

  group('a device parameter', () {
    Track track({
      double cutoff = 1000,
      double impact = 1,
      String name = 'filter',
      double gain = 0.5,
    }) =>
        TrackPlayersRig.track(
          midi: [transposeDevice(0, name: 'shift')],
          instrument: InstrumentDevice.synth(
            VaSynth(gain: gain),
            name: 'synth',
          ),
        ).copyWith(
          effects: [
            EffectDevice(
              FxDefinition(
                kind: FxKind.lowpass,
                params: {'frequency': cutoff, 'impact': impact},
              ),
              name: name,
            ),
          ],
        );

    /// The parameter as it sounds.
    double live(String track, String device, String param) =>
        rig.engine.tracks.liveDeviceParam(addr('track.$track'), device, param)!;

    setUp(() => rig.add('bass', track()));

    test('of an instrument changes the sound without a gap', () async {
      final before = synth('bass');
      await code('bass.synth.gain', const BusFloat(0.2));
      expect(synth('bass'), same(before));
      expect((before.definition as VaSynth).gain, 0.2);
      expect(before.materialiseCount, 1);
    });

    test('of a MIDI effect changes what plays', () async {
      await play('bass', 'clip.a');
      rig.go(1);
      await code('bass.shift.semitones', const BusFloat(5));
      rig.go(1.1);
      expect(rig.heard('bass'), [65]);
      rig
        ..change('bass', track(gain: 0.4))
        ..go(1.15);
      expect(rig.heard('bass'), [65], reason: 'another edit leaves it alone');
      await code('bass.shift.active', const BusFloat(0));
      rig.go(1.2);
      expect(rig.heard('bass'), [60]);
    });

    test('is not saved', () async {
      await code('bass.filter.cutoff', const BusFloat(300));
      expect(live('bass', 'filter', 'cutoff'), 300);
      expect(rig.registry.entityAt(addr('track.bass'))!.payload, track());
    });

    test('holds until that same parameter changes', () async {
      await code('bass.filter.cutoff', const BusFloat(300));
      rig.change('bass', track(gain: 0.4, impact: 0.5));
      expect(live('bass', 'filter', 'cutoff'), 300);
      expect(live('bass', 'filter', 'impact'), 0.5);
      rig.change('bass', track(cutoff: 2000));
      expect(live('bass', 'filter', 'cutoff'), 2000);
    });

    test('follows a rename of its device and its track', () async {
      await code('bass.filter.cutoff', const BusFloat(300));
      rig.change('bass', track(name: 'tone'));
      rig.registry.move(addr('track.bass'), addr('track.drums.bass'));
      expect(live('drums.bass', 'tone', 'cutoff'), 300);
      await code('drums.bass.tone.cutoff', const BusFloat(400));
      expect(live('drums.bass', 'tone', 'cutoff'), 400);
    });

    test('goes with its device', () async {
      await code('bass.filter.cutoff', const BusFloat(300));
      rig
        ..change('bass', track().copyWith(effects: const []))
        ..change('bass', track());
      expect(live('bass', 'filter', 'cutoff'), 1000);
    });
  });

  test('a launch quantisation of the library is one of the slots', () {
    expect(LaunchQuantisation.values.map((q) => q.name), [
      'bar',
      'beat',
      'none',
    ]);
  });
}
