import 'dart:math' as math;

import 'patch_args.dart';

/// An `.incdec`'s creation arguments, `step minimum maximum wrap`, and the
/// value they make a step lead to (issue #754).
///
/// That value is only an expectation, for a screen reader to read out: the
/// object does the real step, and its third inlet can give it another step size
/// that no read reports. This restates `gIncDec::Move` and `gIncDec::Bound`.
class IncdecArgs {
  const IncdecArgs({
    this.step = 1,
    this.minimum = _intMin,
    this.maximum = _intMax,
    this.wrap = false,
  });

  /// Parse [args]. A missing or unparseable argument keeps its engine default:
  /// steps of 1, over every whole number the engine has.
  factory IncdecArgs.parse(String args) {
    final parts = splitPatchArgs(args);
    int read(int i, int fallback) {
      final n = i < parts.length ? num.tryParse(parts[i]) : null;
      return n == null || !n.isFinite
          ? fallback
          : n.clamp(_intMin, _intMax).truncate();
    }

    return IncdecArgs(
      step: read(0, 1),
      minimum: read(1, _intMin),
      maximum: read(2, _intMax),
      wrap: read(3, 0) != 0,
    );
  }

  static const int _intMin = -2147483648;
  static const int _intMax = 2147483647;

  /// How far one step goes. Below 0, a step up goes down.
  final int step;

  /// One end of the range, as given: the two may be the wrong way round.
  final int minimum;

  /// The other end.
  final int maximum;

  /// Whether a step past one end goes on from the other.
  final bool wrap;

  /// Where one step up (`1`) or down (`-1`) from [value] should lead.
  int stepped(int value, int direction) {
    final low = math.min(minimum, maximum);
    final high = math.max(minimum, maximum);
    final next = value + direction * step;
    return wrap ? low + (next - low) % (high - low + 1) : next.clamp(low, high);
  }
}
