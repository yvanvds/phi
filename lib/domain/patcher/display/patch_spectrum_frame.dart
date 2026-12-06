import 'dart:typed_data';

import 'patch_display_state.dart';

/// One spectrum analyser frame (`~spectroscope`) (issue #571).
///
/// [bins] holds `fftSize / 2 + 1` values, DC first; bin `j` sits at
/// [binFrequency]`(j)` Hz. Before the first frame [frameNumber] is 0 and there
/// are no bins.
class PatchSpectrumFrame extends PatchDisplayState {
  PatchSpectrumFrame({
    required this.phase,
    required this.fftSize,
    required this.frameNumber,
    required this.sampleRate,
    required this.bins,
  });

  /// The frame an analyser reports before its first.
  static final PatchSpectrumFrame empty = PatchSpectrumFrame(
    phase: false,
    fftSize: 0,
    frameNumber: 0,
    sampleRate: 0,
    bins: Float32List(0),
  );

  /// Whether the bins hold phases in radians rather than amplitudes.
  final bool phase;

  /// The FFT size the frame was taken with.
  final int fftSize;

  /// Counts the frames the analyser has finished, from 1; 0 before the first.
  final int frameNumber;

  /// The sample rate the frame was taken at, in Hz.
  final int sampleRate;

  /// One amplitude (or phase) per bin, DC first.
  final Float32List bins;

  /// Whether this is the empty frame an analyser reports before its first.
  bool get isEmpty => frameNumber == 0;

  /// The frequency of [bin] in Hz.
  double binFrequency(int bin) => fftSize == 0 ? 0 : bin * sampleRate / fftSize;

  /// The same frame number is the same frame.
  @override
  bool showsSameAs(PatchDisplayState other) =>
      other is PatchSpectrumFrame &&
      other.frameNumber == frameNumber &&
      other.phase == phase;

  @override
  String toString() =>
      'PatchSpectrumFrame(phase: $phase, fftSize: $fftSize, '
      'frameNumber: $frameNumber, bins: ${bins.length})';
}
