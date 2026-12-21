import 'package:flutter_test/flutter_test.dart';

import 'fake_midi_gateway.dart';
import 'fake_midi_transport.dart';
import 'fake_patch_clock.dart';

/// The fake's beat-scheduled start and stop follow the engine's rules (#685),
/// so a player tested on it behaves the same on the real transport.
void main() {
  late FakePatchClock clock;
  late FakeMidiTransport transport;

  setUp(() {
    clock = FakePatchClock('domain.main', tempo: 90)..beatPosition = 5;
    transport = FakeMidiGateway().createTransportOn(clock) as FakeMidiTransport;
  });

  test('shares the published clock without owning it', () {
    expect(transport.clockName, 'domain.main');
    expect(transport.beatPosition, 5);
    transport
      ..setTempo(200)
      ..dispose();
    expect(clock.tempos, [90]);
    expect(clock.disposed, isFalse);
  });

  test('starts when the clock reaches the beat, counting from there', () {
    transport.playAt(8);
    expect(transport.isPlaying, isFalse);
    expect(transport.pendingPlayAt, 8);
    clock.beatPosition = 8.5;
    expect(transport.isPlaying, isTrue);
    expect(transport.pendingPlayAt, isNull);
    expect(transport.originBeat, 8);
  });

  test('a passed beat starts or stops at once', () {
    transport.playAt(4);
    expect(transport.isPlaying, isTrue);
    expect(transport.originBeat, 4);
    transport.stopAt(4);
    expect(transport.isPlaying, isFalse);
  });

  test('a stop keeps a start on the same beat, and ends an earlier one', () {
    transport
      ..play()
      ..stopAt(8)
      ..playAt(8);
    clock.beatPosition = 9;
    expect(transport.isPlaying, isTrue);
    expect(transport.originBeat, 8);

    transport
      ..stop()
      ..playAt(12)
      ..stopAt(16);
    clock.beatPosition = 20;
    expect(transport.isPlaying, isFalse);
  });

  test('a new beat replaces the pending one; cancels and stop drop it', () {
    transport
      ..playAt(8)
      ..playAt(12);
    clock.beatPosition = 9;
    expect(transport.isPlaying, isFalse);
    transport.cancelPlayAt();
    clock.beatPosition = 13;
    expect(transport.isPlaying, isFalse);

    transport
      ..play()
      ..stopAt(16)
      ..cancelStopAt();
    clock.beatPosition = 17;
    expect(transport.isPlaying, isTrue);

    transport
      ..playAt(20)
      ..stopAt(20)
      ..stop();
    clock.beatPosition = 21;
    expect(transport.isPlaying, isFalse);
  });

  test('refuses a beat that is not finite', () {
    expect(() => transport.playAt(double.nan), throwsArgumentError);
    expect(() => transport.stopAt(double.infinity), throwsArgumentError);
  });
}
