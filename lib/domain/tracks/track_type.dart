/// The three things a `track.` node can be (design `docs/design/tracks.md` §3).
enum TrackType {
  /// A device line, a strip and clip slots.
  track('track'),

  /// An aux bus: strip and effects, top level only, the only send target.
  returnBus('return'),

  /// A registry group: a bus its child tracks run through.
  group('group');

  const TrackType(this.wire);

  /// The payload's `type` value. Frozen: it is in saved projects.
  final String wire;

  /// The type saved as [wire]. Throws a [FormatException] for any other value.
  static TrackType parse(Object? wire) => values.firstWhere(
    (type) => type.wire == wire,
    orElse: () => throw FormatException('Unknown track type: "$wire".'),
  );
}
