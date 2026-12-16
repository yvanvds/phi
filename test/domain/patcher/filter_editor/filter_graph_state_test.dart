import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/filter_editor/biquad_section.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band_mode.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_state.dart';

void main() {
  // As the engine spells them: a float `1000.`, an int `1`.
  const lowpass =
      '1 1000. 1 0.707107 0 0 0.0039 0.0078 0.0039 -1.8153 0.8310 0';
  const bell = '5 2000 4 2 0 0 1.05 -1.9 0.85 -1.9 0.9 1';

  test('reads the head and every band cell', () {
    final state = FilterGraphState.parse('2 1 -1 $lowpass $bell')!;
    expect(state.bands, hasLength(2));
    expect(state.edited, 1);
    expect(state.highlighted, -1);
    final low = state.bands[0];
    expect(low.mode, FilterBandMode.lowpass);
    expect(low.frequency, 1000);
    expect(low.q, 0.707107);
    expect(low.readsGain, isFalse);
    expect(low.isEditable, isTrue);
    expect(
      low.section,
      const BiquadSection(0.0039, 0.0078, 0.0039, -1.8153, 0.8310),
    );
    final peak = state.bands[1];
    expect(peak.mode, FilterBandMode.peaknotch);
    expect(peak.gain, 4);
    expect(peak.readsGain, isTrue);
    expect(peak.analog, isTrue);
  });

  test('a lowpass with its gain on reads it; a display band has no handle', () {
    final state = FilterGraphState.parse(
      '2 0 1 1 500 2 0.7 1 0 1 0 0 0 0 0 0 100 1 1 0 1 1 0 0 0 0 0',
    )!;
    expect(state.bands[0].readsGain, isTrue);
    expect(state.bands[1].mode, FilterBandMode.display);
    expect(state.bands[1].isEditable, isFalse);
    expect(state.bands[1].handle, isTrue);
    expect(state.highlighted, 1);
  });

  test('an empty, cut-short or garbled value is no state', () {
    expect(FilterGraphState.parse(''), isNull, reason: 'the object was busy');
    expect(FilterGraphState.parse('1 0 -1'), isNull);
    expect(FilterGraphState.parse('2 0 -1 $lowpass'), isNull);
    expect(
      FilterGraphState.parse('1 0 -1 ${lowpass.replaceFirst('1000.', 'x')}'),
      isNull,
    );
    expect(
      FilterGraphState.parse('1 0 -1 ${lowpass.replaceFirst('1 ', '12 ')}'),
      isNull,
      reason: 'no such mode',
    );
  });

  test('an edited band past the count is held to the last band', () {
    expect(FilterGraphState.parse('1 3 5 $lowpass')!.edited, 0);
    expect(FilterGraphState.parse('1 3 5 $lowpass')!.highlighted, -1);
  });

  test('the response is the product of the bands', () {
    final state = FilterGraphState.parse(
      '2 0 -1 0 0 0 0 0 0 2 0 0 0 0 0 0 0 0 0 0 0 0.5 0.5 0 0 0 0',
    )!;
    expect(state.magnitudeAt(0, 48000), closeTo(2, 1e-12));
    expect(state.magnitudeAt(24000, 48000), closeTo(0, 1e-9));
    expect(state.magnitudeAt(1000, 0), 1, reason: 'no sample rate');
  });

  test('equal values are equal states', () {
    expect(
      FilterGraphState.parse('1 0 -1 $lowpass'),
      FilterGraphState.parse('1 0 -1 $lowpass'),
    );
    expect(
      FilterGraphState.parse('1 0 -1 $lowpass'),
      isNot(FilterGraphState.parse('1 0 0 $lowpass')),
    );
  });
}
