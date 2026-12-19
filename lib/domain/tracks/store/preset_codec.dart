import '../../project/store/entity_payload_codec.dart';
import '../device_preset.dart';

/// The [EntityPayloadCodec] of the `preset.` kind: every device preset.
///
/// [decode] returns the typed [DevicePreset], not a JSON map, so the registry can
/// rewrite the addresses inside it. [encode] also takes the map form.
class PresetCodec implements EntityPayloadCodec {
  const PresetCodec();

  @override
  int get version => 1;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static DevicePreset? _read(Object? payload) => switch (payload) {
    null => null,
    final DevicePreset typed => typed,
    final Map<Object?, Object?> map => DevicePreset.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not a preset payload'),
  };
}
