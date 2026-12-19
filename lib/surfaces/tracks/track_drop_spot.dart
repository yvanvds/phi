import '../../engine/state/tracks/track_strip.dart';

/// A place among the columns: in [group], or at the top level for `null`, in
/// front of [before], or last for `null`.
///
/// It holds strips, not addresses, so it stays right when one is renamed.
class TrackDropSpot {
  const TrackDropSpot({this.group, this.before});

  final TrackStrip? group;
  final TrackStrip? before;
}
