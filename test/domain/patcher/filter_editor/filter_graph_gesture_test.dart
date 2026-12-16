import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/filter_editor/biquad_section.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band_mode.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_edit.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_gesture.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_view.dart';

void main() {
  final view = FilterGraphView(width: 312, height: 108, sampleRate: 48000);
  const bell = FilterBand(
    mode: FilterBandMode.peaknotch,
    frequency: 200,
    gain: 1,
    q: 2,
    section: BiquadSection.identity,
  );
  const low = FilterBand(
    mode: FilterBandMode.lowpass,
    frequency: 2000,
    gain: 1,
    q: 0.707,
    section: BiquadSection.identity,
  );

  FilterGraphGesture gesture() =>
      FilterGraphGesture(view: view, bands: const [bell, low]);

  test('a press off every handle takes nothing and sends nothing', () {
    final g = gesture();
    expect(g.down(150, 20), isNull);
    expect(g.selected, isNull);
    expect(g.moveTo(200, 30), isNull);
  });

  test('a drag moves a bell across in frequency and up in gain, holding '
      'the grab point', () {
    final g = gesture();
    // Grabbed 2 px right of and 1 px below the handle at (106, 54).
    expect(g.down(108, 55), 0);
    expect(g.selected, 0);
    expect(g.moveTo(108, 55), isNull, reason: 'nothing moved');
    expect(
      g.moveTo(208, 31),
      FilterGraphEdit(
        band: 0,
        frequency: 2000,
        gain: FilterGraphView.fromDb(12),
        q: 2,
      ),
    );
    expect(g.moveTo(208, 31), isNull, reason: 'a repeat');
    g.up();
    expect(g.selected, isNull);
  });

  test('a band that reads no gain moves only across', () {
    final g = gesture();
    expect(g.down(206, 54), 1);
    final edit = g.moveTo(106, 10)!;
    expect(edit.frequency, 200);
    expect(edit.gain, 1);
    expect(edit.q, 0.707);
  });

  test('an alt-drag sets the Q, an octave per 30 px, up raising it', () {
    final g = gesture();
    expect(g.down(106, 54, alt: true), 0);
    expect(g.moveTo(140, 24)!.q, 4, reason: 'frequency kept, Q doubled');
    expect(g.moveTo(140, 24 + 60)!.q, 1);
    final edit = g.moveTo(0, 54 + 10000)!;
    expect(edit.q, FilterGraphView.minQ);
    expect(edit.frequency, 200);
  });

  test('the wheel over a band steps its Q by a quarter octave', () {
    final up = FilterGraphGesture.wheel(const [bell, low], 0, -1)!;
    expect(up.q, 2.38);
    expect(up.frequency, 200);
    expect(FilterGraphGesture.wheel(const [bell, low], 0, 1)!.q, 1.68);
    expect(FilterGraphGesture.wheel(const [bell, low], 0, 0), isNull);
    expect(FilterGraphGesture.wheel(const [bell, low], 5, 1), isNull);
  });

  test('an edit is sent as setparams, numbers as a person would type', () {
    expect(
      const FilterGraphEdit(
        band: 2,
        frequency: 1250,
        gain: 0.5,
        q: 0.707,
      ).message,
      'setparams 2 1250 0.5 0.707',
    );
  });
}
