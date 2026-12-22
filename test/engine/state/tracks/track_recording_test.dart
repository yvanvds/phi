import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/state_machine/slices/slot_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/state_slice_category.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_tree.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/engine/bridge/bus_tap.dart';
import 'package:phi/engine/state/tracks/synth_track_instrument.dart';
import 'package:phi/engine/state/tracks/track_recorder.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';

import '../../../domain/tracks/track_fixtures.dart';
import '../../test_doubles/fake_midi_transport.dart';
import '../../test_doubles/fake_synth_gateway.dart';
import 'track_players_rig.dart';

/// Arming a track, playing it from the MIDI input and recording into its slots
/// (issue #693), with a fake input and a clock that the test moves.
void main() {
  final lead = addr('track.lead');
  final pad = addr('track.pad');

  late TrackPlayersRig rig;
  late TracksController controller;

  /// The beat of the clock that [at] counts from.
  late double origin;

  setUp(() {
    rig = TrackPlayersRig()
      ..add('lead', TrackPlayersRig.track())
      ..add('pad', TrackPlayersRig.track());
    controller = TracksController(
      registry: rig.registry,
      live: rig.engine.tracks,
    );
    origin = 0;
  });
  tearDown(() async {
    controller.dispose();
    await rig.dispose();
  });

  TrackRecorder recorder() => rig.engine.tracks.recorder;

  FakeMaterialisedSynth synth(String track) =>
      (rig.engine.tracks.instruments.at(addr('track.$track'))!
                  as SynthTrackInstrument)
              .synth
          as FakeMaterialisedSynth;

  void at(double beat) => rig.go(origin + beat);

  Future<void> press(int note, {double? beat, int velocity = 127}) async {
    if (beat != null) at(beat);
    rig.midi.emitNoteOn('keys', note, velocity);
    await pumpEventQueue();
  }

  Future<void> lift(int note, {double? beat}) async {
    if (beat != null) at(beat);
    rig.midi.emitNoteOff('keys', note);
    await pumpEventQueue();
  }

  Future<void> play(int note, double from, double to) async {
    await press(note, beat: from);
    await lift(note, beat: to);
  }

  Future<void> code(String address, String value) async {
    rig.yse.busTap.publish('phi.ctl.track.$address', BusString(value));
    await pumpEventQueue();
  }

  /// Presses the record button on [row] of [track]. From then on, beats count from
  /// the start of what plays there last.
  void record(int row, {String track = 'lead'}) {
    controller.toggleRecording(SlotCell(addr('track.$track'), row));
    origin = rig.player(track).lastDeck!.start;
  }

  /// Presses the record button on [row] of [track] again.
  void end(int row, {String track = 'lead'}) =>
      controller.toggleRecording(SlotCell(addr('track.$track'), row));

  /// Launches [slot] and goes to [beat] in it.
  void launch(String slot, double beat, {String track = 'lead'}) {
    rig.launch(track, slot);
    origin = rig.player(track).lastDeck!.start;
    at(beat);
  }

  void setAutoExtend(bool value, {int row = 0}) {
    controller.selectCell(SlotCell(lead, row));
    controller.clipEditor!.autoExtend = value;
  }

  MidiClip clipIn(int row, {String track = 'lead'}) => controller.clipAt(
    controller.slotIn(SlotCell(addr('track.$track'), row))!.clip,
  )!;

  double round(double value) => (value * 1000).round() / 1000;
  String describe(MidiNote note) =>
      '${note.pitch.round()} ${round(note.start)}+${round(note.duration)}';
  List<String> notesIn(int row, {String track = 'lead'}) => [
    for (final note in clipIn(row, track: track).notes) describe(note),
  ];

  group('the armed track', () {
    test('plays from the MIDI input, with its single-note devices', () async {
      rig.change(
        'lead',
        TrackPlayersRig.track(
          midi: [
            MidiTransformDevice(
              const TransposeTransform(semitones: 7, label: ''),
              name: 'up',
            ),
          ],
        ),
      );
      await press(60);
      expect(synth('lead').noteLog, isEmpty);

      controller.toggleArm(rig.engine.tracks.stripAt(lead)!);
      await press(60, velocity: 64);
      expect(synth('lead').noteLog, ['on:67@0.50']);
      await lift(60);
      expect(synth('lead').heldNotes, isEmpty);
      expect(synth('pad').noteLog, isEmpty);
    });

    test('is one at a time, and disarming releases what is held', () async {
      rig.engine.tracks.arm(lead);
      await press(60);
      rig.engine.tracks.arm(pad);
      expect(rig.engine.tracks.input.armed, pad);
      expect(synth('lead').heldNotes, isEmpty);

      await press(62);
      expect(synth('pad').heldNotes, {62});
      rig.engine.tracks.toggleArm(pad);
      expect(rig.engine.tracks.input.armed, isNull);
      expect(synth('pad').heldNotes, isEmpty);
      await press(64);
      expect(synth('pad').heldNotes, isEmpty);
    });

    test('stays armed through a rename, with its notes', () async {
      rig.engine.tracks.arm(lead);
      await press(60);
      controller.rename(lead, 'melody');
      expect(rig.engine.tracks.input.armed, addr('track.melody'));
      expect(synth('melody').heldNotes, {60});
      await lift(60);
      expect(synth('melody').heldNotes, isEmpty);
    });

    test('is not armed any more once deleted, or in another project', () {
      rig.engine.tracks.arm(lead);
      controller.delete(lead);
      expect(rig.engine.tracks.input.armed, isNull);

      rig.engine.tracks.arm(pad);
      final other = ProjectRegistry();
      addTearDown(other.dispose);
      rig.engine.bindProject(other);
      expect(rig.engine.tracks.input.armed, isNull);
      rig.engine.bindProject(rig.registry);
    });

    test('is no return or group', () {
      controller.addReturn();
      final strip = rig.engine.tracks.returns.value.single;
      controller.toggleArm(strip);
      expect(rig.engine.tracks.input.armed, isNull);
    });
  });

  group('recording into an empty slot', () {
    test('makes a clip and starts on the next bar of the domain', () async {
      launch('a', 1, track: 'pad');
      final bar = origin + 4;
      record(5);
      expect(origin, closeTo(bar, 1e-9));
      expect(recorder().isRecording, isFalse);
      expect(rig.player('lead').queued?.id, recorder().slot?.slotId);

      await play(60, 1, 1.5);
      expect(recorder().isRecording, isTrue);
      await play(64, 2.25, 3);
      end(5);
      expect(recorder().slot, isNull);
      expect(notesIn(5), ['60 1.0+0.5', '64 2.25+0.75']);
      // It plays on, with the notes.
      expect(rig.heard('lead'), [60, 64]);
    });

    test('is two undo steps: the notes, and then the clip', () async {
      record(5);
      await play(60, 1, 1.5);
      end(5);
      controller.undoScope.undo();
      expect(notesIn(5), isEmpty);
      controller.undoScope.undo();
      expect(controller.slotIn(SlotCell(lead, 5)), isNull);
    });

    test('keeps the velocity', () async {
      record(5);
      await press(60, beat: 1, velocity: 127);
      await lift(60, beat: 2);
      end(5);
      expect(clipIn(5).notes.single.velocity, 1);
    });

    test('arms the track', () {
      record(5);
      expect(rig.engine.tracks.input.armed, lead);
    });

    test('a key that is down when it starts counts from there', () async {
      launch('a', 1, track: 'pad');
      record(5);
      await press(60);
      await lift(60, beat: 1);
      end(5);
      expect(notesIn(5), ['60 0.0+1.0']);
    });

    test('pressed again before it starts, it does not launch', () {
      launch('a', 1, track: 'pad');
      record(5);
      controller.toggleRecording(SlotCell(lead, 5));
      expect(recorder().slot, isNull);
      expect(rig.player('lead').queued, isNull);
      at(9);
      expect(rig.player('lead').playing, isNull);
    });
  });

  test('what is stored is what was played, before any device', () async {
    rig.change(
      'lead',
      TrackPlayersRig.track(
        midi: [
          MidiTransformDevice(
            const TransposeTransform(semitones: 7, label: ''),
            name: 'up',
          ),
        ],
      ),
    );
    record(5);
    await press(60, beat: 0.1);
    expect(synth('lead').heldNotes, {67});
    await lift(60, beat: 1.35);
    end(5);
    expect(notesIn(5), ['60 0.1+1.25']);
    expect(rig.heard('lead'), [67]);
  });

  group('overdub', () {
    setUp(() => setAutoExtend(false));

    test('adds to the slot that plays, from now on', () async {
      launch('a', 5);
      record(0);
      expect(recorder().isRecording, isTrue);
      await play(67, 6, 7);
      end(0);
      expect(notesIn(0), ['60 0.0+1.0', '67 2.0+1.0']);
      expect(rig.player('lead').playing?.id, 'a');
    });

    test('launches a slot that does not play, and records from its start', () {
      launch('b', 1);
      record(0);
      expect(recorder().isRecording, isFalse);
      at(0);
      expect(recorder().isRecording, isTrue);
      expect(rig.player('lead').playing?.id, 'a');
    });

    test('each pass is an undo step of its own', () async {
      launch('a', 0);
      record(0);
      await play(62, 1, 2);
      expect(notesIn(0), ['60 0.0+1.0']);
      at(4);
      expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0']);
      await play(64, 6, 7);
      at(8);
      expect(notesIn(0), hasLength(3));

      controller.undoScope.undo();
      expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0']);
      // It goes on through an undo.
      await play(65, 9, 10);
      end(0);
      expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0', '65 1.0+1.0']);
    });

    test('a pass without notes is no undo step', () {
      launch('a', 0);
      final before = controller.undoScope.lastCommand;
      record(0);
      at(9);
      end(0);
      expect(controller.undoScope.lastCommand, same(before));
    });

    test(
      'a note is heard in the next repeat, before the pass is saved',
      () async {
        launch('a', 0);
        record(0);
        await play(62, 1, 2);
        at(2.1);
        expect(rig.heard('lead'), [60, 62]);
        expect(notesIn(0), ['60 0.0+1.0']);
        at(4);
        expect(rig.heard('lead'), [60, 62]);
      },
    );

    test('a held key goes over the end of the clip', () async {
      launch('a', 0);
      record(0);
      await play(62, 3, 5);
      end(0);
      expect(notesIn(0), ['60 0.0+1.0', '62 3.0+1.0', '62 0.0+1.0']);
      expect(clipIn(0).bars, 1);
    });

    test('starts at the offset of the slot', () async {
      rig.change(
        'lead',
        TrackPlayersRig.track(slots: [TrackPlayersRig.slot('a', offset: 2)]),
      );
      launch('a', 0);
      record(0);
      await play(62, 1, 1.5);
      await play(64, 3, 3.5);
      end(0);
      expect(notesIn(0), ['60 0.0+1.0', '62 3.0+0.5', '64 1.0+0.5']);
    });

    test('of a slot that plays once ends with it', () async {
      rig.change(
        'lead',
        TrackPlayersRig.track(slots: [TrackPlayersRig.slot('a', loop: false)]),
      );
      launch('a', 0);
      record(0);
      await press(62, beat: 3);
      at(6);
      expect(recorder().slot, isNull);
      expect(notesIn(0), ['60 0.0+1.0', '62 3.0+1.0']);
    });
  });

  group('auto-extend', () {
    setUp(() => setAutoExtend(true));

    test('makes the clip longer instead of starting over', () async {
      launch('a', 0);
      record(0);
      await play(62, 3, 5);
      await play(64, 9, 10);
      end(0);
      expect(notesIn(0), ['60 0.0+1.0', '62 3.0+2.0', '64 9.0+1.0']);
      expect(clipIn(0).bars, 3);
    });

    test('is one undo step, with the length', () async {
      launch('a', 0);
      record(0);
      await play(62, 3, 5);
      await play(64, 9, 10);
      end(0);
      controller.undoScope.undo();
      expect(notesIn(0), ['60 0.0+1.0']);
      expect(clipIn(0).bars, 1);
    });

    test('from a later repeat, what plays keeps its place', () async {
      launch('a', 9);
      record(0);
      await play(62, 11, 13);
      end(0);
      expect(notesIn(0), ['60 0.0+1.0', '62 3.0+2.0']);
      expect(clipIn(0).bars, 2);
      at(13.5);
      expect(rig.player('lead').position.value, closeTo(5.5, 1e-3));
      expect(rig.deck('lead').originBeat, closeTo(origin + 8, 1e-9));
      expect(rig.deck('lead').loopBeats, 8);
    });

    test('and so does a key that is still down at the end', () async {
      launch('a', 9);
      record(0);
      await press(62, beat: 11);
      at(13);
      controller.toggleRecording(SlotCell(lead, 0));
      expect(notesIn(0), ['60 0.0+1.0', '62 3.0+2.0']);
      at(13.5);
      expect(rig.player('lead').position.value, closeTo(5.5, 1e-3));
    });
  });

  group('the recording ends', () {
    setUp(() => setAutoExtend(false));

    Future<void> recordInA() async {
      launch('a', 0);
      record(0);
      await play(62, 1, 2);
      await press(64, beat: 2);
    }

    const kept = ['60 0.0+1.0', '62 1.0+1.0', '64 2.0+1.0'];

    test('on a panic, which also silences what is held', () async {
      await recordInA();
      at(3);
      rig.engine.panic();
      expect(recorder().slot, isNull);
      expect(notesIn(0), kept);
      expect(rig.player('lead').playing, isNull);
      expect(synth('lead').heldNotes, isEmpty);
      expect(rig.engine.tracks.input.armed, lead);
      // The release of a silenced key does nothing.
      synth('lead').noteLog.clear();
      await lift(64);
      expect(synth('lead').noteLog, isEmpty);
    });

    test('when the track is disarmed or another is armed', () async {
      await recordInA();
      at(3);
      rig.engine.tracks.arm(pad);
      expect(recorder().slot, isNull);
      expect(notesIn(0), kept);
      expect(rig.player('lead').playing?.id, 'a');
    });

    test('where the track stops', () async {
      await recordInA();
      at(2.5);
      rig.players.stop(lead);
      at(3);
      expect(recorder().isRecording, isTrue);
      at(4.5);
      expect(recorder().slot, isNull);
      expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0', '64 2.0+2.0']);
    });

    test('where another slot takes over', () async {
      await recordInA();
      at(3);
      rig.launch('lead', 'b');
      at(4.5);
      expect(recorder().slot, isNull);
      expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0', '64 2.0+2.0']);
      expect(notesIn(1), ['62 0.0+1.0']);
    });

    test('for an audio restart, and what played comes back', () async {
      await recordInA();
      at(3);
      await rig.engine.switchAudioDevice(
        const AudioSettings(sampleRate: 96000),
      );
      expect(recorder().slot, isNull);
      expect(notesIn(0), kept);
      expect(rig.player('lead').queued?.id, 'a');
      expect(rig.engine.tracks.input.armed, lead);
    });

    test('when the engine stops', () async {
      await recordInA();
      at(3);
      await rig.engine.stop();
      expect(notesIn(0), kept);
    });

    test('without a trace in another project', () async {
      await recordInA();
      final other = ProjectRegistry();
      addTearDown(other.dispose);
      rig.engine.bindProject(other);
      expect(recorder().slot, isNull);
      expect(notesIn(0), ['60 0.0+1.0']);
      rig.engine.bindProject(rig.registry);
    });

    test('when its slot or its track is deleted', () async {
      await recordInA();
      controller.emptySlot(controller.locationOf(SlotCell(lead, 0))!);
      at(3);
      expect(recorder().slot, isNull);

      record(1);
      at(0);
      controller.delete(lead);
      rig.engine.tracks.onFrame();
      expect(recorder().slot, isNull);
      expect(rig.engine.tracks.needsFrames, isFalse);
    });
  });

  test('it goes on when the slot is launched again', () async {
    setAutoExtend(false);
    launch('a', 0);
    record(0);
    await play(62, 1, 2);
    at(2.5);
    rig.launch('lead', 'a');
    origin = rig.player('lead').lastDeck!.start;
    await play(64, 1, 2);
    expect(recorder().isRecording, isTrue);
    end(0);
    expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0', '64 1.0+1.0']);
  });

  test('it follows a rename of the track', () async {
    setAutoExtend(false);
    launch('a', 0);
    record(0);
    await play(62, 1, 2);
    controller.rename(lead, 'melody');
    expect(recorder().slot?.track, addr('track.melody'));
    await play(64, 2, 3);
    controller.toggleRecording(SlotCell(addr('track.melody'), 0));
    expect(notesIn(0, track: 'melody'), [
      '60 0.0+1.0',
      '62 1.0+1.0',
      '64 2.0+1.0',
    ]);
  });

  group('live code', () {
    setUp(() => setAutoExtend(false));

    test('that starts a clip on another track leaves it alone', () async {
      launch('a', 0);
      record(0);
      await play(62, 1, 2);
      await code('pad.play', 'clip.c');
      at(5);
      expect(rig.player('pad').playing?.id, 'c');
      expect(recorder().isRecording, isTrue);
      expect(rig.engine.tracks.input.armed, lead);
      await play(64, 6, 7);
      end(0);
      expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0', '64 2.0+1.0']);
    });

    test('that starts a clip on the track ends it there, with its notes, and '
        'leaves the track armed', () async {
      rig.change(
        'lead',
        TrackPlayersRig.track(slots: [TrackPlayersRig.slot('a')]),
      );
      launch('a', 0);
      record(0);
      await play(62, 1, 2);
      await code('lead.play', 'clip.c');
      await play(64, 2, 3);
      expect(recorder().isRecording, isTrue);
      at(4.5);
      expect(rig.player('lead').playing?.clip, addr('clip.c'));
      expect(recorder().slot, isNull);
      expect(notesIn(0), ['60 0.0+1.0', '62 1.0+1.0', '64 2.0+1.0']);
      expect(rig.engine.tracks.input.armed, lead);
      synth('lead').noteLog.clear();
      await press(65);
      expect(synth('lead').heldNotes, contains(65));
    });
  });

  group('a state captured while recording', () {
    final now = addr('state.now');

    List<SlotSliceEntry> capture() {
      rig.engine.stateMachine.captureSlice(now, StateSliceCategory.slots);
      return StateTree(rig.registry).all
          .firstWhere((state) => state.$1 == now)
          .$2
          .slices
          .slots!;
    }

    setUp(() => rig.registry.createEntity(now, payload: const StateDocument()));

    test('holds the slot that is recorded into, as playing', () async {
      record(5);
      await play(60, 1, 2);
      final slot = recorder().slot!;
      expect(capture(), [
        SlotSliceEntry(track: lead, slotId: slot.slotId),
        SlotSliceEntry.stopped(pad),
      ]);
      expect(recorder().isRecording, isTrue);

      // Entering it again changes nothing.
      expect(
        rig.players.match({
          for (final entry in capture()) entry.track: entry.slotId,
        }),
        isEmpty,
      );
      at(5);
      expect(recorder().isRecording, isTrue);
    });

    test('has the track stopped while the recording waits', () {
      launch('a', 1, track: 'pad');
      record(5);
      expect(capture(), [
        SlotSliceEntry.stopped(lead),
        SlotSliceEntry(track: pad, slotId: 'a'),
      ]);
      expect(recorder().slot, isNotNull);
    });
  });

  group('count-in and metronome', () {
    FakeMidiTransport click() => rig.midi.transports.lastWhere(
      (t) => t.events.isNotEmpty && t.events.every((e) => e.channel == 15),
    );

    test('a recording in a silent domain waits for the count-in', () async {
      rig.engine.midi.countIn.bars = 2;
      const leadIn = TrackPlayersRig.silentLead * 2;
      record(5);
      expect(origin, closeTo(leadIn + 8, 1e-9));
      at(-1);
      expect(recorder().isRecording, isFalse);
      await play(60, 1, 2);
      end(5);
      expect(notesIn(5), ['60 1.0+1.0']);
    });

    test('there is none when the domain plays already', () {
      rig.engine.midi.countIn.bars = 2;
      launch('a', 1, track: 'pad');
      final bar = origin + 4;
      record(5);
      expect(origin, closeTo(bar, 1e-9));
    });

    test('a launch without recording has none', () {
      rig.engine.midi.countIn.bars = 2;
      launch('a', 0);
      expect(origin, lessThan(1));
    });

    test('the click runs on the clock, metre and bars of the armed track', () {
      rig.change('lead', TrackPlayersRig.track(domain: 'waltz'));
      final metronome = rig.engine.metronome..setEnabled(true);
      expect(click().sharedClock, isNull);

      rig.engine.tracks.arm(lead);
      expect(metronome.guide?.name, 'waltz');
      expect(click().sharedClock, rig.clock('waltz'));
      expect(click().loopBeats, 3);
      expect(click().isPlaying, isTrue);

      rig.go(1.4, domain: 'waltz');
      rig.launch('lead', 'a');
      final start = rig.player('lead').lastDeck!.start;
      expect(click().pendingPlayAt, start);
      rig.go(start, domain: 'waltz');
      expect(click().originBeat, start);

      rig.registry.updateEntityPayload(
        addr('domain.waltz'),
        const TimeDomain(name: 'waltz', tempo: 60, beatsPerBar: 5),
      );
      expect(click().loopBeats, 5);

      rig.engine.tracks.arm(null);
      expect(metronome.guide, isNull);
      expect(click().sharedClock, isNull);
      expect(click().loopBeats, 4);
    });

    test('the click counts the bars before the recording', () {
      rig.engine.midi.countIn.bars = 1;
      rig.engine.metronome.setEnabled(true);
      record(5);
      expect(click().pendingPlayAt, closeTo(origin - 4, 1e-9));
    });

    test('the click comes back on the new clock after a restart', () async {
      rig.engine.metronome.setEnabled(true);
      rig.engine.tracks.arm(lead);
      await rig.engine.switchAudioDevice(
        const AudioSettings(sampleRate: 96000),
      );
      expect(click().sharedClock, rig.clock());
      expect(click().isPlaying, isTrue);
    });
  });
}
