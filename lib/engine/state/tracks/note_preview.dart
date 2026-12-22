import 'dart:async';

import '../../../domain/project/entity_address.dart';

/// Lets a note be heard for a moment on a track: one that was clicked in the piano
/// roll or stepped in. A new one ends the one before.
class NotePreview {
  NotePreview({required this._play, required this._release});

  /// How long a note sounds.
  static const Duration hold = Duration(milliseconds: 350);

  final void Function(
    EntityAddress track, {
    required int pitch,
    required double velocity,
  })
  _play;
  final void Function(EntityAddress track, {int? pitch}) _release;

  (EntityAddress, int)? _sounding;
  Timer? _timer;

  /// Plays [pitch] on [track]. [velocity] is `0..1`.
  void play(
    EntityAddress track, {
    required int pitch,
    required double velocity,
  }) {
    end();
    _play(track, pitch: pitch, velocity: velocity);
    _sounding = (track, pitch);
    _timer = Timer(hold, end);
  }

  void end() {
    if (_sounding case (final track, final pitch)) {
      _release(track, pitch: pitch);
    }
    clear();
  }

  /// Forgets the note: something else has silenced it.
  void clear() {
    _timer?.cancel();
    _timer = null;
    _sounding = null;
  }

  /// Follows tracks to their new addresses. [moves] is old → new.
  void rekey(Map<EntityAddress, EntityAddress> moves) {
    if (_sounding case (final track, final pitch)) {
      _sounding = (moves[track] ?? track, pitch);
    }
  }
}
