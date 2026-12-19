/// How often the columns of a waveform display may be read again while its
/// buffer is written in place, block after block (issue #599).
///
/// Reading them scans every sample shown, on the UI thread. A recording into a
/// short buffer is scanned on every poll; into a long one, only as often as
/// keeps the scans to about a tenth of the time.
abstract final class PatchWaveformRescan {
  /// How many samples may be scanned per second. The engine scans one in about
  /// half a nanosecond on a laptop, so this stays under a tenth of a core with
  /// room for a machine half as fast.
  static const int samplesPerSecond = 100000000;

  /// An interval no longer than a display frame is no limit at all.
  static const Duration _frame = Duration(microseconds: 16667);

  /// The least time between two scans of [samples] samples; zero when they are
  /// few enough to scan on every poll.
  static Duration interval(int samples) {
    final least = Duration(
      microseconds:
          samples * Duration.microsecondsPerSecond ~/ samplesPerSecond,
    );
    return least <= _frame ? Duration.zero : least;
  }
}
