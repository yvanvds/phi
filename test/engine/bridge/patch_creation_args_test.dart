import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/bridge/patch_creation_args.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';

/// The gate the inline object box runs before anything is created (issue #358):
/// a typed argument string checked against the type's documented
/// [PatchParamDescriptor]s, and resolved into the exact string to mint with.
///
/// Both halves matter for real reasons. The engine *crashes* when an object that
/// declares no parameters is handed any, and a value outside a documented range
/// silently misconfigures the object — so a refusal has to happen before the
/// native call, not after. And a name typed with no arguments still has to
/// arrive configured, which is what the positional default fill is for.
void main() {
  PatchParamDescriptor param(
    String name, {
    String defaultValue = '',
    String range = '',
    bool takesRest = false,
  }) => PatchParamDescriptor(
    name: name,
    doc: '',
    defaultValue: defaultValue,
    range: range,
    takesRest: takesRest,
  );

  PatchObjectDescriptor desc(String type, List<PatchParamDescriptor> params) =>
      PatchObjectDescriptor(
        type: type,
        description: '',
        category: PatchObjectCategory.generic,
        isDsp: false,
        inlets: const [],
        outlets: const [],
        params: params,
      );

  final sine = desc('~sine', [
    param('frequency', defaultValue: '440', range: '0..20000'),
  ]);

  group('resolution', () {
    test('no typed arguments fall back to the documented defaults', () {
      final checked = PatchCreationArgs.check(sine, '');
      expect(checked.isValid, isTrue);
      expect(checked.args, '440');
    });

    test('a typed argument replaces its slot', () {
      expect(PatchCreationArgs.check(sine, '220').args, '220');
    });

    test('a short argument list keeps later slots at their defaults', () {
      final filter = desc('~lowpass', [
        param('cutoff', defaultValue: '1000', range: '0..20000'),
        param('q', defaultValue: '0.7', range: '0..10'),
      ]);
      // Positional: typing only the cutoff must not shift `q` into its slot.
      expect(PatchCreationArgs.check(filter, '400').args, '400 0.7');
    });

    test('runs of whitespace between arguments collapse', () {
      final filter = desc('~lowpass', [
        param('cutoff', defaultValue: '1000'),
        param('q', defaultValue: '0.7'),
      ]);
      expect(PatchCreationArgs.check(filter, '  400    2 ').args, '400 2');
    });

    test('a parameterless type resolves to the empty string', () {
      // `.slider` registers no parameters and crashes if handed any — it must
      // be created with nothing at all.
      final checked = PatchCreationArgs.check(desc('.slider', const []), '');
      expect(checked.isValid, isTrue);
      expect(checked.args, isEmpty);
    });
  });

  group('refusal', () {
    test('a parameterless type refuses any argument', () {
      final checked = PatchCreationArgs.check(desc('.slider', const []), '5');
      expect(checked.isValid, isFalse);
      expect(checked.problem, '.slider takes no arguments');
    });

    test('more arguments than parameters is refused', () {
      final checked = PatchCreationArgs.check(sine, '220 330');
      expect(checked.problem, '~sine takes at most 1 argument');
    });

    test('the count is pluralised', () {
      final two = desc('~lowpass', [
        param('cutoff', defaultValue: '1000'),
        param('q', defaultValue: '0.7'),
      ]);
      expect(
        PatchCreationArgs.check(two, '1 2 3').problem,
        '~lowpass takes at most 2 arguments',
      );
    });

    test('a non-number where a number is documented is refused', () {
      expect(
        PatchCreationArgs.check(sine, 'loud').problem,
        'frequency must be a number',
      );
    });

    test('a value outside the documented range is refused, either end', () {
      expect(
        PatchCreationArgs.check(sine, '-1').problem,
        'frequency must be in 0..20000',
      );
      expect(
        PatchCreationArgs.check(sine, '20001').problem,
        'frequency must be in 0..20000',
      );
    });

    test('the range bounds themselves are accepted', () {
      expect(PatchCreationArgs.check(sine, '0').isValid, isTrue);
      expect(PatchCreationArgs.check(sine, '20000').isValid, isTrue);
    });
  });

  group('what the metadata does not document is not invented', () {
    test('a parameter with a non-numeric default takes any word', () {
      final send = desc('.s', [param('name', defaultValue: 'bus')]);
      final checked = PatchCreationArgs.check(send, 'bells');
      expect(checked.isValid, isTrue);
      expect(checked.args, 'bells');
    });

    test('an undocumented default and range constrain nothing', () {
      final free = desc('.thing', [param('what')]);
      expect(PatchCreationArgs.check(free, 'anything').isValid, isTrue);
    });

    test('a prose range is not read as bounds', () {
      final note = desc('.note', [
        param('pitch', defaultValue: '60', range: 'midi note'),
      ]);
      // Still numeric (the default says so), but nothing to bound it by.
      expect(PatchCreationArgs.check(note, '9999').isValid, isTrue);
      expect(PatchCreationArgs.check(note, 'c4').problem, isNotNull);
    });

    test('a numeric range alone makes the parameter numeric', () {
      final gain = desc('.gain', [param('level', range: '0..1')]);
      expect(PatchCreationArgs.check(gain, 'loud').problem, isNotNull);
      expect(PatchCreationArgs.check(gain, '0.5').isValid, isTrue);
    });

    test('a negative range bound parses', () {
      final pan = desc('.pan', [
        param('pos', defaultValue: '0', range: '-1..1'),
      ]);
      expect(PatchCreationArgs.check(pan, '-1').isValid, isTrue);
      expect(PatchCreationArgs.check(pan, '-1.5').problem, isNotNull);
    });
  });

  group('the note is free text, never positional arguments (issue #436)', () {
    // Mirrors the engine's own `.text` metadata: one `text` parameter, no
    // default, a prose range.
    final note = desc('.text', [param('text', range: 'any string')]);

    test('every word after the first survives', () {
      final checked = PatchCreationArgs.check(note, 'warm pad from here');
      expect(checked.isValid, isTrue);
      expect(checked.args, 'warm pad from here');
    });

    test('interior whitespace runs are kept, not collapsed', () {
      expect(PatchCreationArgs.check(note, 'a   b').args, 'a   b');
    });

    test('outer whitespace is trimmed and empty content stays empty', () {
      expect(
        PatchCreationArgs.check(note, '  spaced out  ').args,
        'spaced out',
      );
      expect(PatchCreationArgs.check(note, '').args, isEmpty);
      expect(PatchCreationArgs.check(note, '').isValid, isTrue);
    });

    test('only the note gets the pass-through', () {
      // `.s bus extra` still refuses: for a functional object the engine reads
      // just the first token, and waving the rest through would show content
      // the object does not hold.
      final send = desc('.s', [param('name', defaultValue: 'bus')]);
      expect(PatchCreationArgs.check(send, 'bells extra').problem, isNotNull);
    });
  });

  group('a last parameter that takes the rest of the line (issue #633)', () {
    // Mirrors the engine's own metadata for these types: one parameter that
    // stands for every remaining word, marked by the bridge.
    final pack = desc('.pack', [
      param(
        'elements',
        defaultValue: '0 0',
        range:
            'one argument per inlet, 1-256; int / float / symbol by spelling',
        takesRest: true,
      ),
    ]);
    final unpack = desc('.unpack', [
      param(
        'elements',
        defaultValue: '0 0',
        range:
            'one argument per outlet, 1-256; int / float / symbol by spelling',
        takesRest: true,
      ),
    ]);
    final prepend = desc('.prepend', [
      param(
        'message',
        range: 'any message, at most 256 characters',
        takesRest: true,
      ),
    ]);

    test('.pack 0 0 0 is three elements', () {
      final checked = PatchCreationArgs.check(pack, '0 0 0');
      expect(checked.isValid, isTrue);
      expect(checked.args, '0 0 0');
    });

    test('.unpack 0. sym mixes a float and a symbol', () {
      final checked = PatchCreationArgs.check(unpack, '0. sym');
      expect(checked.isValid, isTrue);
      expect(checked.args, '0. sym');
    });

    test('.prepend note 60 is a two-word message', () {
      final checked = PatchCreationArgs.check(prepend, 'note 60');
      expect(checked.isValid, isTrue);
      expect(checked.args, 'note 60');
    });

    test('no words still falls back to the whole documented default', () {
      expect(PatchCreationArgs.check(pack, '').args, '0 0');
    });

    test('a numeric default is an example, not a type', () {
      // `.route`'s default is `0`, but its selectors are any tokens.
      final route = desc('.route', [
        param('list', defaultValue: '0', range: 'any tokens', takesRest: true),
      ]);
      final checked = PatchCreationArgs.check(route, 'foo bar 3');
      expect(checked.isValid, isTrue);
      expect(checked.args, 'foo bar 3');
    });

    test('the words before the rest stay positional and checked', () {
      // `.value <name> <initial…>`: the name is one word, the rest a list.
      final value = desc('.value', [
        param('valueName', range: 'any name'),
        param('initial', range: 'any int, float or list', takesRest: true),
      ]);
      expect(PatchCreationArgs.check(value, 'v 0 0').args, 'v 0 0');
      final filter = desc('~thing', [
        param('cutoff', defaultValue: '1000', range: '0..20000'),
        param('more', takesRest: true),
      ]);
      expect(
        PatchCreationArgs.check(filter, 'loud x y').problem,
        'cutoff must be a number',
      );
      expect(PatchCreationArgs.check(filter, '400 x y').args, '400 x y');
    });

    test('valuesOf gives the rest parameter every remaining word', () {
      expect(PatchCreationArgs.valuesOf(pack, ' 0  0. sym '), ['0 0. sym']);
      expect(PatchCreationArgs.valuesOf(sine, '220 330'), ['220', '330']);
      final note = desc('.text', [param('text', range: 'any text')]);
      expect(PatchCreationArgs.valuesOf(note, ' warm  pad '), ['warm  pad']);
      expect(PatchCreationArgs.valuesOf(note, '  '), isEmpty);
    });
  });

  group('a subpatch name is free text (issue #481)', () {
    // The engine documents no parameter for `patcher`, but keeps the string.
    final box = desc('patcher', []);

    test('a name, even of several words, passes through', () {
      final checked = PatchCreationArgs.check(box, ' gain stage ');
      expect(checked.isValid, isTrue);
      expect(checked.args, 'gain stage');
    });

    test('no name is an unnamed subpatch', () {
      expect(PatchCreationArgs.check(box, '').args, isEmpty);
    });
  });
}
