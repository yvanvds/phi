import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/patch_grid_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
import 'package:phi/domain/patcher/display/patch_plot_frame.dart';
import 'package:phi/domain/patcher/display/patch_plot_subplot.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/patcher/display/patch_waveform_mode.dart';
import 'package:phi/domain/patcher/display/patch_waveform_view.dart';

/// When the GUI poll counts a display state as new (issue #571): a frame or
/// trace number for the objects that count them, the values for the rest —
/// and the waveform view's geometry.
void main() {
  PatchWaveformView view({
    int change = 1,
    int version = 0,
    int writes = 0,
    double start = 0,
    double length = 0,
    double zoom = 1,
    double offset = 0,
  }) => PatchWaveformView(
    changeNumber: change,
    bufferId: 3,
    bufferVersion: version,
    bufferWrites: writes,
    bufferLengthMs: 1000,
    channel: 1,
    displayStart: start,
    displayLength: length,
    selectionStart: 0,
    selectionEnd: 0,
    lineMs: -1,
    mode: PatchWaveformMode.select,
    verticalZoom: zoom,
    verticalOffset: offset,
    minima: Float32List(0),
    maxima: Float32List(0),
  );

  test('a meter reading is new when any of its values moved', () {
    const a = PatchMeterReading(level: 0.1, heldPeak: 0.2, clip: false);
    expect(
      a.showsSameAs(
        const PatchMeterReading(level: 0.1, heldPeak: 0.2, clip: false),
      ),
      isTrue,
    );
    expect(
      a.showsSameAs(
        const PatchMeterReading(level: 0.1, heldPeak: 0.2, clip: true),
      ),
      isFalse,
    );
  });

  test('a grid reading compares every cell', () {
    PatchGridMeterReading grid(double level, bool muted) =>
        PatchGridMeterReading(
          levels: Float32List.fromList([0, level]),
          muted: [false, muted],
        );
    expect(grid(0.5, false).showsSameAs(grid(0.5, false)), isTrue);
    expect(grid(0.5, false).showsSameAs(grid(0.6, false)), isFalse);
    expect(grid(0.5, false).showsSameAs(grid(0.5, true)), isFalse);
  });

  test('a trace or a frame is the same while its number stands', () {
    PatchScopeTrace trace(int n, double v) => PatchScopeTrace(
      xy: false,
      traceNumber: n,
      first: Float32List.fromList([v]),
      second: Float32List.fromList([v]),
    );
    expect(trace(2, 0.1).showsSameAs(trace(2, 0.9)), isTrue);
    expect(trace(2, 0.1).showsSameAs(trace(3, 0.1)), isFalse);

    PatchSpectrumFrame frame(int n) => PatchSpectrumFrame(
      phase: false,
      fftSize: 16,
      frameNumber: n,
      sampleRate: 48000,
      bins: Float32List(9),
    );
    expect(frame(4).showsSameAs(frame(4)), isTrue);
    expect(frame(4).showsSameAs(frame(5)), isFalse);
    expect(frame(1).binFrequency(2), 6000);

    PatchPlotFrame plot(int n) =>
        PatchPlotFrame(points: 0, frameNumber: n, subplots: const []);
    expect(plot(1).showsSameAs(plot(1)), isTrue);
    expect(plot(1).showsSameAs(plot(2)), isFalse);
  });

  test('a waveform view is new for a change or a buffer edit', () {
    expect(view().showsSameAs(view()), isTrue);
    expect(view().showsSameAs(view(change: 2)), isFalse);
    expect(view().showsSameAs(view(version: 1)), isFalse);
    expect(view().showsSameAs(view(writes: 1)), isFalse);
  });

  test('a waveform view maps times and amplitudes onto its panel', () {
    final whole = view();
    expect(whole.shownLengthMs, 1000);
    expect(whole.positionOf(250), 0.25);

    final part = view(start: 200, length: 400);
    expect(part.shownLengthMs, 400);
    expect(part.positionOf(400), 0.5);
    expect(view(start: 600).shownLengthMs, 400, reason: 'to the end');

    expect(whole.heightPositionOf(1), 0);
    expect(whole.heightPositionOf(-1), 1);
    expect(PatchWaveformView.mouseY(0), 1);
    expect(PatchWaveformView.mouseY(0.25), 0.5);
    expect(PatchWaveformView.mouseY(1), -1);
    // The amplitude the object makes of a mouse y (`(y - voffset) / vzoom`)
    // is drawn where the pointer was (#647).
    for (final (zoom, offset) in [(0.5, 0.0), (2.0, 0.5), (1.0, -0.3)]) {
      final zoomed = view(zoom: zoom, offset: offset);
      for (final down in [0.1, 0.5, 0.8]) {
        final amplitude = (PatchWaveformView.mouseY(down) - offset) / zoom;
        expect(zoomed.heightPositionOf(amplitude), closeTo(down, 1e-9));
      }
    }
  });

  test('a plot subplot shows the dB the atodb filter sends as they are, '
      'silence below any range (#643)', () {
    PatchPlotSubplot subplot(List<double> values, {required bool decibels}) =>
        PatchPlotSubplot(
          domain: const PatchPlotAxis(start: 0, end: 1, log: false),
          range: const PatchPlotAxis(start: -60, end: 0, log: false),
          xOrigin: 0,
          yOrigin: 0,
          decibels: decibels,
          values: Float32List.fromList(values),
        );
    // What the engine sends for amplitudes of 1, 0.1 and 0.
    final s = subplot([0, -20, PatchPlotSubplot.silenceDb], decibels: true);
    expect(s.shown(0), 0);
    expect(s.shown(1), -20);
    expect(s.shown(2), double.negativeInfinity);
    expect(s.range.position(s.shown(2)), double.negativeInfinity);
    final amplitudes = subplot([1, -999, 0], decibels: false);
    expect(amplitudes.shown(1), -999, reason: 'only a dB subplot has a floor');
    expect(amplitudes.shown(2), 0);
    expect(s.domainPosition(0), 0);
    expect(s.domainPosition(1), 0.5);
    expect(s.domainPosition(2), 1);
  });
}
