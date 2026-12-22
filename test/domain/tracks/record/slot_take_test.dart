import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/tracks/record/slot_take.dart';

void main() {
  late List<List<String>> passes;

  String describe(MidiNote note) =>
      '${note.pitch.round()} ${note.start}+${note.duration} v${note.velocity}';

  SlotTake take({
    double beat = 0,
    double loopBeats = 4,
    bool grow = false,
    Map<int, double> held = const {},
  }) => SlotTake(
    beat: beat,
    loopBeats: loopBeats,
    grow: grow,
    held: held,
    onPass: (notes) => passes.add([for (final note in notes) describe(note)]),
  );

  setUp(() => passes = []);

  test('keeps a note exactly as it was played', () {
    take()
      ..noteOn(60, 0.3, 0.123)
      ..noteOff(60, 1.5)
      ..stop(2);
    expect(passes, [
      ['60 0.123+1.377 v0.3'],
    ]);
  });

  test('every repeat of the clip is a pass of its own', () {
    take()
      ..noteOn(60, 1, 1)
      ..noteOff(60, 2)
      ..advance(5, loopBeats: 4)
      ..noteOn(62, 1, 5)
      ..noteOff(62, 6)
      ..stop(7);
    expect(passes, [
      ['60 1.0+1.0 v1.0'],
      ['62 1.0+1.0 v1.0'],
    ]);
  });

  test('a note over the end goes on at the start of the next pass', () {
    take()
      ..noteOn(60, 1, 3)
      ..advance(4.5, loopBeats: 4)
      ..noteOff(60, 4.5)
      ..stop(5);
    expect(passes, [
      ['60 3.0+1.0 v1.0'],
      ['60 0.0+0.5 v1.0'],
    ]);
  });

  test('a note over several repeats fills each of them', () {
    take()
      ..noteOn(60, 1, 3)
      ..advance(9, loopBeats: 4)
      ..stop(9);
    expect(passes, [
      ['60 3.0+1.0 v1.0'],
      ['60 0.0+4.0 v1.0'],
      ['60 0.0+1.0 v1.0'],
    ]);
  });

  test('starts in the repeat that is going on', () {
    take(beat: 9)
      ..noteOn(60, 1, 10)
      ..noteOff(60, 11)
      ..stop(11);
    expect(passes, [
      ['60 2.0+1.0 v1.0'],
    ]);
  });

  test('growing, it is one pass that goes past the end', () {
    final growing = take(grow: true)
      ..noteOn(60, 1, 3)
      ..advance(6, loopBeats: 4)
      ..noteOff(60, 6);
    expect(growing.finished, hasLength(1));
    expect(growing.end, 6);
    growing.stop(7);
    expect(passes, [
      ['60 3.0+3.0 v1.0'],
    ]);
  });

  test('a clip that does not repeat has one pass', () {
    take(loopBeats: 0)
      ..noteOn(60, 1, 5)
      ..advance(9, loopBeats: 0)
      ..stop(9);
    expect(passes, [
      ['60 5.0+4.0 v1.0'],
    ]);
  });

  test('a key held from before starts with the take', () {
    take(beat: 4, held: {60: 0.5})
      ..noteOff(60, 5)
      ..stop(6);
    expect(passes, [
      ['60 0.0+1.0 v0.5'],
    ]);
  });

  test('a tap on one beat is still a note, inside the clip', () {
    take()
      ..noteOn(60, 1, 1)
      ..noteOff(60, 1)
      ..noteOn(62, 1, 3.99)
      ..noteOff(62, 3.99)
      ..stop(3.99);
    expect(passes.single.first, '60 1.0+${SlotTake.shortest} v1.0');
    expect(passes.single.last, startsWith('62 3.99+0.0'));
  });

  test('the same key twice without a release gives two notes', () {
    take()
      ..noteOn(60, 1, 1)
      ..noteOn(60, 1, 2)
      ..noteOff(60, 3)
      ..stop(3);
    expect(passes.single, ['60 1.0+1.0 v1.0', '60 2.0+1.0 v1.0']);
  });

  test('without notes there is no pass, and an unknown release is ignored', () {
    take()
      ..noteOff(60, 1)
      ..advance(9, loopBeats: 4)
      ..stop(9);
    expect(passes, isEmpty);
  });
}
