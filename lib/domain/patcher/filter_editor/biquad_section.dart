import 'dart:math' as math;

/// One biquad section as libYSE's filters take it (issue #485): five
/// coefficients, `a0 a1 a2` feeding forward and `b1 b2` fed back, the feedback
/// **subtracted** —
/// `y[n] = a0·x[n] + a1·x[n-1] + a2·x[n-2] - b1·y[n-1] - b2·y[n-2]`, the form
/// `~biquad`, `~cascade`, `~filtergraph` and `~zplane` share.
class BiquadSection {
  const BiquadSection(this.a0, this.a1, this.a2, this.b1, this.b2);

  /// The section that passes its input unchanged.
  static const BiquadSection identity = BiquadSection(1, 0, 0, 0, 0);

  final double a0;
  final double a1;
  final double a2;
  final double b1;
  final double b2;

  /// The section read from five numbers starting at [from] in [values], or
  /// null when there are not five.
  static BiquadSection? fromList(List<double> values, [int from = 0]) {
    if (from < 0 || values.length < from + 5) return null;
    return BiquadSection(
      values[from],
      values[from + 1],
      values[from + 2],
      values[from + 3],
      values[from + 4],
    );
  }

  /// The linear gain at [omega] radians per sample (0 to π):
  /// `|a0 + a1·e^-jω + a2·e^-2jω| / |1 + b1·e^-jω + b2·e^-2jω|`. Infinite
  /// where the denominator vanishes (a pole on the unit circle).
  double magnitudeAt(double omega) {
    final c1 = math.cos(omega);
    final s1 = math.sin(omega);
    final c2 = math.cos(2 * omega);
    final s2 = math.sin(2 * omega);
    final nr = a0 + a1 * c1 + a2 * c2;
    final ni = -(a1 * s1 + a2 * s2);
    final dr = 1 + b1 * c1 + b2 * c2;
    final di = -(b1 * s1 + b2 * s2);
    final num = math.sqrt(nr * nr + ni * ni);
    final den = math.sqrt(dr * dr + di * di);
    if (den == 0) return num == 0 ? 0 : double.infinity;
    return num / den;
  }

  @override
  bool operator ==(Object other) =>
      other is BiquadSection &&
      other.a0 == a0 &&
      other.a1 == a1 &&
      other.a2 == a2 &&
      other.b1 == b1 &&
      other.b2 == b2;

  @override
  int get hashCode => Object.hash(a0, a1, a2, b1, b2);

  @override
  String toString() => 'BiquadSection($a0, $a1, $a2, $b1, $b2)';
}
