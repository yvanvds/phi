import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_params.dart';
import '../../../domain/tracks/devices/device_renames.dart';
import '../../../domain/tracks/edit/device_line.dart';
import '../../../domain/tracks/track_payload.dart';

/// The device parameters that live code has set and the project does not know
/// (design `docs/design/tracks.md` §10).
///
/// Like a live fader, a value holds until that same parameter changes in the
/// project. It follows its track and its device to another name.
class LiveDeviceValues {
  /// The tracks as they are in the project.
  Map<EntityAddress, TrackPayload> _saved = const {};

  final Map<EntityAddress, Map<_Param, double>> _live = {};

  /// Takes over the project's [tracks] and returns them with the live values put
  /// in. [moves] is old → new address for what was renamed or regrouped.
  List<(EntityAddress, TrackPayload)> follow(
    List<(EntityAddress, TrackPayload)> tracks,
    Map<EntityAddress, EntityAddress> moves,
  ) {
    final from = {
      for (final MapEntry(key: old, value: moved) in moves.entries) moved: old,
    };
    final kept = <EntityAddress, Map<_Param, double>>{};
    for (final (address, payload) in tracks) {
      final old = from[address] ?? address;
      if ((_live[old], _saved[old]) case (final live?, final before?)) {
        kept[address] = _stillValid(live, before, payload);
      }
    }
    _live
      ..clear()
      ..addAll(kept);
    _saved = Map.fromEntries(tracks.map((t) => MapEntry(t.$1, t.$2)));
    return [for (final (address, _) in tracks) (address, at(address)!)];
  }

  /// Sets [param] of [device] on [track] and returns the track with it, or `null`
  /// when there is no such parameter.
  TrackPayload? set(
    EntityAddress track,
    String device,
    String param,
    double value,
  ) {
    final found = _saved[track]?.deviceNamed(device);
    if (found == null || DeviceParams.named(found, param) == null) return null;
    _live.putIfAbsent(track, () => {})[(device: device, param: param)] = value;
    return at(track);
  }

  /// The track at [address] with its live values, or `null`.
  TrackPayload? at(EntityAddress address) {
    var payload = _saved[address];
    final live = _live[address];
    if (payload == null || live == null) return payload;
    for (final MapEntry(key: (:device, :param), :value) in live.entries) {
      payload = DeviceLine(payload!).replace(
        device,
        (found) => DeviceParams.named(found, param)!.withValue(value),
      );
    }
    return payload;
  }

  void clear() {
    _live.clear();
    _saved = const {};
  }

  /// The values in [live] whose parameter is the same in [after] as in [before].
  static Map<_Param, double> _stillValid(
    Map<_Param, double> live,
    TrackPayload before,
    TrackPayload after,
  ) {
    if (identical(before, after)) return live;
    final renames = DeviceRenames.between(before, after);
    final kept = <_Param, double>{};
    for (final MapEntry(key: (:device, :param), :value) in live.entries) {
      final name = renames[device] ?? device;
      final old = before.deviceNamed(device)!;
      final now = after.deviceNamed(name);
      if (now == null || now.kindName != old.kindName) continue;
      final saved = DeviceParams.named(now, param)?.value;
      if (saved == DeviceParams.named(old, param)!.value) {
        kept[(device: name, param: param)] = value;
      }
    }
    return kept;
  }
}

typedef _Param = ({String device, String param});
