import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/surfaces/midi/pitch_window.dart';

List<MidiNote> _notes(List<double> pitches) => [
  for (final pitch in pitches)
    MidiNote(pitch: pitch, start: 0, duration: 1, velocity: 1),
];

void main() {
  test('the usual pitches do when there are no notes, or all fit there', () {
    expect(PitchWindow.of(const []), PitchWindow.usual);
    expect(PitchWindow.of(_notes([55, 76])), PitchWindow.usual);
  });

  test('a wide range shows all notes, with some room', () {
    expect(PitchWindow.of(_notes([96, 36])), const PitchWindow(34, 98));
    expect(PitchWindow.of(_notes([36.5, 90.5])), const PitchWindow(34, 93));
  });

  test('a few pitches get as many lanes as usual, around them', () {
    final window = PitchWindow.of(_notes([36]));
    expect(window.count, PitchWindow.usual.count);
    expect((window.low + window.high) / 2, closeTo(36, 1));
  });

  test('stays within the MIDI pitches', () {
    expect(PitchWindow.of(_notes([0])), const PitchWindow(0, 21));
    expect(PitchWindow.of(_notes([127])), const PitchWindow(106, 127));
    expect(PitchWindow.of(_notes([-10, 140])), const PitchWindow(0, 127));
  });

  test('including only grows', () {
    const window = PitchWindow(55, 76);
    expect(window.including(const []), window);
    expect(window.including(_notes([60])), window);
    expect(window.including(_notes([40, 60])), const PitchWindow(40, 76));
    expect(window.including(_notes([80])), const PitchWindow(55, 80));
  });
}
