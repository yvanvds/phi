import 'package:flutter_test/flutter_test.dart';
import 'package:yse/yse.dart';

import 'midi_port_hold.dart';
import 'wall_clock_wait.dart';

/// [MidiPortHold] against the real engine's MIDI devices (#658): it waits until
/// libyse has closed the ports of this process, input and output. On a machine
/// without a MIDI device (a CI runner without an ALSA sequencer) there is
/// nothing to open, and on one whose device lists do not show their clients'
/// ports (Windows) the counts never move; there the checks that need them are
/// skipped.
void main() {
  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
  });
  tearDownAll(() => System.instance.close());

  void render() => System.instance
    ..renderOffline(1)
    ..update();

  test('an output port holds the release until it is closed', () async {
    final system = System.instance;
    if (system.midiOutDeviceCount == 0) {
      markTestSkipped('no MIDI output device on this machine');
      return;
    }
    final hold = await MidiPortHold.take();
    final inputs = system.midiInDeviceCount;
    final output = MidiOut.open(0);
    // The port is an input device in this process's list, on a host that
    // lists its clients' ports.
    final listed = system.midiInDeviceCount > inputs;
    const open = Duration(milliseconds: 300);
    final closing = Future<void>.delayed(open, output.dispose);

    final clock = Stopwatch()..start();
    await hold.release(step: render);
    await closing;
    if (!listed) return;
    expect(clock.elapsed, greaterThanOrEqualTo(open));
    expect(
      clock.elapsed,
      lessThan(wallClockDeadline),
      reason: 'libyse closes a port nothing holds (yse 0.4.0)',
    );
    expect(system.midiInDeviceCount, inputs);
  });

  test('an input port holds the release until it is closed', () async {
    final system = System.instance;
    if (system.midiInDeviceCount == 0) {
      markTestSkipped('no MIDI input device on this machine');
      return;
    }
    final hold = await MidiPortHold.take();
    final outputs = system.midiOutDeviceCount;
    final input = MidiIn.open(0);
    final listed = system.midiOutDeviceCount > outputs;
    const open = Duration(milliseconds: 300);
    final closing = Future<void>.delayed(open, () {
      input
        ..close()
        ..dispose();
    });

    final clock = Stopwatch()..start();
    await hold.release(step: render);
    await closing;
    if (!listed) return;
    expect(clock.elapsed, greaterThanOrEqualTo(open));
    expect(clock.elapsed, lessThan(wallClockDeadline));
    expect(system.midiOutDeviceCount, outputs);
  });
}
