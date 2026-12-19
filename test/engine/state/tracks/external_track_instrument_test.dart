import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/state/tracks/external_track_instrument.dart';

import '../../test_doubles/fake_midi_gateway.dart';

void main() {
  test('plays on its channel and releases only its own notes', () {
    final midi = FakeMidiGateway()..open(0);
    addTearDown(midi.dispose);
    final instrument = ExternalTrackInstrument(midi, channel: 9)
      ..noteOn(60, velocity: 1)
      ..noteOn(64)
      ..noteOff(60);
    midi.calls.clear();

    instrument.allNotesOff();
    expect(midi.calls, hasLength(1));
    expect(midi.calls.single, allOf(contains('9'), contains('64')));

    midi.calls.clear();
    instrument.allNotesOff();
    expect(midi.calls, isEmpty);
  });
}
