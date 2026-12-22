import '../project/store/entity_payload_codec.dart';
import 'patch_payload.dart';

/// The per-kind [EntityPayloadCodec] for `patch.` entities (design
/// `docs/design/project-registry.md` §5 — the migration seam;
/// `docs/design/patcher.md` §3).
///
/// [decode] returns the typed [PatchPayload], not a JSON map, so the registry can
/// rewrite the abstractions named inside it: after a load, and while a crash
/// recovery replays the journal (issue #725). [encode] also takes the map form.
class PatchCodec implements EntityPayloadCodec {
  /// A `const` codec — it holds no state.
  const PatchCodec();

  /// Schema v1 — the patch entity's first appearance (issue #218).
  @override
  int get version => 1;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static PatchPayload? _read(Object? payload) => switch (payload) {
    null => null,
    final PatchPayload typed => typed,
    final Map<Object?, Object?> map => PatchPayload.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not a patch'),
  };
}
