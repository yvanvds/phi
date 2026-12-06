import 'dart:math' as math;

/// One axis of a `~plot` subplot: the span it shows and how it is spread
/// (issue #571).
class PatchPlotAxis {
  const PatchPlotAxis({
    required this.start,
    required this.end,
    required this.log,
  });

  /// Where the axis starts.
  final double start;

  /// Where the axis ends.
  final double end;

  /// Whether the axis is logarithmic rather than linear.
  final bool log;

  /// Where [value] falls along the axis, 0 at [start] and 1 at [end] — outside
  /// that for a value off the axis. A logarithmic axis that reaches 0 or below
  /// has no logarithm to spread by, so it is drawn linear; a degenerate axis
  /// puts everything at 0.
  double position(double value) {
    if (log && start > 0 && end > 0 && start != end) {
      if (value <= 0) return start < end ? double.negativeInfinity : 1;
      final a = math.log(start);
      return (math.log(value) - a) / (math.log(end) - a);
    }
    if (start == end) return 0;
    return (value - start) / (end - start);
  }

  /// The value at [position] along the axis — the inverse of [position].
  double valueAt(double position) {
    if (log && start > 0 && end > 0 && start != end) {
      final a = math.log(start);
      return math.exp(a + position * (math.log(end) - a));
    }
    return start + position * (end - start);
  }

  @override
  bool operator ==(Object other) =>
      other is PatchPlotAxis &&
      other.start == start &&
      other.end == end &&
      other.log == log;

  @override
  int get hashCode => Object.hash(start, end, log);

  @override
  String toString() => 'PatchPlotAxis($start..$end${log ? ', log' : ''})';
}
