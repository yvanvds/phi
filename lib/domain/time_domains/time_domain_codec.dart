import '../project/store/entity_payload_codec.dart';
import 'time_domain.dart';

/// The per-kind [EntityPayloadCodec] for `domain.` entities (design
/// `docs/design/project-registry.md` §5) — the migration of `TimeDomainRegistry`
/// into the registry's `domain.` namespace (review decision §12.1: a time domain
/// is "nearly a registry namespace already").
///
/// The name is stored in the payload alongside the [TimeDomain.tempo] and
/// [TimeDomain.beatsPerBar] so [decode] rebuilds a complete value type without
/// needing the entity address (the display name may differ from the slugged
/// address). [encode] also takes the map form. Stamped at schema [version] `1`: the metre (issue #681) is an
/// optional key, and a payload without a usable one reads as 4 beats per bar.
class TimeDomainCodec implements EntityPayloadCodec {
  /// A `const` codec — it holds no state.
  const TimeDomainCodec();

  @override
  int get version => 1;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static TimeDomain? _read(Object? payload) => switch (payload) {
    null => null,
    final TimeDomain typed => typed,
    final Map<Object?, Object?> map => TimeDomain.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not a time domain'),
  };
}
