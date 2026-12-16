import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/filter_editor/biquad_section.dart';

void main() {
  test('the identity section passes every frequency at unity', () {
    for (final w in [0.0, 0.5, 1.5, math.pi]) {
      expect(BiquadSection.identity.magnitudeAt(w), closeTo(1, 1e-12));
    }
  });

  test('a two-tap average is 1 at DC and 0 at Nyquist', () {
    const s = BiquadSection(0.5, 0.5, 0, 0, 0);
    expect(s.magnitudeAt(0), closeTo(1, 1e-12));
    expect(s.magnitudeAt(math.pi / 2), closeTo(math.sqrt1_2, 1e-12));
    expect(s.magnitudeAt(math.pi), closeTo(0, 1e-12));
  });

  test('feedback is subtracted: b1 = -0.5 doubles the gain at DC', () {
    // y = x + 0.5·y[n-1] → H(1) = 1 / (1 - 0.5) = 2.
    const s = BiquadSection(1, 0, 0, -0.5, 0);
    expect(s.magnitudeAt(0), closeTo(2, 1e-12));
    expect(s.magnitudeAt(math.pi), closeTo(1 / 1.5, 1e-12));
  });

  test('a pole on the unit circle is infinite there', () {
    const s = BiquadSection(1, 0, 0, -1, 0);
    expect(s.magnitudeAt(0), double.infinity);
  });

  test('fromList reads five numbers from an offset, or nothing', () {
    expect(
      BiquadSection.fromList([9, 1, 2, 3, 4, 5], 1),
      const BiquadSection(1, 2, 3, 4, 5),
    );
    expect(BiquadSection.fromList([1, 2, 3, 4]), isNull);
  });
}
