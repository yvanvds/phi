import 'package:flutter_test/flutter_test.dart';
import 'package:yse/yse.dart';

import 'midi_port_hold.dart';
import 'wall_clock_wait.dart';

/// [MidiPortHold] against the real engine's MIDI devices (#658): it waits for
/// the ports libyse closes, and not for the output ports it keeps until the
/// process exits (yse-soundengine#1407). On a machine without a MIDI device
/// (a CI runner without an ALSA sequencer) there is nothing to open, and on
/// one whose device lists do not show their clients' ports (Windows) the
/// counts never move; there the checks that need them are skipped.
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

  // First in the file, so this process has opened no output port yet: libyse
  // keeps one per device index, and a second open of the same one adds none.
  test('an output port this process opened does not hold the release until '
      'its deadline (#658)', () async {
    final system = System.instance;
    if (system.midiOutDeviceCount == 0) {
      markTestSkipped('no MIDI output device on this machine');
      return;
    }
    final hold = await MidiPortHold.take();
    final inputs = system.midiInDeviceCount;
    MidiOut.open(0).dispose();
    // The port libyse keeps is an input device in this process's list, on a
    // host that lists its clients' ports; it stays there after the dispose.
    final listed = system.midiInDeviceCount > inputs;

    final clock = Stopwatch()..start();
    await hold.release(step: render);
    expect(
      clock.elapsed,
      lessThan(wallClockDeadline ~/ 2),
      reason: 'the release waited for a port libyse never closes',
    );
    if (listed) {
      expect(
        system.midiInDeviceCount,
        greaterThan(inputs),
        reason: 'libyse closed the output port: the hold may wait for it again',
      );
    }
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
