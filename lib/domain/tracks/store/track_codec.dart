import '../../project/store/entity_payload_codec.dart';
import '../track_payload.dart';

/// The [EntityPayloadCodec] of the `track.` kind: every track, return and group.
///
/// [decode] returns the typed [TrackPayload], not a JSON map, so the registry can
/// rewrite the addresses inside it. [encode] also takes the map form.
class TrackCodec implements EntityPayloadCodec {
  const TrackCodec();

  @override
  int get version => 1;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static TrackPayload? _read(Object? payload) => switch (payload) {
    null => null,
    final TrackPayload typed => typed,
    final Map<Object?, Object?> map => TrackPayload.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not a track payload'),
  };
}
