import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/filter_editor/biquad_section.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band_mode.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_view.dart';

FilterBand band(
  FilterBandMode mode, {
  double frequency = 1000,
  double gain = 1,
  double q = 1,
  bool gainEnabled = false,
}) => FilterBand(
  mode: mode,
  frequency: frequency,
  gain: gain,
  q: q,
  gainEnabled: gainEnabled,
  section: BiquadSection.identity,
);

void main() {
  // 3 decades across 300 px of plot, ±24 dB over 96 px.
  final view = FilterGraphView(width: 312, height: 108, sampleRate: 48000);

  test('frequency runs logarithmically from 20 Hz to 20 kHz', () {
    expect(view.highHz, 20000);
    expect(view.xOf(20), FilterGraphView.inset);
    expect(view.xOf(200), closeTo(106, 1e-9));
    expect(view.xOf(2000), closeTo(206, 1e-9));
    expect(view.xOf(20000), closeTo(306, 1e-9));
    expect(view.xOf(5), FilterGraphView.inset, reason: 'clamped');
    expect(view.xOf(double.infinity), closeTo(306, 1e-9));
  });

  test('a low sample rate ends the plot at half of it', () {
    final low = FilterGraphView(width: 312, height: 108, sampleRate: 22050);
    expect(low.highHz, 11025);
    expect(
      FilterGraphView(width: 312, height: 108).sampleRate,
      FilterGraphView.fallbackSampleRate,
    );
  });

  test('a pixel reads back a frequency snapped to three digits', () {
    expect(view.hzAt(206), 2000);
    expect(view.hzAt(207), 2050); // 2046.4…
    expect(view.hzAt(-50), 20);
    expect(view.hzAt(900), 20000);
  });

  test('gain runs in dB, 0 across the middle, snapped to a tenth', () {
    expect(view.yOfDb(0), 54);
    expect(view.yOfDb(24), 6);
    expect(view.yOfDb(-24), 102);
    expect(view.dbAt(54), 0);
    expect(view.dbAt(30), 12);
    expect(view.dbAt(31), 11.5);
    expect(view.dbAt(-40), 24, reason: 'clamped');
  });

  test('a handle sits at its gain only when the band reads one', () {
    final bell = band(FilterBandMode.peaknotch, frequency: 2000, gain: 4);
    final (x, y) = view.handleOf(bell);
    expect(x, closeTo(206, 1e-9));
    expect(y, closeTo(view.yOfDb(20 * math.log(4) / math.ln10), 1e-9));
    final low = band(FilterBandMode.lowpass, frequency: 2000, gain: 4);
    expect(view.handleOf(low).$2, view.yOfDb(0));
    final loud = band(
      FilterBandMode.lowpass,
      frequency: 2000,
      gain: 4,
      gainEnabled: true,
    );
    expect(view.handleOf(loud).$2, view.handleOf(bell).$2);
    final huge = band(FilterBandMode.peaknotch, gain: 1000);
    expect(view.handleOf(huge).$2, view.yOfDb(24), reason: 'kept on the plot');
  });

  test('a press takes the nearest editable handle within reach', () {
    final bands = [
      band(FilterBandMode.lowpass, frequency: 200),
      band(FilterBandMode.highpass, frequency: 2000),
      band(FilterBandMode.display, frequency: 2000),
    ];
    expect(view.hit(bands, 106, 54), 0);
    expect(view.hit(bands, 210, 58), 1);
    expect(view.hit(bands, 206 + 10, 54), isNull, reason: 'out of reach');
    expect(view.hit(bands, 150, 54), isNull);
    expect(
      view.hit(
        [...bands, band(FilterBandMode.bandpass, frequency: 2000)],
        206,
        54,
      ),
      3,
      reason: 'the higher band on a tie',
    );
  });

  test('Q is kept in range and snapped', () {
    expect(FilterGraphView.clampQ(0.70710678), 0.707);
    expect(FilterGraphView.clampQ(0.001), FilterGraphView.minQ);
    expect(FilterGraphView.clampQ(5000), FilterGraphView.maxQ);
  });
}
