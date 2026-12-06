import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/meter_scale.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
import 'package:phi/domain/patcher/display/spectrum_scale.dart';

/// The pure-Dart layout of the display bodies (issue #571): where a meter
/// reading, a spectrum bin and a plot value land.
void main() {
  group('MeterScale', () {
    test('a peak meter spans -60 dB to 0 dBFS', () {
      const s = MeterScale.peak;
      expect(s.positionOfAmplitude(1), 1);
      expect(s.positionOfAmplitude(0.001), closeTo(0, 1e-9), reason: '-60 dB');
      expect(s.positionOfAmplitude(0.1), closeTo(2 / 3, 1e-9));
      expect(s.positionOfAmplitude(0), 0);
      expect(s.positionOfAmplitude(2), 1, reason: 'clamped above');
      expect(s.positionOfAmplitude(-0.1), closeTo(2 / 3, 1e-9));
      expect(s.zeroPosition, 1);
    });

    test('a level meter reads dB and keeps headroom above its 0', () {
      const s = MeterScale.level;
      expect(s.positionOfDb(-200), 0);
      expect(s.positionOfDb(6), 1);
      expect(s.zeroPosition, closeTo(60 / 66, 1e-9));
      expect(s.positionOfDb(double.nan), 0);
    });
  });

  group('SpectrumScale', () {
    const s = SpectrumScale();

    test('frequency runs logarithmically from 20 Hz to Nyquist', () {
      expect(s.positionOfFrequency(20, 24000), 0);
      expect(s.positionOfFrequency(24000, 24000), closeTo(1, 1e-9));
      final mid = math.sqrt(20 * 24000);
      expect(s.positionOfFrequency(mid, 24000), closeTo(0.5, 1e-9));
      expect(s.positionOfFrequency(0, 24000), double.negativeInfinity);
      expect(s.positionOfFrequency(10, 24000), lessThan(0));
    });

    test('amplitude runs from -90 dB to 0 dB, phase from -π to π', () {
      expect(s.positionOfAmplitude(1), 1);
      expect(s.positionOfAmplitude(0), 0);
      expect(
        s.positionOfAmplitude(math.pow(10, -45 / 20).toDouble()),
        closeTo(0.5, 1e-9),
      );
      expect(s.positionOfPhase(-math.pi), 0);
      expect(s.positionOfPhase(0), 0.5);
      expect(s.positionOfPhase(math.pi), 1);
    });
  });

  group('PatchPlotAxis', () {
    test('a linear axis maps start to 0 and end to 1', () {
      const a = PatchPlotAxis(start: -1, end: 1, log: false);
      expect(a.position(-1), 0);
      expect(a.position(0), 0.5);
      expect(a.position(2), 1.5);
      expect(a.valueAt(0.25), -0.5);
    });

    test('a log axis spreads decades evenly', () {
      const a = PatchPlotAxis(start: 1, end: 100, log: true);
      expect(a.position(10), closeTo(0.5, 1e-9));
      expect(a.valueAt(0.5), closeTo(10, 1e-9));
      expect(a.position(0), double.negativeInfinity);
    });

    test('a log axis that reaches 0 is drawn linear', () {
      const a = PatchPlotAxis(start: 0, end: 10, log: true);
      expect(a.position(5), 0.5);
    });

    test('a degenerate axis puts everything at its start', () {
      const a = PatchPlotAxis(start: 3, end: 3, log: false);
      expect(a.position(7), 0);
    });
  });
}
