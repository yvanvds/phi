import 'dart:async';

import 'package:yse/yse.dart';

import 'midi_machine_lock.dart';
import 'wall_clock_wait.dart';

/// The [MidiMachineLock], held for as long as this process has a patch with
/// MIDI port objects open (issue #645).
///
/// A patch opens real MIDI devices: a MIDI input object on port `n` opens
/// input device `n` when it is made (#642), and a `.midiout` opens its output
/// device in the background on the first message it gets, which every MIDI
/// output tutorial's `loadbang` sends. On Linux both are ALSA sequencer
/// ports, the whole machine's: a `.midiout 0` puts its bytes on `Midi
/// Through`, where another process's test reads them, and every port a patch
/// opens shows up in every other process's device list. So a test that opens
/// such a patch, a bundled tutorial included, holds the lock from before the
/// patch is made until its ports are gone.
///
/// The ports go a moment after the patch is closed. Each RtMidi port is listed
/// on the other side, in every process's device list: an input port is an
/// output device there, and an output port an input device. libyse frees a
/// closed patch, and with it its input ports, in wall-clock time; it closes an
/// output port once its last holder is gone (a `.midiout`, or a `MidiOut` a
/// test opened itself, such as `MidiLoopback`'s) and everything queued for it
/// is sent. (Up to yse 0.3.0 it kept output ports until the process exited,
/// #658.)
///
/// [release] therefore waits until both device counts are back to what they
/// were at [take]: a process's own ports are in its own device lists, and
/// another test opens a port only under the lock, so it adds none meanwhile.
/// Close a `MidiOut` or `MidiIn` of the test's own first. On a host whose MIDI
/// devices do not list their clients' ports (Windows), the counts never move
/// and [release] does not wait.
///
/// libyse's session must be up (`System.instance.init…`) from [take] to
/// [release].
final class MidiPortHold {
  MidiPortHold._(this._inputs, this._outputs);

  // The device counts at [take]. This process's output ports add to the first
  // and its input ports to the second; both come back once they are closed.
  final int _inputs;
  final int _outputs;
  var _held = true;

  /// Takes the lock, waiting while another process holds it, and notes the
  /// device counts to wait for in [release].
  static Future<MidiPortHold> take() async {
    await MidiMachineLock.acquire();
    final system = System.instance;
    return MidiPortHold._(system.midiInDeviceCount, system.midiOutDeviceCount);
  }

  /// Waits, running [step] between checks, until the patch's ports are gone,
  /// then gives the lock back. [step] keeps the engine going while it frees the
  /// closed patch: an offline session renders a block.
  ///
  /// Gives the lock back after [deadline] even when a count is still up,
  /// so a port that never closes cannot hold up every other process.
  Future<void> release({
    FutureOr<void> Function()? step,
    Duration deadline = wallClockDeadline,
  }) async {
    if (!_held) throw StateError('this MIDI port hold is released');
    _held = false;
    final system = System.instance;
    try {
      await waitUntilAsync(
        () =>
            system.midiInDeviceCount <= _inputs &&
            system.midiOutDeviceCount <= _outputs,
        step: step,
        deadline: deadline,
      );
    } finally {
      await MidiMachineLock.release();
    }
  }
}
