import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/custom_transform_registry.dart';
import 'package:phi/domain/midi/graph/graph_eval_context.dart';
import 'package:phi/domain/midi/graph/state_match_condition.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/music_scale.dart';
import 'package:phi/domain/midi/transforms/scale_conformance_transform.dart';
import 'package:phi/domain/tracks/clip_interpreter.dart';
import 'package:phi/domain/tracks/devices/midi_device.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/track_slot.dart';

import 'track_fixtures.dart';

MidiNote note(double pitch, double start) =>
    MidiNote(pitch: pitch, start: start, duration: 0.5, velocity: 0.8);

/// E, A, B, one per beat, in a bar of four.
MidiClip motif() =>
    MidiClip(notes: [note(64, 0), note(69, 1), note(71, 2)], bars: 1);

TrackSlot slot({int transpose = 0, double offset = 0, bool loop = true}) =>
    TrackSlot(
      id: 's1',
      clip: addr('clip.motif'),
      transpose: transpose,
      offset: offset,
      loop: loop,
    );

MidiTransformDevice cMajor() => MidiTransformDevice(
  ScaleConformanceTransform.diatonic(
    scale: MusicScale.ionian,
    tonic: 60,
    label: 'x',
  ),
);

List<double> pitches(List<MidiNote> notes) => [for (final n in notes) n.pitch];
List<double> starts(List<MidiNote> notes) => [for (final n in notes) n.start];

