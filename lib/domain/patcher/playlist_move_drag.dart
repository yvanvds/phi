/// A clip of a `~playlist` dragged by its grip to another place in the list
/// (issue #637).
///
/// Places count from 1, as clips do: the clip ends up at the place it is
/// dropped on, and the clips between move over by one. Dropped where it
/// started, it sends nothing.
class PlaylistMoveDrag {
  PlaylistMoveDrag({required this.clip, required this.count})
    : _place = clip.clamp(1, count < 1 ? 1 : count);

  /// The number of the clip being moved, from 1.
  final int clip;

  /// How many clips the list holds.
  final int count;

  int _place;

  /// The place the clip would be dropped at now.
  int get place => _place;

  /// The pointer is over place [place]; one past either end is held to it.
  void update(int place) => _place = place.clamp(1, count < 1 ? 1 : count);

  /// Whether dropping now would move the clip at all.
  bool get moves => _place != clip;

  /// The message that moves the clip: `move <clip> <place>`.
  String get message => 'move $clip $_place';
}
