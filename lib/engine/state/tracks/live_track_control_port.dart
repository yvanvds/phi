import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/launch_quantisation.dart';
import '../../bridge/track_control_port.dart';
import 'live_tracks.dart';

/// Lets live code play [LiveTracks]. Nothing here changes the project.
class LiveTrackControlPort implements TrackControlPort {
  const LiveTrackControlPort(this._tracks, {this._onVolumeArrived});

  final LiveTracks _tracks;

  /// Hears where a fader is after code moved it.
  final void Function(EntityAddress track, double volume)? _onVolumeArrived;

  @override
  String? play(
    EntityAddress track,
    EntityAddress clip, {
    int? transpose,
    LaunchQuantisation? quantisation,
  }) => _onTrack(
    track,
    () =>
        _tracks.players.playClip(
          track,
          clip,
          transpose: transpose,
          quantisation: quantisation,
        )
        ? null
        : '$clip cannot play there',
  );

  @override
  String? launch(
    EntityAddress track,
    int slot, {
    LaunchQuantisation? quantisation,
  }) => _onTrack(track, () {
    final slots = _tracks.players.at(track)!.track.slots;
    final found = slot < 1 || slot > slots.length ? null : slots[slot - 1];
    if (found == null) return 'slot $slot holds no clip';
    final skipped = _tracks.players.launch([
      SlotLocation(track, found.id),
    ], quantisation: quantisation);
    return skipped.isEmpty ? null : '${found.clip} cannot play there';
  });

  @override
  String? stop(EntityAddress target, {LaunchQuantisation? quantisation}) {
    if (_tracks.stripAt(target) == null) return 'there is no $target';
    _tracks.players.stop(target, quantisation: quantisation);
    return null;
  }

  @override
  void stopAll() => _tracks.players.stopAll();

  @override
  String? note(
    EntityAddress track, {
    required int pitch,
    required int velocity,
  }) => _onTrack(track, () {
    _tracks.playNote(track, pitch: pitch, velocity: velocity / 127);
    return null;
  });

  @override
  String? off(EntityAddress track, {int? pitch}) => _onTrack(track, () {
    _tracks.releaseNote(track, pitch: pitch);
    return null;
  });

  @override
  String? setDeviceParam(
    EntityAddress track,
    String device,
    String param,
    double value,
  ) => _tracks.setLiveDeviceParam(track, device, param, value)
      ? null
      : 'there is no such parameter';

  @override
  void volumeArrived(EntityAddress track, double volume) {
    _tracks.volumeArrived(track, volume);
    if (_tracks.stripAt(track) case final strip?) {
      _onVolumeArrived?.call(track, strip.volume);
    }
  }

  String? _onTrack(EntityAddress track, String? Function() command) =>
      _tracks.players.at(track) == null ? 'there is no $track' : command();
}
