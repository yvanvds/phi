import 'package:flutter/foundation.dart';

import '../domain/session/session_state.dart';
import '../domain/tracks/edit/slot_location.dart';
import '../engine/state/tracks/track_players.dart';

/// Play and Stop, as the toolbar and the command palette offer them (design
/// `docs/design/tracks.md` §6).
///
/// They drive the tracks, and the session's transport for the old clips until
/// #697 removes those.
class ShellTransport {
  ShellTransport({
    required this._session,
    required this._players,
    required this._selectedSlot,
  }) : changes = Listenable.merge([_session.transport, _players.isPlaying]);

  final SessionState _session;
  final TrackPlayers _players;
  final SlotLocation? Function() _selectedSlot;

  /// Notifies when [isPlaying] may have changed.
  final Listenable changes;

  bool get isPlaying => _session.isPlaying || _players.isPlaying.value;

  /// Launches what the tracks played at the last [stop], or else the selected
  /// slot.
  void play() {
    _session.play();
    _players.play(selected: _selectedSlot());
  }

  /// Stops everything now.
  void stop() {
    _session.stop();
    _players.stopAll();
  }
}
