import 'dart:typed_data';

import 'patch_display_state.dart';

/// One finished oscilloscope trace (`~scope`) (issue #571).
///
/// A trace is [points] pairs: without [xy], each point's minimum and maximum
/// sample ([first], [second]); with it, an X sample and the Y sample beside
/// it. Before the first trace finishes [traceNumber] is 0 and there are no
/// points.
class PatchScopeTrace extends PatchDisplayState {
  PatchScopeTrace({
    required this.xy,
    required this.traceNumber,
    required this.first,
    required this.second,
  }) : assert(first.length == second.length);

  /// The trace a scope reports before its first.
  static final PatchScopeTrace empty = PatchScopeTrace(
    xy: false,
    traceNumber: 0,
    first: Float32List(0),
    second: Float32List(0),
  );

  /// Whether the points are X/Y pairs (both inlets cabled) rather than a
  /// waveform's minimum and maximum.
  final bool xy;

  /// Counts the traces the scope has finished, from 1; 0 before the first.
  final int traceNumber;

  /// The first value of every point: the minimum, or X.
  final Float32List first;

  /// The second value of every point: the maximum, or Y.
  final Float32List second;

  /// How many points the trace has.
  int get points => first.length;

  /// Whether this is the empty trace a scope reports before its first.
  bool get isEmpty => traceNumber == 0;

  /// The same trace number is the same trace.
  @override
  bool showsSameAs(PatchDisplayState other) =>
      other is PatchScopeTrace &&
      other.traceNumber == traceNumber &&
      other.xy == xy;

  @override
  String toString() =>
      'PatchScopeTrace(xy: $xy, traceNumber: $traceNumber, points: $points)';
}
