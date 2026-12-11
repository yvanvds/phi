/// A selection dragged across one clip of a `~playlist` (issue #637).
///
/// Positions are fractions of the clip's file, 0 to 1, the way the row draws
/// the file across its width. The press is one end, the pointer the other;
/// dragging back past the press swaps them. A drag that spans too little to
/// play ([isEmpty]) sends nothing, since the object refuses a selection whose
/// end is at or before its start.
class PlaylistSelectDrag {
  PlaylistSelectDrag({required this.clip, required double at})
    : _anchor = _held(at),
      _at = _held(at);

  /// The clip's number, from 1.
  final int clip;

  final double _anchor;
  double _at;

  /// The least a selection spans, as a fraction of the file.
  static const double minSpan = 1e-3;

  /// The pointer moved to [at].
  void update(double at) => _at = _held(at);

  /// The start of the selection, 0 to 1.
  double get low => _anchor < _at ? _anchor : _at;

  /// The end of the selection, 0 to 1.
  double get high => _anchor < _at ? _at : _anchor;

  /// Whether the drag spans too little to select anything.
  bool get isEmpty => high - low < minSpan;

  /// The message that gives the clip this selection, `selection` with the
  /// clip's number and the ends as fractions of the file.
  String get message =>
      'selection $clip ${low.toStringAsFixed(4)} ${high.toStringAsFixed(4)}';

  static double _held(double at) =>
      at.isNaN ? 0 : at.clamp(0.0, 1.0).toDouble();
}
