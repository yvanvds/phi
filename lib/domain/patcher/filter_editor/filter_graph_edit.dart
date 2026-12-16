import '../slider_range.dart';

/// One edit a `~filtergraph` editor sends its object (issue #485): band
/// [band]'s new [frequency] (Hz), linear [gain] and [q].
///
/// Sent as [message], `setparams <band> <frequency> <gain> <q>`, which sets
/// the band without output; the body follows it with a `bang`, which sends
/// the band's index, bandwidth, Q, gain and frequency and then the
/// coefficients — what a drag on Max's `filtergraph~` sends.
class FilterGraphEdit {
  const FilterGraphEdit({
    required this.band,
    required this.frequency,
    required this.gain,
    required this.q,
  });

  final int band;
  final double frequency;
  final double gain;
  final double q;

  /// The message that makes the edit without output.
  String get message =>
      'setparams $band ${SliderRange.format(frequency)} '
      '${SliderRange.format(gain)} ${SliderRange.format(q)}';

  @override
  bool operator ==(Object other) =>
      other is FilterGraphEdit &&
      other.band == band &&
      other.frequency == frequency &&
      other.gain == gain &&
      other.q == q;

  @override
  int get hashCode => Object.hash(band, frequency, gain, q);

  @override
  String toString() => 'FilterGraphEdit($message)';
}
