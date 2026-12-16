import 'dart:math' as math;

import 'biquad_section.dart';
import 'filter_band_mode.dart';

/// One band of a `~filtergraph` (issue #485), as its GUI value cell spells it:
/// twelve numbers, the mode, frequency, gain and Q, `gainmode`, `displaydot`,
/// the coefficients `a0 a1 a2 b1 b2` at the engine's live sample rate, and
/// `analog`.
class FilterBand {
  const FilterBand({
    required this.mode,
    required this.frequency,
    required this.gain,
    required this.q,
    required this.section,
    this.gainEnabled = false,
    this.handle = false,
    this.analog = false,
  });

  /// How many numbers a band cell holds.
  static const int width = 12;

  /// The band read from the [width] numbers starting at [from] in [values], or
  /// null when they are not there or the mode is not one the engine knows.
  static FilterBand? fromList(List<double> values, [int from = 0]) {
    if (from < 0 || values.length < from + width) return null;
    final mode = FilterBandMode.fromIndex(values[from].round());
    final section = BiquadSection.fromList(values, from + 6);
    if (mode == null || section == null) return null;
    return FilterBand(
      mode: mode,
      frequency: values[from + 1],
      gain: values[from + 2],
      q: values[from + 3],
      gainEnabled: values[from + 4] != 0,
      handle: values[from + 5] != 0,
      section: section,
      analog: values[from + 11] != 0,
    );
  }

  final FilterBandMode mode;

  /// In Hz.
  final double frequency;

  /// Linear.
  final double gain;

  /// The Q, or a shelf's slope.
  final double q;

  /// `gainmode`: whether a lowpass, highpass, bandpass, bandstop or resonant
  /// band reads its gain.
  final bool gainEnabled;

  /// `displaydot`: whether a display band shows a handle (Max's; the editor
  /// draws none for a display band, whose settings change nothing).
  final bool handle;

  /// `analog`: the matched design of a bandpass or peak/notch band.
  final bool analog;

  /// The band's coefficients.
  final BiquadSection section;

  /// Whether the band has a handle to drag: it is a filter, not five
  /// coefficients.
  bool get isEditable => mode.isFilter;

  /// Whether the band's handle sits at its gain, and a vertical drag sets it.
  bool get readsGain => mode.readsGain(gainEnabled: gainEnabled);

  /// The band's linear gain at [hz], its coefficients running at
  /// [sampleRate].
  double magnitudeAt(double hz, double sampleRate) =>
      sampleRate > 0 ? section.magnitudeAt(2 * math.pi * hz / sampleRate) : 1;

  @override
  bool operator ==(Object other) =>
      other is FilterBand &&
      other.mode == mode &&
      other.frequency == frequency &&
      other.gain == gain &&
      other.q == q &&
      other.gainEnabled == gainEnabled &&
      other.handle == handle &&
      other.analog == analog &&
      other.section == section;

  @override
  int get hashCode => Object.hash(
    mode,
    frequency,
    gain,
    q,
    gainEnabled,
    handle,
    analog,
    section,
  );

  @override
  String toString() =>
      'FilterBand(${mode.name}, $frequency Hz, gain $gain, Q $q, $section)';
}
