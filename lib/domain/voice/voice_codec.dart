import '../project/store/entity_payload_codec.dart';
import 'voice_definition.dart';

/// The per-kind [EntityPayloadCodec] for `voice.` entities (design
/// `docs/design/project-registry.md` §5 — the migration seam;
/// `docs/design/racks-and-voices.md` §3).
///
/// [decode] returns the typed [VoiceDefinition], not a JSON map, so the registry
/// can rewrite the synth and the bus a voice points at: when one of them is renamed
/// or moved, also after a load and while a crash recovery replays the journal
/// (issue #743). [encode] also takes the map form.
class VoiceCodec implements EntityPayloadCodec {
  /// A `const` codec — it holds no state.
  const VoiceCodec();

  /// Schema v1 — the voice entity's first appearance (issue #204).
  @override
  int get version => 1;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static VoiceDefinition? _read(Object? payload) => switch (payload) {
    null => null,
    final VoiceDefinition typed => typed,
    final Map<Object?, Object?> map => VoiceDefinition.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not a voice'),
  };
}
