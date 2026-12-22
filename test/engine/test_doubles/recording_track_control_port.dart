import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/engine/bridge/track_control_port.dart';

/// A [TrackControlPort] that writes down what it is asked.
class RecordingTrackControlPort implements TrackControlPort {
  final List<String> calls = [];

  /// What every command answers.
  String? problem;

  String? _record(String call) {
    calls.add(call);
    return problem;
  }

  @override
  String? play(
    EntityAddress track,
    EntityAddress clip, {
    int? transpose,
    LaunchQuantisation? quantisation,
  }) => _record('play $track $clip $transpose ${quantisation?.name}');

  @override
  String? launch(
    EntityAddress track,
    int slot, {
    LaunchQuantisation? quantisation,
  }) => _record('launch $track $slot ${quantisation?.name}');

  @override
  String? stop(EntityAddress target, {LaunchQuantisation? quantisation}) =>
      _record('stop $target ${quantisation?.name}');

  @override
  void stopAll() => _record('stopAll');

  @override
  String? note(
    EntityAddress track, {
    required int pitch,
    required int velocity,
  }) => _record('note $track $pitch $velocity');

  @override
  String? off(EntityAddress track, {int? pitch}) =>
      _record('off $track $pitch');

  @override
  String? setDeviceParam(
    EntityAddress track,
    String device,
    String param,
    double value,
  ) => _record('set $track $device $param $value');

  @override
  void volumeArrived(EntityAddress track, double volume) =>
      _record('volume $track $volume');
}
