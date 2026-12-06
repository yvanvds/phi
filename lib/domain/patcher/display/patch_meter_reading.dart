import 'patch_display_state.dart';

/// What a peak meter (`~meter`) or an RMS level meter (`~levelmeter`) shows
/// (issue #571).
///
/// The unit depends on the object: a `~meter` reports amplitudes (1 is
/// 0 dBFS), a `~levelmeter` decibels against its offset, -200 for silence.
/// `MeterScale` maps either to a position on the bar.
class PatchMeterReading extends PatchDisplayState {
  const PatchMeterReading({
    required this.level,
    required this.heldPeak,
    required this.clip,
  });

  /// What a fresh `~meter` reads: silence.
  static const PatchMeterReading silentMeter = PatchMeterReading(
    level: 0,
    heldPeak: 0,
    clip: false,
  );

  /// What a fresh `~levelmeter` reads: -200 dB, its silence.
  static const PatchMeterReading silentLevelMeter = PatchMeterReading(
    level: -200,
    heldPeak: -200,
    clip: false,
  );

  /// The level of the last update interval.
  final double level;

  /// The highest [level] within the hold time, in the same unit.
  final double heldPeak;

  /// Whether a sample went above 1 in magnitude since the last `clear`.
  final bool clip;

  @override
  bool showsSameAs(PatchDisplayState other) => this == other;

  @override
  bool operator ==(Object other) =>
      other is PatchMeterReading &&
      other.level == level &&
      other.heldPeak == heldPeak &&
      other.clip == clip;

  @override
  int get hashCode => Object.hash(level, heldPeak, clip);

  @override
  String toString() =>
      'PatchMeterReading(level: $level, heldPeak: $heldPeak, clip: $clip)';
}
