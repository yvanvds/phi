import '../project/store/entity_payload_codec.dart';
import 'mix_strip.dart';

/// The per-kind [EntityPayloadCodec] for `mix.` entities and group buses (design
/// `docs/design/project-registry.md` §5 — the migration seam).
///
/// [decode] returns the typed [MixStrip], not a JSON map, so the registry can
/// rewrite the sends and inserts in it: when a return or an effect is renamed or
/// moved, also after a load and while a crash recovery replays the journal (issue
/// #743). [encode] also takes the map form.
///
/// Schema history:
/// - **v1** (#124): identity only (`name` + `voice`).
/// - **v2** (#136): added live mix state (`volume` + `muted` + `soloed`).
/// - **v3** (#166): added `return` + `sends`, and **dropped `name`** (the
///   one-name re-alignment, design §10 decision 1). A `name` key in an older
///   payload is simply no longer read — no migration, per that decision.
/// - **v4** (#204): added `inserts` — the ordered list of `fx.` addresses placed
///   on the bus (racks design §5). Additive: an older payload lacks it and
///   [MixStrip.fromJson] defaults it to an empty chain, so it loads forward
///   unchanged.
class MixStripCodec implements EntityPayloadCodec {
  /// A `const` codec — it holds no state.
  const MixStripCodec();

  /// Schema v4 (issue #204): the payload carries `inserts` alongside `return` +
  /// `sends`. Older versions decode forward via defaulted keys.
  @override
  int get version => 4;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static MixStrip? _read(Object? payload) => switch (payload) {
    null => null,
    final MixStrip typed => typed,
    final Map<Object?, Object?> map => MixStrip.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not a mix strip'),
  };
}
