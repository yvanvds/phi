import 'package:flutter/foundation.dart';

import '../../../domain/project/entity_address.dart';

/// The track that is played from the MIDI input: the armed one (design
/// `docs/design/tracks.md` §8). One at a time, and never saved.
///
/// Notifies when [armed] changes, also when that track gets another address.
class TrackInput extends ChangeNotifier {
  TrackInput({required this._play, required this._release});

  final void Function(
    EntityAddress track, {
    required int pitch,
    required double velocity,
  })
  _play;
  final void Function(EntityAddress track, {int? pitch}) _release;

  EntityAddress? _armed;

  /// The keys that are down, each with the track it plays.
  final Map<int, EntityAddress> _held = {};

  /// The armed track, or `null`.
  EntityAddress? get armed => _armed;

  /// Arms [track], or disarms for `null`. What the keys still hold is released.
  void arm(EntityAddress? track) {
    if (track == _armed) return;
    for (final MapEntry(key: pitch, value: track) in _held.entries) {
      _release(track, pitch: pitch);
    }
    _held.clear();
    _armed = track;
    notifyListeners();
  }

  /// A key goes down. [velocity] is `0..1`.
  void noteOn(int pitch, double velocity) {
    final track = _armed;
    if (track == null) return;
    _held[pitch] = track;
    _play(track, pitch: pitch, velocity: velocity);
  }

  void noteOff(int pitch) {
    final track = _held.remove(pitch);
    if (track != null) _release(track, pitch: pitch);
  }

  /// Forgets the held keys: something else has silenced them.
  void clear() => _held.clear();

  /// Follows tracks to their new addresses. [moves] is old → new.
  void rekey(Map<EntityAddress, EntityAddress> moves) {
    _held.updateAll((_, track) => moves[track] ?? track);
    final moved = moves[_armed];
    if (moved == null) return;
    _armed = moved;
    notifyListeners();
  }
}
