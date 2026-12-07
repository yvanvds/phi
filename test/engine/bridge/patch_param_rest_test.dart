import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/bridge/patch_param_rest.dart';

/// The wording rules that tell a parameter taking the rest of the argument
/// line from a one-word one (issue #633), on entries copied from the engine's
/// own metadata. The real-engine guard (`patch_param_rest_engine_test.dart`)
/// pins the whole catalogue; these pin each rule.
void main() {
  bool reads({
    String name = 'p',
    String defaultValue = '',
    String range = '',
    String doc = '',
  }) => PatchParamRest.reads(
    name: name,
    defaultValue: defaultValue,
    range: range,
    doc: doc,
  );

  group('takes the rest', () {
    test('a default of several words (.pack elements: 0 0)', () {
      expect(reads(defaultValue: '0 0'), isTrue);
    });

    test('a name of several words (.print name lines)', () {
      expect(reads(name: 'name lines', defaultValue: 'print'), isTrue);
    });

    test('a range that lists a sequence', () {
      for (final range in [
        'one argument per inlet, 1-256; int / float / symbol by spelling',
        'any message, at most 256 characters',
        'a cutoff, then a resonance',
        '1-256, optional outlets 1-256',
        '1 to 1024, one or more',
        '0-255 each',
        'any list of numbers and symbols',
        'words and values',
        'a number, then keywords',
        'any text',
        'any expression over \$1 and \$2',
        'any tokens',
        'key paths',
        'any statement',
        'printf-style format, at most 32 placeholders',
        'up to 15 identifiers',
        'five numbers',
        'the coefficients a0 a1 a2 b1 b2, then smooth 0 or 1',
        '[<format>] [<format>] [<clock name>]',
      ]) {
        expect(reads(range: range), isTrue, reason: range);
      }
    });

    test('a doc that says so outright', () {
      for (final doc in [
        "The starting value: the rest of the arguments, so '0 0' is a list.",
        'The message, one token per byte: a number 0-255.',
        'Optional: an audio file to load, then the size in ms.',
        'The number of values per list, optionally after the word numpoints.',
      ]) {
        expect(reads(doc: doc), isTrue, reason: doc);
      }
    });
  });

  group('one word', () {
    test('a plain number or name', () {
      for (final range in [
        'any float',
        '0-20000 Hz',
        'any identifier',
        '0 or more',
        '1 or more',
        'one atom, at most 64 characters',
        'any name, at most 63 characters',
        'any pattern',
        'any',
        '8, 16, 24 or 32',
        '0, size-16777216',
        'input | output',
      ]) {
        expect(
          reads(defaultValue: '0', range: range),
          isFalse,
          reason: range,
        );
      }
    });

    test('"then" in a doc is not enough without the comma form', () {
      expect(
        reads(
          range: 'any pattern',
          doc:
              'A malformed pattern is logged and the object then does '
              'nothing.',
        ),
        isFalse,
      );
    });
  });
}
