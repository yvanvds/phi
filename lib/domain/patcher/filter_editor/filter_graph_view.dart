import 'dart:math' as math;

import 'filter_band.dart';

/// How a `~filtergraph`'s response is laid out on its plot (issue #485):
/// frequency across on a logarithmic axis from [lowHz] to [highHz], gain up in
/// decibels from -[rangeDb] to +[rangeDb], with 0 dB across the middle. The
/// plot keeps [inset] pixels clear on every side, so a handle at an edge is
/// still whole. Pixel positions are in the plot's own coordinates, origin top
/// left.
///
/// A band's handle sits at its frequency, and at its gain when it reads one
/// ([FilterBand.readsGain]) — otherwise on the 0 dB line.
///
/// Values read off a pixel snap to what a person would type: a frequency to
/// three significant digits, a gain to a tenth of a decibel, a Q to three
/// significant digits.
class FilterGraphView {
  /// The plot of a [width] by [height] box, for a filter running at
  /// [sampleRate] (48 kHz when it is not known).
  factory FilterGraphView({
    required double width,
    required double height,
    double sampleRate = 0,
  }) {
    final rate = sampleRate > 0 ? sampleRate : fallbackSampleRate;
    return FilterGraphView._(
      width,
      height,
      rate,
      math.max(lowHz * 2, math.min(topHz, rate / 2)),
    );
  }

  const FilterGraphView._(
    this.width,
    this.height,
    this.sampleRate,
    this.highHz,
  );

  /// The lowest frequency drawn, at the left edge.
  static const double lowHz = 20;

  /// The highest frequency drawn, when half the sample rate is higher.
  static const double topHz = 20000;

  /// How far up and down from 0 dB the plot reaches.
  static const double rangeDb = 24;

  /// The gap between the box's edge and the plot, in pixels.
  static const double inset = 6;

  /// A handle's radius, in pixels.
  static const double handleRadius = 5;

  /// How close to a handle's centre, in pixels, a press takes it.
  static const double hitRadius = 9;

  /// The Q a drag or the wheel keeps within.
  static const double minQ = 0.01;
  static const double maxQ = 100;

  /// The sample rate a view assumes when none is known.
  static const double fallbackSampleRate = 48000;

  final double width;
  final double height;

  /// The sample rate the band coefficients are at.
  final double sampleRate;

  /// The highest frequency drawn, at the right edge: [topHz], or half the
  /// sample rate when that is lower.
  final double highHz;

  double get _plotWidth => math.max(0, width - 2 * inset);
  double get _plotHeight => math.max(0, height - 2 * inset);

  /// The x of [hz], clamped to the plot.
  double xOf(double hz) {
    final f = hz.isFinite ? hz.clamp(lowHz, highHz) : highHz;
    return inset + math.log(f / lowHz) / math.log(highHz / lowHz) * _plotWidth;
  }

  /// The frequency under [px], kept within the plot and snapped.
  double hzAt(double px) => snapSignificant(hzAtExact(px)).clamp(lowHz, highHz);

  /// The frequency under [px], kept within the plot — where the response
  /// curve is worked out.
  double hzAtExact(double px) {
    if (!(_plotWidth > 0)) return lowHz;
    final t = ((px - inset) / _plotWidth).clamp(0.0, 1.0);
    return lowHz * math.pow(highHz / lowHz, t).toDouble();
  }

  /// The y of [db] — not clamped, so a curve can leave the plot.
  double yOfDb(double db) =>
      inset + (rangeDb - db) / (2 * rangeDb) * _plotHeight;

  /// The gain under [py], in dB, kept within the plot and snapped to a tenth.
  double dbAt(double py) {
    if (!(_plotHeight > 0)) return 0;
    final db = rangeDb - (py - inset) / _plotHeight * 2 * rangeDb;
    final snapped = (db.clamp(-rangeDb, rangeDb) * 10).round() / 10;
    return snapped == 0 ? 0 : snapped;
  }

  /// Where [band]'s handle sits.
  (double, double) handleOf(FilterBand band) => (
    xOf(band.frequency),
    yOfDb(band.readsGain ? toDb(band.gain).clamp(-rangeDb, rangeDb) : 0),
  );

  /// The band whose handle a press at ([px], [py]) takes, or null: the nearest
  /// handle within [hitRadius] of an editable band, the higher band on a tie
  /// (it is drawn on top).
  int? hit(List<FilterBand> bands, double px, double py) {
    int? best;
    var bestDistance = hitRadius;
    for (var i = 0; i < bands.length; i++) {
      if (!bands[i].isEditable) continue;
      final (hx, hy) = handleOf(bands[i]);
      final d = math.sqrt(math.pow(px - hx, 2) + math.pow(py - hy, 2));
      if (d <= bestDistance) {
        best = i;
        bestDistance = d;
      }
    }
    return best;
  }

  /// [gain] in decibels; -infinity for 0.
  static double toDb(double gain) =>
      gain > 0 ? 20 * math.log(gain) / math.ln10 : double.negativeInfinity;

  /// [db] as a linear gain.
  static double fromDb(double db) => math.pow(10, db / 20).toDouble();

  /// [value] rounded to three significant digits.
  static double snapSignificant(double value) {
    if (value == 0 || !value.isFinite) return value;
    final exponent = (math.log(value.abs()) / math.ln10).floor() - 2;
    final step = math.pow(10, exponent).toDouble();
    final decimals = math.max(0, -exponent);
    return double.parse(
      ((value / step).round() * step).toStringAsFixed(decimals),
    );
  }

  /// [q] kept within [minQ] and [maxQ] and snapped.
  static double clampQ(double q) =>
      snapSignificant(q.clamp(minQ, maxQ).toDouble()).clamp(minQ, maxQ);
}
