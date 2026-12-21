import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/engine/bridge/transport_note.dart';

void main() {
  TransportNote of(double pitch, {bool microtonal = true}) => TransportNote.of(
    MidiNote(pitch: pitch, start: 1, duration: 2, velocity: 0.5),
    channel: 3,
    microtonal: microtonal,
  );

  test('takes over the note, on the channel', () {
    final note = of(60);
    expect(
      (note.startBeat, note.durationBeats, note.channel, note.velocity),
      (1, 2, 3, 0.5),
    );
  });

  test('bends to the pitch between semitones, only when microtonal', () {
    expect((of(60.5).pitch, of(60.5).pitchBend), (61, -0.25));
    expect((of(60.25).pitch, of(60.25).pitchBend), (60, 0.125));
    expect(of(60.25, microtonal: false).pitchBend, 0);
  });

  test('stays in the MIDI range', () {
    expect((of(140).pitch, of(140).pitchBend), (127, 1));
    expect((of(-3).pitch, of(-3).pitchBend), (0, -1));
  });
}
