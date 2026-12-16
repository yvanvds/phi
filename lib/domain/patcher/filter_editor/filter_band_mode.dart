/// What a `~filtergraph` band is (issue #485): the engine's
/// `filterBands::MODE`, in its order, so [index] is the number the GUI value
/// spells and `mode <n>` takes, and [name] the word that sets it (`peaknotch`,
/// `lowshelf`, ...).
enum FilterBandMode {
  /// Five coefficients as they are: frequency, gain and Q change nothing.
  display('coefficients'),
  lowpass('lowpass'),
  highpass('highpass'),
  bandpass('bandpass'),
  bandstop('bandstop'),
  peaknotch('peak/notch'),
  lowshelf('low shelf'),
  highshelf('high shelf'),
  resonant('resonant'),
  allpass('allpass');

  const FilterBandMode(this.label);

  /// How the editor names the mode.
  final String label;

  /// The mode the GUI value spells as [index], or null for none.
  static FilterBandMode? fromIndex(int index) =>
      index >= 0 && index < values.length ? values[index] : null;

  /// Whether a band in this mode has a frequency, gain and Q to drag: every
  /// mode but [display].
  bool get isFilter => this != display;

  /// Whether a band in this mode reads its gain: peak/notch, the shelves and
  /// the allpass always, a lowpass, highpass, bandpass, bandstop or resonant
  /// band only with its gain switched on ([gainEnabled], `gainmode 1`).
  bool readsGain({required bool gainEnabled}) => switch (this) {
    display => false,
    peaknotch || lowshelf || highshelf || allpass => true,
    lowpass || highpass || bandpass || bandstop || resonant => gainEnabled,
  };
}
