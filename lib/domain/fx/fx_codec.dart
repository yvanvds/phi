import '../project/store/entity_payload_codec.dart';
import 'fx_definition.dart';

/// The per-kind [EntityPayloadCodec] for `fx.` entities (design
/// `docs/design/project-registry.md` §5 — the migration seam;
/// `docs/design/racks-and-voices.md` §5).
///
/// [decode] returns the typed [FxDefinition], not a JSON map, so the registry can
/// rewrite the patch a patcher insert wraps: when that patch is renamed or moved,
/// also after a load and while a crash recovery replays the journal (issue #734).
/// [encode] also takes the map form.
class FxCodec implements EntityPayloadCodec {
  /// A `const` codec — it holds no state.
  const FxCodec();

  /// Schema v1 — the fx entity's first appearance (issue #204).
  @override
  int get version => 1;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static FxDefinition? _read(Object? payload) => switch (payload) {
    null => null,
    final FxDefinition typed => typed,
    final Map<Object?, Object?> map => FxDefinition.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not an effect'),
  };
}
