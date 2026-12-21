import '../../domain/project/entity_address.dart';
import '../../domain/tracks/launch_quantisation.dart';

/// The tracks as live code sees them: the receiving end of the `track` namespace
/// (design `docs/design/tracks.md` §10).
///
/// The `ControlPlaneDispatcher` decodes a script's message and calls this. Each
/// command returns why it did nothing, or `null` when all is well. The `phi`
/// library has already refused names that are not in the project, so this only
/// happens when the project changed in between.
abstract interface class TrackControlPort {
  /// Plays [clip] on [track], whether it has a slot there or not.
  String? play(
    EntityAddress track,
    EntityAddress clip, {
    int? transpose,
    LaunchQuantisation? quantisation,
  });

  /// Launches the clip in row [slot] of [track]. The first row is 1.
  String? launch(
    EntityAddress track,
    int slot, {
    LaunchQuantisation? quantisation,
  });

  /// Stops a track, or every track in a group.
  String? stop(EntityAddress target, {LaunchQuantisation? quantisation});

  /// Stops every track at once.
  void stopAll();

  /// Plays a note through the track's devices until [off]. [pitch] and [velocity]
  /// are `0..127`.
  String? note(
    EntityAddress track, {
    required int pitch,
    required int velocity,
  });

  /// Releases [pitch], or all notes from [note].
  String? off(EntityAddress track, {int? pitch});

  /// Sets a parameter of a device without changing the project.
  String? setDeviceParam(
    EntityAddress track,
    String device,
    String param,
    double value,
  );

  /// A script has set the volume of the engine channel of [track]; the fader
  /// follows.
  void volumeArrived(EntityAddress track, double volume);
}
