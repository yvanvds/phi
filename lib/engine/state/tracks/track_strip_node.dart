import 'track_strip.dart';

/// A track or group with the strips inside it, as the columns show them.
class TrackStripNode {
  const TrackStripNode(this.strip, {this.children = const []});

  final TrackStrip strip;

  /// What is in the group, in order. Empty for a track.
  final List<TrackStripNode> children;

  /// This strip and all strips inside it, a group before what is in it.
  Iterable<TrackStrip> get strips => [
    strip,
    for (final child in children) ...child.strips,
  ];
}
