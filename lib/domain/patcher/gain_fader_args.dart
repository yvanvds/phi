import 'dart:math' as math;

import 'patch_args.dart';

/// A `~gain`'s creation arguments, `interp size scale inc` (issue #598), and
/// the taper they give the fader.
///
/// The engine keeps the fader and the host draws it: a position from 0 to
/// `size - 1`, where position `p` above 0 is a gain of `scale * inc ^ (p -
/// size)` and position 0 is silence (`DSP::gainFader`). The defaults make
/// position 128 of 158 unity gain, at 0.6 dB a step.
///
/// [size] is the size the object is *built* with: a `size` message changes it
/// afterwards, which the body reads from the GUI value instead. [scale] and
/// [inc] can be changed by message as well, which only moves the unity mark
/// ([unityAt]) the body draws; the gain itself is always the engine's.
class GainFaderArgs {
  const GainFaderArgs({
    this.size = defaultSize,
    this.scale = defaultScale,
    this.inc = defaultInc,
  });

  /// Parse [args]. A missing or unparseable argument keeps its engine default.
  factory GainFaderArgs.parse(String args) {
    final parts = splitPatchArgs(args);
    double? at(int i) => i < parts.length ? double.tryParse(parts[i]) : null;
    final size = at(1);
    return GainFaderArgs(
      size: size == null ? defaultSize : sizeOf(size),
      scale: at(2) ?? defaultScale,
      inc: at(3) ?? defaultInc,
    );
  }

  /// The engine's default number of positions (`gainFader::DEFAULT_SIZE`).
  static const int defaultSize = 158;

  /// The engine's default scale (`gainFader::DEFAULT_SCALE`).
  static const double defaultScale = 7.94321;

  /// The engine's default step factor (`gainFader::DEFAULT_INCREMENT`).
  static const double defaultInc = 1.071519;

  /// The fewest positions a fader has (`gainFader::Size`).
  static const int minSize = 2;

  /// The most positions a fader has (`gainFader::MAX_SIZE`).
  static const int maxSize = 1 << 20;

  /// The number of positions.
  final int size;

  /// The gain one step below the top, times [inc].
  final double scale;

  /// The factor between neighbouring positions' gains.
  final double inc;

  /// A size as the engine holds it (`gainFader::Size`): its whole part, from
  /// [minSize] to [maxSize], and [defaultSize] for NaN.
  static int sizeOf(num steps) {
    if (steps.isNaN) return defaultSize;
    if (steps < minSize) return minSize;
    if (steps >= maxSize) return maxSize;
    return steps.truncate();
  }

  /// The position nearest unity gain on a fader of [size] positions, or null
  /// when no position above 0 is unity — a taper that never reaches it, or
  /// whose unity falls off either end.
  int? unityAt(int size) {
    if (!(scale > 0) || !(inc > 0) || inc == 1) return null;
    final exact = size - math.log(scale) / math.log(inc);
    if (!exact.isFinite) return null;
    final position = exact.round();
    return position >= 1 && position <= size - 1 ? position : null;
  }
}
