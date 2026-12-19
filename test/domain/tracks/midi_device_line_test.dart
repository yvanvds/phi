import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/builtin_transform_catalog.dart';
import 'package:phi/domain/midi/graph/graph_eval_context.dart';
import 'package:phi/domain/midi/graph/runtime_variable_condition.dart';
import 'package:phi/domain/midi/graph/state_match_condition.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/transforms/conditional_muting_transform.dart';
import 'package:phi/domain/midi/transforms/note_comparison.dart';
import 'package:phi/domain/midi/transforms/note_condition.dart';
import 'package:phi/domain/midi/transforms/note_field.dart';
import 'package:phi/domain/midi/transforms/reverse_transform.dart';
import 'package:phi/domain/tracks/devices/midi_device.dart';
import 'package:phi/domain/tracks/devices/midi_device_kind.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/midi_device_line.dart';

import 'track_fixtures.dart';

MidiNote note(double pitch, {double start = 0}) =>
    MidiNote(pitch: pitch, start: start, duration: 1, velocity: 0.8);

List<double> pitches(List<MidiNote> notes) => [for (final n in notes) n.pitch];

/// A device that needs the whole clip, inside a rack with a transpose.
MidiRackDevice clipOnlyRack() => MidiRackDevice(
  chains: [
    MidiRackChain(devices: [transposeDevice(12)]),
    MidiRackChain(
      condition: StateMatchCondition(addr('state.bridge')),
      devices: [
        MidiTransformDevice(const ReverseTransform(lengthBeats: 4, label: 'x')),
      ],
    ),
  ],
);

void main() {
  final bridge = GraphEvalContext(activeState: addr('state.bridge'));

  List<double> run(List<MidiDevice> devices, [GraphEvalContext? context]) =>
      pitches(
        MidiDeviceLine(devices)
            .run([note(60)], context ?? const GraphEvalContext.empty()),
      );

  group('run', () {
    test('devices run in order, and switched-off ones are skipped', () {
      final invert = nestedRack().selfAndNested
          .whereType<MidiTransformDevice>()
          .last; // around 60
      expect(run([transposeDevice(2), invert]), [58]);
      expect(run([invert, transposeDevice(2)]), [62]);
      expect(run([transposeDevice(2).copyWith(active: false), invert]), [60]);
    });

    test('a rack chain turns on and off with its state', () {
      final rack = MidiRackDevice(
        chains: [
          MidiRackChain(),
          MidiRackChain(
            condition: StateMatchCondition(addr('state.bridge')),
            devices: [transposeDevice(12)],
          ),
        ],
      );
      expect(run([rack]), [60]);
      expect(run([rack], bridge), [60, 72]);
      // What comes after the rack gets the merged notes.
      expect(run([rack, transposeDevice(1)], bridge), [61, 73]);
    });

    test('a chain can wait for a runtime variable, in a nested rack too', () {
      final rack = MidiRackDevice(
        chains: [
          MidiRackChain(
            devices: [
              MidiRackDevice(
                name: 'inner',
                chains: [
                  MidiRackChain(
                    condition: const RuntimeVariableCondition(
                      name: 'section',
                      expected: 'b',
                    ),
                    devices: [transposeDevice(5)],
                  ),
                ],
              ),
            ],
          ),
        ],
      );
      expect(run([rack]), isEmpty);
      expect(run([rack], const GraphEvalContext(variables: {'section': 'b'})), [
        65,
      ]);
    });

    test(
      'a rack without chains, or switched off, passes the notes through',
      () {
        expect(run([MidiRackDevice()]), [60]);
        final closed = MidiRackDevice(
          chains: [
            MidiRackChain(condition: StateMatchCondition(addr('state.bridge'))),
          ],
        );
        expect(run([closed]), isEmpty);
        expect(run([closed.copyWith(active: false)]), [60]);
      },
    );
  });

  test('exactly these kinds work on single notes', () {
    expect(
      {
        for (final entry in BuiltinTransformCatalog.entries)
          if (MidiTransformDevice.kindOf(entry.build()) case final kind?)
            if (entry.build().worksOnSingleNotes) kind,
      },
      {
        MidiDeviceKind.transpose,
        MidiDeviceKind.scale,
        MidiDeviceKind.inversion,
        MidiDeviceKind.spectralMap,
        MidiDeviceKind.conditionalMute,
      },
    );
    expect(nestedRack().worksOnSingleNotes, isTrue);
    expect(clipOnlyRack().worksOnSingleNotes, isFalse);
  });

  group('runLive', () {
    List<double> live(List<MidiDevice> devices, [GraphEvalContext? context]) =>
        pitches(
          MidiDeviceLine(devices).runLive(
            note(60, start: 1),
            context ?? const GraphEvalContext.empty(),
          ),
        );

    test('skips the devices that need the whole clip', () {
      final reverse = MidiTransformDevice(
        const ReverseTransform(lengthBeats: 4, label: 'x'),
      );
      final line = MidiDeviceLine([transposeDevice(3), reverse]);
      expect(line.runLive(note(60, start: 1)), [note(63, start: 1)]);
    });

    test('skips a whole rack when one of its devices needs the clip', () {
      expect(live([clipOnlyRack(), transposeDevice(1)], bridge), [61]);
    });

    test('a rack can make several notes, and a mute can leave none', () {
      final rack = MidiRackDevice(
        chains: [
          MidiRackChain(),
          MidiRackChain(devices: [transposeDevice(7)]),
        ],
      );
      final muteHigh = MidiTransformDevice(
        const ConditionalMutingTransform(
          condition: NoteFieldCondition(
            field: NoteField.pitch,
            comparison: NoteComparison.greaterThan,
            threshold: 64,
          ),
          label: 'x',
        ),
      );
      expect(live([rack]), [60, 67]);
      expect(live([rack, muteHigh]), [60]);
      expect(live([transposeDevice(7), muteHigh]), isEmpty);
    });
  });
}
