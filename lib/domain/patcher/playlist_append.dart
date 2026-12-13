import 'dart:math' as math;

/// Sound files dropped onto a `~playlist` (issue #654), as the `append`
/// messages the object takes on its left inlet.
///
/// Places count from 1, as clips do. A file dropped on a clip's row goes in
/// before that clip, and the clips from there on move down; one dropped past
/// the last row goes at the end. Several files keep the order they came in.
abstract final class PlaylistAppend {
  /// The place files dropped over the row of the clip at [index] (from 0) go
  /// to, in a list of [count] clips; `null` for the end, past the last clip
  /// or on an empty list.
  static int? placeAt(int index, int count) {
    final at = math.max(0, index);
    return at < count ? at + 1 : null;
  }

  /// The messages that put [names] into the list from [place] on (`null`: at
  /// the end): `append <name> <place>`, or `append <name>`.
  static List<String> messages(List<String> names, int? place) => [
    for (var i = 0; i < names.length; i++)
      place == null ? 'append ${names[i]}' : 'append ${names[i]} ${place + i}',
  ];
}
