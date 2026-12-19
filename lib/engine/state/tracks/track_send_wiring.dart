import '../../../domain/tracks/track_send.dart';
import '../../bridge/yse_gateway.dart';

/// The sends of one strip as the engine has them, so a sync touches only the
/// slots that changed.
///
/// Wiring takes two passes over all strips: [clearStale] on each, then [wire] on
/// each. The engine refuses a send that closes a loop between returns, so an old
/// one has to go before its reverse can be made.
class TrackSendWiring {
  final Map<int, ({int returnId, double level, bool preFader})> _wired = {};

  /// Detaches the slots whose target changed. [returnIds] holds the channel each
  /// slot must reach, `null` for none.
  void clearStale(YseGateway gateway, int channelId, List<int?> returnIds) {
    for (final slot in _wired.keys.toList()) {
      final wanted = slot < returnIds.length ? returnIds[slot] : null;
      if (_wired[slot]!.returnId == wanted) continue;
      gateway.clearSend(channelId, slot);
      _wired.remove(slot);
    }
  }

  /// Connects the new slots and updates the others. A level change on its own is
  /// ramped.
  void wire(
    YseGateway gateway,
    int channelId,
    List<TrackSend> sends,
    List<int?> returnIds,
  ) {
    for (final (slot, send) in sends.indexed) {
      final returnId = returnIds[slot];
      if (returnId == null) continue;
      final wired = _wired[slot];
      final wanted = (
        returnId: returnId,
        level: send.level,
        preFader: send.preFader,
      );
      if (wired == wanted) continue;
      if (wired == null || wired.preFader != send.preFader) {
        gateway.setSend(channelId, slot, returnId, send.level, send.preFader);
      } else {
        gateway.setSendLevel(channelId, slot, send.level);
      }
      _wired[slot] = wanted;
    }
  }

  /// Sets the level of one slot. Does nothing when the slot is not connected.
  void setLevel(YseGateway gateway, int channelId, int slot, double level) {
    final wired = _wired[slot];
    if (wired == null || wired.level == level) return;
    gateway.setSendLevel(channelId, slot, level);
    _wired[slot] = (
      returnId: wired.returnId,
      level: level,
      preFader: wired.preFader,
    );
  }

  /// Forgets everything, when the channel itself is gone.
  void reset() => _wired.clear();
}
