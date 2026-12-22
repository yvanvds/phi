import 'package:flutter_test/flutter_test.dart';
import 'package:phi/surfaces/midi/piano_roll_view.dart';
import 'package:phi/surfaces/midi/roll_axis.dart';

void main() {
  const beats = RollAxis(scale: 30, scroll: 1);
  const lanes = RollAxis(scale: 10);

  test('copyWith changes one axis and leaves the other', () {
    const view = PianoRollView(beats: beats);
    expect(
      view.copyWith(lanes: lanes),
      const PianoRollView(beats: beats, lanes: lanes),
    );
    expect(view.copyWith(beats: lanes).lanes, isNull);
  });

  test('value equality distinguishes zoom + scroll', () {
    const a = PianoRollView(beats: beats, lanes: lanes);
    expect(a, const PianoRollView(beats: beats, lanes: lanes));
    expect(
      a.hashCode,
      const PianoRollView(beats: beats, lanes: lanes).hashCode,
    );
    expect(a, isNot(a.copyWith(beats: const RollAxis(scale: 30))));
  });
}
