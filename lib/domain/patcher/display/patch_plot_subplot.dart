import 'dart:typed_data';

import 'patch_plot_axis.dart';

/// One subplot of a `~plot` frame: its axes and its values (issue #571).
class PatchPlotSubplot {
  const PatchPlotSubplot({
    required this.domain,
    required this.range,
    required this.xOrigin,
    required this.yOrigin,
    required this.decibels,
    required this.values,
  });

  /// The horizontal axis, 0 to 1 unless `definedomain` set it.
  final PatchPlotAxis domain;

  /// The vertical axis, -1 to 1 unless `definerange` set it.
  final PatchPlotAxis range;

  /// Where the vertical axis crosses the horizontal one.
  final double xOrigin;

  /// Where the horizontal axis crosses the vertical one.
  final double yOrigin;

  /// Whether [values] are in decibels (`definefilter atodb`). The engine
  /// converts them itself, `20 * log10(|amplitude|)`, before it sends them
  /// (issue #643): they arrive in dB, with [silenceDb] for an amplitude of 0.
  final bool decibels;

  /// The values, spread evenly across [domain]: as the engine sends them, so
  /// already in decibels when [decibels] is set.
  final Float32List values;

  /// What the engine's `atodb` filter gives for silence (an amplitude of 0):
  /// libYSE's `DSP::DB_FLOOR`, the lowest value it ever sends.
  static const double silenceDb = -999;

  /// Value [index] as the plot shows it, along [range]: the value as the
  /// engine sent it, except that a decibel subplot's silence ([silenceDb]) is
  /// below any range, negative infinity, so its line drops off the bottom of
  /// the axis wherever that axis starts.
  double shown(int index) {
    final v = values[index];
    return decibels && v <= silenceDb ? double.negativeInfinity : v;
  }

  /// Where value [index] sits across the plot: 0 for the first, 1 for the
  /// last, the values spread evenly between.
  double domainPosition(int index) {
    final n = values.length;
    return n < 2 ? 0 : index / (n - 1);
  }
}
