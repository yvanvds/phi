import 'dart:math' as math;

/// How a `~spectroscope` frame is laid out on its body (issue #571):
/// frequency across on a logarithmic axis from [lowHz] to the Nyquist
/// frequency, and an amplitude up on a decibel axis from [floorDb] to 0 dB (a
/// phase from -π to π).
class SpectrumScale {
  const SpectrumScale({this.lowHz = 20, this.floorDb = -90})
    : assert(lowHz > 0),
      assert(floorDb < 0);

  /// The lowest frequency drawn, at the left edge.
  final double lowHz;

  /// The amplitude drawn at the bottom edge, in dB.
  final double floorDb;

  /// Where [hz] sits across a frame whose top is [nyquistHz], 0 at [lowHz]
  /// and 1 at the Nyquist frequency; below 0 for a lower frequency (DC
  /// included, which is never drawn).
  double positionOfFrequency(double hz, double nyquistHz) {
    if (nyquistHz <= lowHz) return 0;
    if (hz <= 0) return double.negativeInfinity;
    return math.log(hz / lowHz) / math.log(nyquistHz / lowHz);
  }

  /// Where an amplitude (1 is 0 dB) sits up the body, clamped to it.
  double positionOfAmplitude(double amplitude) {
    final a = amplitude.abs();
    if (a <= 0 || a.isNaN) return 0;
    final db = 20 * math.log(a) / math.ln10;
    return (1 - db / floorDb).clamp(0.0, 1.0);
  }

  /// Where a phase in radians sits up the body, -π at the bottom and π at
  /// the top.
  double positionOfPhase(double radians) =>
      ((radians + math.pi) / (2 * math.pi)).clamp(0.0, 1.0);
}
