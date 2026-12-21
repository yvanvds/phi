import 'launch_quantisation.dart';

/// Where the bars and beats of a playing time domain fall on its clock (design
/// `docs/design/tracks.md` §6).
class BarGrid {
  const BarGrid({required this.origin, required this.beatsPerBar});

  /// The clock beat where bar 1 starts.
  final double origin;

  final int beatsPerBar;

  /// The first beat at or after [beat] where a launch with [quantisation] can
  /// happen. Never before bar 1.
  double next(LaunchQuantisation quantisation, double beat) {
    if (beat <= origin) return origin;
    return switch (quantisation) {
      LaunchQuantisation.bar => _nextMultiple(beatsPerBar, beat),
      LaunchQuantisation.beat => _nextMultiple(1, beat),
      LaunchQuantisation.none => beat,
    };
  }

  double _nextMultiple(int step, double beat) =>
      origin + ((beat - origin) / step - _epsilon).ceil() * step;

  /// Keeps a beat that is on the grid but for rounding from skipping to the
  /// next line.
  static const double _epsilon = 1e-9;

  @override
  bool operator ==(Object other) =>
      other is BarGrid &&
      other.origin == origin &&
      other.beatsPerBar == beatsPerBar;

  @override
  int get hashCode => Object.hash(origin, beatsPerBar);

  @override
  String toString() => 'BarGrid(from $origin, $beatsPerBar/bar)';
}
