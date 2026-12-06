import 'dart:io';

/// A machine-wide lock on the MIDI system, for tests (issue #626).
///
/// ALSA's sequencer belongs to the whole machine, not to one process. Its
/// `Midi Through` port is one wire: two test runs that both send to it each
/// read the other's bytes back. And every port a process opens shows up in
/// every other process's device list, so a port a test counted as free, or a
/// device count it checked, can change under it. `MidiLoopback` and
/// `MidiKeyboard` take this lock when they open and give it back when they
/// close, so only one process on the machine uses the MIDI system at a time
/// and the others wait their turn: parallel `flutter test` runs, worktree
/// lanes and gates included.
///
/// The lock is an exclusive lock on [file], in `/tmp` so every checkout on
/// the machine finds the same one. The operating system drops it when its
/// process ends, crashed or not, so it never goes stale. Within one process
/// it is counted: the lock is held until every [acquire] has had its
/// [release].
final class MidiMachineLock {
  MidiMachineLock._();

  /// The lock file every process on the machine shares.
  static final File file = File(
    '${Platform.isWindows ? Directory.systemTemp.path : '/tmp'}'
    '${Platform.pathSeparator}phi-test-midi.lock',
  );

  static int _holders = 0;
  static Future<RandomAccessFile>? _held;

  /// Takes the lock, waiting while another process holds it.
  static Future<void> acquire() async {
    _holders++;
    final held = _held ??= _lock();
    try {
      await held;
    } catch (_) {
      if (--_holders == 0) _held = null;
      rethrow;
    }
  }

  /// Gives back one [acquire]; the last one lets other processes in.
  static Future<void> release() async {
    if (_holders == 0) throw StateError('the MIDI machine lock is not held');
    if (--_holders > 0) return;
    final held = _held!;
    _held = null;
    // Closing the file drops the lock.
    await (await held).close();
  }

  static Future<RandomAccessFile> _lock() async {
    final raf = await file.open(mode: FileMode.append);
    try {
      try {
        await raf.lock(FileLock.exclusive);
      } on FileSystemException {
        // ignore: avoid_print
        print(
          'MIDI: another test process is using the MIDI system, waiting '
          'for ${file.path}',
        );
        await raf.lock(FileLock.blockingExclusive);
      }
      return raf;
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }
}
