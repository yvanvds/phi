import 'dart:math' as math;

/// Where a meter reading sits on a meter's bar, 0 at the bottom and 1 at the
/// top (issue #571): a decibel scale from [floorDb] to [ceilingDb].
///
/// A `~meter` reports amplitudes, so its reading goes through
/// [positionOfAmplitude]; a `~levelmeter` reports decibels against its own
/// offset, so it goes through [positionOfDb] directly.
class MeterScale {
  const MeterScale({required this.floorDb, required this.ceilingDb})
    : assert(floorDb < ceilingDb);

  /// A peak meter's scale: 60 dB of range up to 0 dBFS, where it clips.
  static const MeterScale peak = MeterScale(floorDb: -60, ceilingDb: 0);

  /// A level meter's scale: 60 dB below its 0 and 6 dB of headroom above,
  /// as a VU meter reads past its 0.
  static const MeterScale level = MeterScale(floorDb: -60, ceilingDb: 6);

  /// The bottom of the bar, in dB.
  final double floorDb;

  /// The top of the bar, in dB.
  final double ceilingDb;

  /// Where [db] sits on the bar, clamped to it.
  double positionOfDb(double db) {
    if (db.isNaN) return 0;
    return ((db - floorDb) / (ceilingDb - floorDb)).clamp(0.0, 1.0);
  }

  /// Where an amplitude (1 is 0 dB) sits on the bar, clamped to it; silence
  /// is the bottom.
  double positionOfAmplitude(double amplitude) {
    final a = amplitude.abs();
    if (a <= 0 || a.isNaN) return 0;
    return positionOfDb(20 * math.log(a) / math.ln10);
  }

  /// Where 0 dB sits on the bar — the mark a level meter draws its headroom
  /// above.
  double get zeroPosition => positionOfDb(0);
}
