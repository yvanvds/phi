import 'filter_band.dart';

/// What a `~filtergraph` holds (issue #485), read from its GUI value: cell 0,
/// `<bands> <edited> <highlighted>`, then one [FilterBand] cell per band.
///
/// Read **whole**: `guiValue` is the engine's consistent snapshot, and every
/// cell has a fixed number of numbers, so the whole string splits back into
/// cells by counting.
class FilterGraphState {
  const FilterGraphState({
    required this.bands,
    this.edited = 0,
    this.highlighted = -1,
  });

  /// The whole GUI value read back, or null when it is not one: empty (the
  /// engine answers `''` while a message holds the object), or cut short.
  static FilterGraphState? parse(String value) {
    final words = value.trim().split(RegExp(r'\s+'));
    if (words.length < 3) return null;
    final numbers = <double>[];
    for (final w in words) {
      final n = double.tryParse(w);
      if (n == null) return null;
      numbers.add(n);
    }
    final count = numbers[0].round();
    if (count < 1 || numbers.length < 3 + count * FilterBand.width) {
      return null;
    }
    final bands = <FilterBand>[];
    for (var i = 0; i < count; i++) {
      final band = FilterBand.fromList(numbers, 3 + i * FilterBand.width);
      if (band == null) return null;
      bands.add(band);
    }
    return FilterGraphState(
      bands: List.unmodifiable(bands),
      edited: numbers[1].round().clamp(0, count - 1),
      highlighted: numbers[2].round() < count ? numbers[2].round() : -1,
    );
  }

  /// The bands in use, in band order.
  final List<FilterBand> bands;

  /// The band being edited — the one a frequency, gain or Q inlet and a mode
  /// word reach.
  final int edited;

  /// The band a host highlights (`selectfilt`), -1 for none.
  final int highlighted;

  /// The linear gain of every band together at [hz], at [sampleRate].
  double magnitudeAt(double hz, double sampleRate) {
    var gain = 1.0;
    for (final band in bands) {
      gain *= band.magnitudeAt(hz, sampleRate);
    }
    return gain;
  }

  @override
  bool operator ==(Object other) {
    if (other is! FilterGraphState ||
        other.edited != edited ||
        other.highlighted != highlighted ||
        other.bands.length != bands.length) {
      return false;
    }
    for (var i = 0; i < bands.length; i++) {
      if (other.bands[i] != bands[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(edited, highlighted, Object.hashAll(bands));
}