void main() {
  List<MidiNote> interpret(
    MidiClip clip,
    TrackSlot slot, [
    List<MidiDevice> midi = const [],
  ]) => ClipInterpreter().interpret(clip: clip, slot: slot, midi: midi);

  test('one clip in three slots gives three results', () {
    final clip = motif();
    expect(interpret(clip, slot()), clip.notes);
    expect(pitches(interpret(clip, slot(transpose: 7))), [71, 76, 78]);
    expect(pitches(interpret(clip, slot(), [transposeDevice(1), cMajor()])), [
      65,
      71,
      72,
    ]);
    expect(pitches(clip.notes), [64, 69, 71], reason: 'the clip is untouched');
  });

  test('the slot transpose comes before the scale, so it stays in it', () {
    // B + 7 is F sharp, which C major raises to G.
    expect(pitches(interpret(motif(), slot(transpose: 7), [cMajor()])), [
      71,
      76,
      79,
    ]);
  });

  group('offset', () {
    test('rotates a loop within the clip length', () {
      expect(starts(interpret(motif(), slot(offset: 1))), [3, 0, 1]);
      expect(starts(interpret(motif(), slot(offset: 5))), [3, 0, 1]);
      expect(starts(interpret(motif(), slot(offset: -1))), [1, 2, 3]);
      expect(starts(interpret(motif(), slot(offset: 4))), [0, 1, 2]);
    });

    test('skips the notes before it in a one-shot', () {
      final notes = interpret(motif(), slot(offset: 1, loop: false));
      expect(pitches(notes), [69, 71]);
      expect(starts(notes), [0, 1]);
    });

    test('a note at the offset lands on beat 0 despite rounding', () {
      final clip = MidiClip(notes: [note(60, 0.3)], bars: 1);
      for (final loop in [true, false]) {
        final at = slot(offset: 0.1 + 0.2, loop: loop);
        expect(starts(interpret(clip, at)), [0]);
      }
    });

    test('does not bring in notes past the clip end', () {
      final clip = MidiClip(notes: [note(60, 0), note(62, 4.5)], bars: 1);
      expect(pitches(interpret(clip, slot(offset: 1))), [60]);
      expect(pitches(interpret(clip, slot())), [60]);
      expect(pitches(interpret(clip, slot(loop: false))), [60, 62]);
    });

    test('leaves a clip without length alone', () {
      final clip = MidiClip(notes: [note(60, 0)], bars: 0);
      expect(starts(interpret(clip, slot(offset: 1))), [0]);
    });
  });

  test('an agent-spawn device gives an agent for each note it gets', () {
    final interpreter = ClipInterpreter();
    interpreter.interpret(
      clip: motif(),
      slot: slot(offset: 1),
      midi: [
        MidiRackDevice(
          chains: [
            MidiRackChain(
              condition: StateMatchCondition(addr('state.bridge')),
              devices: [spawnDevice(name: 'closed')],
            ),
            MidiRackChain(devices: [spawnDevice()]),
          ],
        ),
        spawnDevice(name: 'off').copyWith(active: false),
      ],
    );
    expect([for (final s in interpreter.spawns) s.startBeat], [3, 0, 1]);

    interpreter.interpret(clip: motif(), slot: slot(), midi: const []);
    expect(interpreter.spawns, isEmpty);
  });

  group('memoisation', () {
    late ClipInterpreter interpreter;
    late MidiClip clip;

    setUp(() {
      interpreter = ClipInterpreter();
      clip = motif();
    });

    List<MidiNote> read({
      TrackSlot? at,
      List<MidiDevice>? midi,
      GraphEvalContext context = const GraphEvalContext.empty(),
    }) => interpreter.interpret(
      clip: clip,
      slot: at ?? slot(),
      midi: midi ?? [transposeDevice(1)],
      context: context,
    );

    test('returns the same list while nothing relevant changes', () {
      final first = read();
      expect(read(), same(first));
      expect(
        read(at: slot().copyWith(launch: LaunchQuantisation.none)),
        same(first),
      );
      clip.bars = 2; // Only a rotated loop depends on the length.
      expect(read(), same(first));
      expect(
        read(context: GraphEvalContext(activeState: addr('state.bridge'))),
        same(first),
        reason: 'no rack reads the state',
      );
      expect(() => first.clear(), throwsUnsupportedError);
    });

    test('a clip edit, slot edit or device edit gives new notes', () {
      expect(pitches(read()), [65, 70, 72]);
      clip.notes.removeLast();
      clip.touch();
      expect(pitches(read()), [65, 70]);
      expect(pitches(read(at: slot(transpose: 2))), [67, 72]);
      expect(pitches(read(midi: [transposeDevice(3)])), [67, 72]);
      expect(
        pitches(read(midi: [transposeDevice(3).copyWith(active: false)])),
        [64, 69],
      );
      clip = motif();
      expect(pitches(read(midi: const [])), [64, 69, 71]);
    });

    test('a length change re-rotates an offset loop', () {
      final at = slot(offset: 1);
      expect(starts(read(at: at)), [3, 0, 1]);
      clip.bars = 2;
      expect(starts(read(at: at)), [7, 0, 1]);
    });

    test('follows the rack conditions, and only those', () {
      final midi = [
        MidiRackDevice(
          chains: [
            MidiRackChain(
              condition: StateMatchCondition(addr('state.bridge')),
              devices: [transposeDevice(12)],
            ),
          ],
        ),
      ];
      GraphEvalContext state(String name) =>
          GraphEvalContext(activeState: addr('state.$name'));

      final closed = read(midi: midi, context: state('intro'));
      expect(closed, isEmpty);
      expect(read(midi: midi, context: state('verse')), same(closed));
      expect(pitches(read(midi: midi, context: state('bridge'))), [76, 81, 83]);
    });

    test('a live-coded transform is picked up when defined and reloaded', () {
      final source = CustomTransformRegistry();
      final saved = MidiTransformDevice(
        source
            .register(name: 'mine', transform: (notes) => notes)
            .instantiate(),
      ).toJson();
      final registry = CustomTransformRegistry();
      interpreter = ClipInterpreter(customTransforms: registry);
      final midi = [MidiDevice.fromJson(saved)];

      expect(read(midi: midi), hasLength(3), reason: 'not defined yet');
      registry.register(name: 'mine', transform: (n) => n.take(1).toList());
      final defined = read(midi: midi);
      expect(defined, hasLength(1));
      expect(read(midi: midi), same(defined));
      registry.register(name: 'mine', transform: (n) => n.take(2).toList());
      expect(read(midi: midi), hasLength(2));
    });
  });
}
