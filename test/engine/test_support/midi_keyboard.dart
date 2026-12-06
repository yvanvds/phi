import 'package:yse/yse.dart';

import 'midi_loopback.dart';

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

  /// A keyboard on the first input port with no device behind it, or `null`
  /// when every port a patch can listen on is a device.
  static MidiKeyboard? free() {
    final port = System.instance.midiInDeviceCount;
    if (port > MidiIn.maxPatcherPort) return null;
    return MidiKeyboard._(port, null);
  }

  /// A keyboard on input [port]: an injection when no device is behind it,
  /// the loopback when the loopback is that device, or `null` when another
  /// device (a real keyboard) holds the port.
  static MidiKeyboard? on(int port) {
    RangeError.checkValueInInterval(port, 0, MidiIn.maxPatcherPort, 'port');
    if (port >= System.instance.midiInDeviceCount) {
      return MidiKeyboard._(port, null);
    }
    final loop = MidiLoopback.open();
    if (loop == null) return null;
    if (loop.inputPort != port) {
      loop.close();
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

  /// Closes the loopback, if the keyboard plays through one.
  void close() => _loop?.close();
}
