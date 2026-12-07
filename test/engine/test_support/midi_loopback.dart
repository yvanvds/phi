import 'package:yse/yse.dart';

import 'midi_capture.dart';
import 'midi_machine_lock.dart';

/// A real MIDI wire that loops back: on Linux the ALSA sequencer's `Midi
/// Through` port, where whatever is sent to it as an output comes back on it
/// as an input.
///
/// Its use is testing the wire itself (issue #509): a patch's `.midiout`
/// sends to [outputPort], and [capture] reads what comes back on
/// [inputPort], so a test sees the exact bytes a MIDI output tutorial puts on
/// the wire. To play MIDI **into** a patch, use `MidiKeyboard`, which injects
/// it (`MidiIn.inject`, #570) and only falls back to [send] when this
/// loopback is the device that holds the patch's input port (issue #508).
///
/// Where there is no such port — Windows, or a Linux machine without the
/// `snd-seq-dummy` module, which is the case on CI runners — [open] returns
/// `null`, and a test skips the steps that need the wire. libyse's session
/// must be up (`System.instance.init…`) before [open].
///
/// The port is the whole machine's, so another process using it at the same
/// time would read this one's bytes and put its own on this one's wire
/// (issue #626). [open] therefore takes the [MidiMachineLock], waiting while
/// another process holds it, and [close] gives it back: keep the loopback
/// open for as long as anything in the test, the patch's own MIDI objects
/// included, uses the wire.
final class MidiLoopback {
  MidiLoopback._(this.inputPort, this.outputPort, this._out);

  /// The name a loopback port's input and output both contain.
  static const String portName = 'Midi Through';

  /// The input port index the loopback answers on: the `port` argument a
  /// patch's MIDI input objects need to hear [send].
  final int inputPort;

  /// The output port index the loopback takes messages on: the `port`
  /// argument a patch's `.midiout` needs for [capture] to hear it.
  final int outputPort;

  final MidiOut _out;

  /// Opens the loopback, or returns `null` when the machine has none. Waits
  /// while another process on the machine has it open.
  static Future<MidiLoopback?> open() async {
    await MidiMachineLock.acquire();
    final system = System.instance;
    int find(int count, String Function(int) name) {
      for (var i = 0; i < count; i++) {
        if (name(i).contains(portName)) return i;
      }
      return -1;
    }

    final input = find(system.midiInDeviceCount, system.midiInDeviceName);
    final output = find(system.midiOutDeviceCount, system.midiOutDeviceName);
    if (input < 0 || output < 0) {
      await MidiMachineLock.release();
      return null;
    }
    final MidiOut out;
    try {
      out = MidiOut.open(output);
    } catch (_) {
      await MidiMachineLock.release();
      rethrow;
    }
    return MidiLoopback._(input, output, out);
  }

  /// Sends one MIDI message, as its byte values: `[144, 60, 100]` is a
  /// note-on for middle C on channel 1. It reaches the patch a moment later,
  /// in wall-clock time, and the patch drains it on its next audio block.
  void send(List<int> bytes) => _out.raw(bytes);

  /// Starts collecting every message that comes back on [inputPort], whether
  /// [send] or a patch's `.midiout` put it there. Close it when done.
  MidiCapture capture() => MidiCapture(MidiIn.open(inputPort));

  /// Closes the output port and lets other processes use the loopback.
  Future<void> close() async {
    _out.dispose();
    await MidiMachineLock.release();
  }
}
