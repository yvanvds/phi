/// One clip of a `~playlist` as its GUI value reports it (issue #637): the
/// name it goes by, the length of its file and the part of the file it plays,
/// all in milliseconds.
///
/// Without a selection of its own a clip plays its whole file, and the engine
/// then reports 0 and the length as the selection ([isWhole]).
class PlaylistClip {
  const PlaylistClip({
    required this.name,
    required this.lengthMs,
    required this.startMs,
    required this.endMs,
  });

  /// The name the clip goes by: the last part of the file name it was
  /// appended with.
  final String name;

  /// The length of the clip's file.
  final double lengthMs;

  /// Where in its file the clip starts playing.
  final double startMs;

  /// Where in its file the clip stops playing.
  final double endMs;

  /// How close to the ends of the file a selection may come and still count as
  /// the whole file, as a fraction of it: the engine holds a selection to
  /// whole sample frames.
  static const double wholeTolerance = 1e-3;

  /// [startMs] as a fraction of the file, 0 to 1.
  double get start =>
      lengthMs > 0 ? (startMs / lengthMs).clamp(0.0, 1.0).toDouble() : 0;

  /// [endMs] as a fraction of the file, 0 to 1.
  double get end =>
      lengthMs > 0 ? (endMs / lengthMs).clamp(0.0, 1.0).toDouble() : 1;

  /// Whether the clip plays its whole file.
  bool get isWhole => start <= wholeTolerance && end >= 1 - wholeTolerance;

  @override
  bool operator ==(Object other) =>
      other is PlaylistClip &&
      other.name == name &&
      other.lengthMs == lengthMs &&
      other.startMs == startMs &&
      other.endMs == endMs;

  @override
  int get hashCode => Object.hash(name, lengthMs, startMs, endMs);

  @override
  String toString() => 'PlaylistClip($name, $lengthMs, $startMs, $endMs)';
}
