import 'package:flutter/foundation.dart';

import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/return_track.dart';
import '../../../domain/tracks/track_group.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_send.dart';

/// The live mixer strip of a track, group or return: what the project says
/// ([payload]), and the levels as they sound now.
///
/// [volume], [muted] and the levels in [sends] can differ from the project:
/// during a drag, or after live code or a state set them. Such a value holds
/// until that same setting changes in the project, so an unrelated edit leaves it
/// alone.
///
/// One object per strip, for as long as the track exists: a rename, a move to
/// another group and an audio restart all keep it. It notifies when anything
/// but the meter changes; [peak] has its own listeners.
///
/// Widgets only read it. `LiveTracks` is the only caller of the `apply` methods.
class TrackStrip extends ChangeNotifier {
  TrackStrip(this._address, this._payload)
    : _volume = _payload.volume,
      _muted = _payload.muted,
      _sends = _payload.sends;

  EntityAddress _address;
  TrackPayload _payload;
  double _volume;
  bool _muted;
  List<TrackSend> _sends;
  final ValueNotifier<double> _peak = ValueNotifier(0);

  /// Where the track is now. Use it for commands and for `LiveTracks`.
  EntityAddress get address => _address;

  String get name => _address.name;

  /// The stored track: colour, domain, devices, and the saved levels.
  TrackPayload get payload => _payload;

  bool get isReturn => _payload is ReturnTrack;
  bool get isGroup => _payload is TrackGroup;

  /// Whether it is muted as it stands now.
  bool get muted => _muted;

  /// Always `false` on a return.
  bool get soloed => _payload.soloed;

  /// The fader as it stands now, before mute and solo.
  double get volume => _volume;

  /// The sends in slot order, with their levels as they stand now.
  List<TrackSend> get sends => _sends;

  /// The level after the fader, linear: `0` is silence, above `1` clips.
  ValueListenable<double> get peak => _peak;

  void applyAddress(EntityAddress address) {
    if (address == _address) return;
    _address = address;
    notifyListeners();
  }

  /// Takes over [payload]. A level or mute that did not change in the project keeps its
  /// live value.
  void applyPayload(TrackPayload payload) {
    final previous = _payload;
    if (payload == previous) return;
    _payload = payload;
    if (payload.volume != previous.volume) _volume = payload.volume;
    if (payload.muted != previous.muted) _muted = payload.muted;
    _sends = List.unmodifiable([
      for (final (slot, send) in payload.sends.indexed)
        slot < previous.sends.length && send == previous.sends[slot]
            ? _sends[slot]
            : send,
    ]);
    notifyListeners();
  }

  void applyVolume(double volume) {
    if (volume == _volume) return;
    _volume = volume;
    notifyListeners();
  }

  void applyMuted(bool muted) {
    if (muted == _muted) return;
    _muted = muted;
    notifyListeners();
  }

  void applySendLevel(int slot, double level) {
    if (level == _sends[slot].level) return;
    _sends = List.unmodifiable([
      ..._sends.take(slot),
      _sends[slot].copyWith(level: level),
      ..._sends.skip(slot + 1),
    ]);
    notifyListeners();
  }

  void applyPeak(double peak) {
    // Ignore jitter, or the meter repaints every tick of a steady sound.
    if (peak != 0 && (peak - _peak.value).abs() < 0.001) return;
    _peak.value = peak;
  }

  @override
  void dispose() {
    _peak.dispose();
    super.dispose();
  }
}
