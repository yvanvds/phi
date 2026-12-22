import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/tracks/devices/midi_device.dart';
import 'package:phi/domain/tracks/slot_preview.dart';
import 'package:phi/domain/tracks/track_slot.dart';

import 'track_fixtures.dart';

void main() {
  /// Pitch and beat of what is drawn for a clip with a note on every beat.
  List<(double, double)> drawn({
    int transpose = 0,
    double offset = 0,
    bool loop = true,
    List<MidiDevice> midi = const [],
    List<double> starts = const [0, 1, 2, 3],
  }) => [
    for (final note in SlotPreview().notesOf(
      clip: MidiClip(
        notes: [
          for (final (i, start) in starts.indexed)
            MidiNote(pitch: 60.0 + i, start: start, duration: 1, velocity: 0.8),
        ],
        bars: 1,
      ),
      slot: TrackSlot(
        id: 's1',
        clip: addr('clip.a'),
        transpose: transpose,
        offset: offset,
        loop: loop,
      ),
      midi: midi,
    ))
      (note.pitch, note.start),
  ];

  test('shows the transpose of the slot and the devices of the track', () {
    expect(drawn(transpose: 12, midi: [transposeDevice(1)]), [
      (73, 0),
      (74, 1),
      (75, 2),
      (76, 3),
    ]);
  });

  test('a loop that starts later still has its notes on their own beat', () {
    expect(drawn(offset: 2), [(60, 0), (61, 1), (62, 2), (63, 3)]);
    expect(drawn(offset: 6), [(60, 0), (61, 1), (62, 2), (63, 3)]);
  });

  test('a clip that plays once has no notes before its start', () {
    expect(drawn(offset: 2, loop: false), [(62, 2), (63, 3)]);
  });

  test('rounding does not put a note at the other end', () {
    for (final offset in [0.1, 0.3, 0.7, 1.1, 3.3]) {
      final starts = [for (final (_, start) in drawn(offset: offset)) start];
      for (final (beat, start) in starts.indexed) {
        expect(start, closeTo(beat, 1e-6), reason: 'offset $offset');
      }
    }
  });
}
