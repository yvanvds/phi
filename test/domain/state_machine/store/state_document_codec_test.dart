import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_document_codec.dart';
import 'package:phi/domain/state_machine/store/state_transition_spec.dart';

void main() {
  const codec = StateDocumentCodec();

  StateDocument document() => StateDocument(
    position: const Offset(160, 160),
    transitions: [StateTransitionSpec(to: EntityAddress.parse('state.verse'))],
  );

  test('writes schema version 1', () {
    expect(codec.version, 1);
  });

  test('encode takes a document and its map form', () {
    final fromDocument = codec.encode(document());
    final fromMap = codec.encode(document().toJson());
    expect(fromDocument, document().toJson());
    expect(fromMap, document().toJson());
  });

  test('decode gives the typed document, so a rename can rewrite it', () {
    expect(codec.decode(document().toJson(), 1), document());
  });

  test('null payloads pass through', () {
    expect(codec.encode(null), isNull);
    expect(codec.decode(null, 1), isNull);
  });

  test('a corrupt payload fails loudly', () {
    expect(
      () => codec.decode(const {
        'transitions': [
          {'to': 'nope'},
        ],
      }, 1),
      throwsFormatException,
    );
  });
}
