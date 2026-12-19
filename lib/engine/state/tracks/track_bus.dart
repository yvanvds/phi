import 'track_send_wiring.dart';
import 'track_strip.dart';

/// One strip with the engine channel behind it.
class TrackBus {
  TrackBus(this.strip);

  final TrackStrip strip;
  final TrackSendWiring sends = TrackSendWiring();

  /// The engine channel, or `null` while there is no audio session.
  int? channelId;

  /// The channel this one runs into; `null` is master.
  int? parentId;

  /// The last volume sent to the engine, after mute and solo.
  double? pushedVolume;

  /// Forgets the engine side, after its channel was destroyed.
  void detach() {
    channelId = null;
    parentId = null;
    pushedVolume = null;
    sends.reset();
  }
}
