import 'package:yse/yse.dart';

import 'midi_loopback.dart';
import 'midi_machine_lock.dart';

/// Plays MIDI **into** the patcher's MIDI input objects (`.notein`, `.ctlin`,
/// `.midiin` …) on one input [port], the way a keyboard on that port would
/// (issues #508, #570).
///
/// It hands each message to the engine with `MidiIn.inject` (libYSE 3.2,
/// yse-soundengine#1247): no hardware and no loopback port, so it works on
/// every machine, CI runners included. The objects decode, filter and emit
/// it on the next audio block that runs their patcher.
///
/// The engine refuses to inject on a port it holds open on a real device:
/// an object on input port `n` opens device `n` when there is one. So a test
/// either listens on a port with no device behind it ([free]), or, when its
/// patch's port is fixed, takes what [on] can offer: an injection when the
/// port is free, the ALSA `Midi Through` loopback ([MidiLoopback]) when that
/// is the device on the port, and nothing when a real keyboard holds it.
/// libyse's session must be up (`System.instance.init…`) first.
///
/// Which ports have a device behind them is the whole machine's business:
/// a port another process opens shows up here as a device. So a keyboard
/// holds the [MidiMachineLock] from [free] or [on] until [close] (issue
/// #626), and waits for it while another process holds it.
final class MidiKeyboard {
  MidiKeyboard._(this.port, this._loop);

  /// The input port the keyboard plays on: the `port` argument a patch's MIDI
  /// input objects need to hear [send].
  final int port;

  /// The loopback the keyboard plays through, when a device holds [port].
  final MidiLoopback? _loop;

  /// Whether messages reach the patch through the engine (`MidiIn.inject`),
  /// synchronously, rather than through the loopback, in wall-clock time.
  bool get injects => _loop == null;

  /// A keyboard on the last input port a patch can listen on
  /// ([MidiIn.maxPatcherPort]), or `null` when that port is a device. The
  /// last port leaves the most room for ports other processes open.
  static Future<MidiKeyboard?> free() async {
    await MidiMachineLock.acquire();
    const port = MidiIn.maxPatcherPort;
    if (port < System.instance.midiInDeviceCount) {
      await MidiMachineLock.release();
      return null;
    }
    return MidiKeyboard._(port, null);
  }

  /// A keyboard on input [port]: an injection when no device is behind it,
  /// the loopback when the loopback is that device, or `null` when another
  /// device (a real keyboard) holds the port.
  static Future<MidiKeyboard?> on(int port) async {
    RangeError.checkValueInInterval(port, 0, MidiIn.maxPatcherPort, 'port');
    await MidiMachineLock.acquire();
    if (port >= System.instance.midiInDeviceCount) {
      return MidiKeyboard._(port, null);
    }
    final loop = await MidiLoopback.open();
    if (loop == null || loop.inputPort != port) {
      await loop?.close();
      await MidiMachineLock.release();
      return null;
    }
    return MidiKeyboard._(port, loop);
  }

  /// Plays one MIDI message, as its byte values: `[144, 60, 100]` is a
  /// note-on for middle C on channel 1. The patch drains it on its next audio
  /// block (through the loopback, a moment after it arrives).
  void send(List<int> bytes) {
    final loop = _loop;
    if (loop == null) {
      MidiIn.inject(port, bytes);
    } else {
      loop.send(bytes);
    }
  }

  /// Closes the loopback, if the keyboard plays through one, and lets other
  /// processes use the MIDI system.
  Future<void> close() async {
    await _loop?.close();
    await MidiMachineLock.release();
  }
}
