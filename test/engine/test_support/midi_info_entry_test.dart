import 'package:flutter_test/flutter_test.dart';

import 'midi_info_entry.dart';

void main() {
  test('a name up to 63 characters is whole', () {
    expect(midiInfoEntry(0, 'Midi Through'), '0 Midi Through');
    expect(midiInfoEntry(1, 'x' * 63), '1 ${'x' * 63}');
  });

  test('a longer name is cut at 63, whatever the index (#712)', () {
    expect(midiInfoEntry(1, 'x' * 64), '1 ${'x' * 63}');
    expect(midiInfoEntry(12, 'x' * 80), '12 ${'x' * 63}');
  });

  test('the cut counts bytes of UTF-8, not characters', () {
    expect(midiInfoEntry(1, 'é' * 40), '1 ${'é' * 31}\u{FFFD}');
  });
}
