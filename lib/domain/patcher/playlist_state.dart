import 'dart:math' as math;

import 'playlist_clip.dart';

/// What a `~playlist` holds and plays, read from its GUI value (issue #637).
///
/// The value is `<serial> <clips> <playing> <paused> <where>`, then per clip
/// `<name> <length ms> <start ms> <end ms>`. [serial] counts the changes to
/// the list, so a selection, a move or a removal shows as a new serial.
/// [playing] is the number of the clip that plays (from 1; 0 for none) and
/// [where] how far into its file it is, 0 to 1.
class PlaylistState {
  const PlaylistState({
    required this.serial,
    required this.clips,
    required this.playing,
    required this.paused,
    required this.where,
  });

  /// Read a GUI value.
  ///
  /// The value is read whole, as one string, so a name is one word unless the
  /// numbers tell otherwise: a clip's name runs on, word by word, while the
  /// three words after it are not all numbers and the clips after it still
  /// have a word each to be named by. A value too short for the clips it
  /// counts keeps the clips it has in full; a malformed head reads as [empty].
  factory PlaylistState.parse(String raw) {
    final words = raw.trim().split(RegExp(r'\s+'));
    if (words.length < _headWords) return empty;
    final serial = int.tryParse(words[0]);
    final count = int.tryParse(words[1]);
    final playing = int.tryParse(words[2]);
    final where = double.tryParse(words[4]);
    if (serial == null || count == null || playing == null || where == null) {
      return empty;
    }
    final clips = <PlaylistClip>[];
    var at = _headWords;
    for (var i = 0; i < count; i++) {
      // The most words this clip's name can take and leave every later clip
      // a one-word name and its three numbers; one, in a value cut short.
      final later = count - i - 1;
      final most = math.max(
        1,
        words.length - at - _numberWords - later * _clipWords,
      );
      var nameWords = 1;
      while (nameWords < most && !_numbersAt(words, at + nameWords)) {
        nameWords++;
      }
      final numbers = at + nameWords;
      if (!_numbersAt(words, numbers)) break;
      clips.add(
        PlaylistClip(
          name: words.sublist(at, numbers).join(' '),
          lengthMs: double.parse(words[numbers]),
          startMs: double.parse(words[numbers + 1]),
          endMs: double.parse(words[numbers + 2]),
        ),
      );
      at = numbers + _numberWords;
    }
    return PlaylistState(
      serial: serial,
      clips: List.unmodifiable(clips),
      playing: playing.clamp(0, clips.length),
      paused: words[3] == '1',
      where: where.isFinite ? where.clamp(0.0, 1.0).toDouble() : 0,
    );
  }

  /// An empty list that plays nothing: what a value that cannot be read
  /// shows.
  static const PlaylistState empty = PlaylistState(
    serial: 0,
    clips: [],
    playing: 0,
    paused: false,
    where: 0,
  );

  /// Counts the changes to the list.
  final int serial;

  /// The clips, in the order they play.
  final List<PlaylistClip> clips;

  /// The number of the clip that plays, from 1; 0 while none does.
  final int playing;

  /// Whether the clip that plays is paused.
  final bool paused;

  /// How far into its file the clip that plays is, 0 to 1.
  final double where;

  /// How many clips there are.
  int get count => clips.length;

  /// The words of the value's head.
  static const int _headWords = 5;

  /// The numbers after a clip's name.
  static const int _numberWords = 3;

  /// The fewest words a clip takes: a name and its numbers.
  static const int _clipWords = 1 + _numberWords;

  static bool _numbersAt(List<String> words, int at) {
    if (at + _numberWords > words.length) return false;
    for (var i = at; i < at + _numberWords; i++) {
      if (double.tryParse(words[i]) == null) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) {
    if (other is! PlaylistState ||
        other.serial != serial ||
        other.playing != playing ||
        other.paused != paused ||
        other.where != where ||
        other.clips.length != clips.length) {
      return false;
    }
    for (var i = 0; i < clips.length; i++) {
      if (other.clips[i] != clips[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(serial, playing, paused, where, Object.hashAll(clips));
}
