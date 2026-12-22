import '../../project/store/entity_payload_codec.dart';
import 'state_document.dart';

/// The [EntityPayloadCodec] of the `state.` kind (design
/// `docs/design/project-registry.md` §5, issue #240).
///
/// [decode] returns the typed [StateDocument], not a JSON map, so the registry
/// can rewrite the addresses inside it: after a load, and while a crash
/// recovery replays the journal (issue #719). [encode] also takes the map form.
/// A corrupt payload throws a [FormatException].
class StateDocumentCodec implements EntityPayloadCodec {
  const StateDocumentCodec();

  @override
  int get version => 1;

  @override
  Object? encode(Object? payload) => _read(payload)?.toJson();

  @override
  Object? decode(Object? json, int version) => _read(json);

  static StateDocument? _read(Object? payload) => switch (payload) {
    null => null,
    final StateDocument typed => typed,
    final Map<Object?, Object?> map => StateDocument.fromJson(map.cast()),
    _ => throw ArgumentError.value(payload, 'payload', 'not a state'),
  };
}
