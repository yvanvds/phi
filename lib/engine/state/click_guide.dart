import '../../domain/project/entity_address.dart';
import '../bridge/patch_clock.dart';

/// The time domain that the click counts along with (design
/// `docs/design/tracks.md` §8).
class ClickGuide {
  const ClickGuide({
    required this.domain,
    required this.clock,
    required this.beatsPerBar,
    this.origin,
  });

  final EntityAddress domain;

  /// The clock of [domain].
  final PatchClock clock;

  final int beatsPerBar;

  /// The beat of [clock] where bar 1 starts, or `null` while nothing plays in the
  /// domain: it has no bars then.
  final double? origin;

  /// The [domain] as the user knows it.
  String get name => domain.segments.join('.');

  @override
  bool operator ==(Object other) =>
      other is ClickGuide &&
      other.domain == domain &&
      identical(other.clock, clock) &&
      other.beatsPerBar == beatsPerBar &&
      other.origin == origin;

  @override
  int get hashCode => Object.hash(domain, clock, beatsPerBar, origin);
}
