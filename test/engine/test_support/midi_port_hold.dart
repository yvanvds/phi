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
/// patch is made until its input ports are gone.
///
/// Not every port goes when the patch is closed (#658). Each RtMidi port is
/// listed on the other side, in every process's device list: an input port
/// is an output device there, and an output port an input device. libyse
/// closes a MIDI input object's input port a moment after the patch is
/// closed: it frees a closed patch in wall-clock time. An output port is a
/// different matter. libyse opens one per device index and keeps it until the
/// process exits (yse-soundengine#1407), whoever opened it: a `.midiout`, or
/// a `MidiOut` a test opened itself (`MidiLoopback`). So the input device
/// count never comes back once this process has opened a new output port, and
/// waiting for it only runs into the deadline.
///
/// [release] therefore waits for the ports that do go, by the output device
/// count: a process's own input ports are in its own output device list, so
/// once that count is back to what it was at [take], this process's patch
/// holds no input port (another test opens a port only under the lock, so it
/// adds none meanwhile). The output ports libyse keeps stay in every
/// process's input device list until this process ends, as one more device
/// each, the way a device plugged in mid-run would. On a host whose MIDI
/// devices do not list their clients' ports (Windows), the count never moves
/// and [release] does not wait.
///
/// libyse's session must be up (`System.instance.init…`) from [take] to
/// [release].
final class MidiPortHold {
  MidiPortHold._(this._outputs);

  // The output device count at [take]: the one this process's input ports
  // add to, and the one that comes back once they are closed.
  final int _outputs;
  var _held = true;

  /// Takes the lock, waiting while another process holds it, and notes the
  /// device count the patch's input ports will go back to.
  static Future<MidiPortHold> take() async {
    await MidiMachineLock.acquire();
    return MidiPortHold._(System.instance.midiOutDeviceCount);
  }

  /// Waits, running [step] between checks, until the patch's input ports are
  /// gone, then gives the lock back. [step] keeps the engine going while it frees
  /// the closed patch: an offline session renders a block.
  ///
  /// Gives the lock back after [deadline] even when the count is still up,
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
        () => system.midiOutDeviceCount <= _outputs,
        step: step,
        deadline: deadline,
      );
    } finally {
      await MidiMachineLock.release();
    }
  }
}
