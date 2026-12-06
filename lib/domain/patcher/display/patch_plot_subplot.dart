import 'dart:math' as math;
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

  /// Whether [values] are amplitudes to be shown in decibels (`definefilter
  /// atodb`).
  final bool decibels;

  /// The values, spread evenly across [domain].
  final Float32List values;

  /// Value [index] as the plot shows it: through the decibel filter when
  /// [decibels] is set (an amplitude of 0 reads -200 dB).
  double shown(int index) {
    final v = values[index];
    if (!decibels) return v;
    final a = v.abs();
    return a <= 1e-10 ? -200 : 20 * math.log(a) / math.ln10;
  }

  /// Where value [index] sits across the plot: 0 for the first, 1 for the
  /// last, the values spread evenly between.
  double domainPosition(int index) {
    final n = values.length;
    return n < 2 ? 0 : index / (n - 1);
  }
}
