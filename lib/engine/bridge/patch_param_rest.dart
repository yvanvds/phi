/// Whether an object type's **last** documented creation parameter takes the
/// rest of the argument line rather than one word (issue #633).
///
/// The engine documents some parameters as one entry that stands for several
/// words: `.pack`'s `elements` is "one argument per inlet", `.prepend`'s
/// `message` is "the whole argument string", `~lores`'s `cutoff` is "a cutoff,
/// then a resonance". Internally such an object registers a list parameter
/// that absorbs every remaining word, but the metadata the engine hands out
/// (`name`, `doc`, `defaultValue`, `range`) carries no flag that says so. Until
/// it does (yvanvds/yse-soundengine#1372), the documented wording is the only
/// signal, and the engine writes it consistently:
///
/// - a **name** or **default** of several words (`name lines`, `0 0`);
/// - a **range** that describes a sequence (`a, then b`, `optional …`,
///   `one or more`, `per`, `each`, a list, words, keywords, text, a message,
///   an expression, tokens, key paths, a statement, a format, identifiers,
///   numbers, coefficients, or a `[<…>]` grammar);
/// - a **doc** that says so outright ("the rest of the arguments", "one
///   argument per", "one token per", "the whole argument string", ", then
///   the …", "optionally").
///
/// The real-engine guard (`patch_param_rest_engine_test.dart`) pins the exact
/// set of types this classifies, so a catalogue change that the wording rules
/// read differently fails a test instead of silently refusing (or admitting)
/// arguments.
abstract final class PatchParamRest {
  /// Whether a parameter documented as [name] / [defaultValue] / [range] /
  /// [doc] takes every remaining word. Only meaningful for an object's last
  /// parameter: the engine gives the remainder to the last one only.
  static bool reads({
    required String name,
    required String defaultValue,
    required String range,
    required String doc,
  }) =>
      _severalWords.hasMatch(name.trim()) ||
      _severalWords.hasMatch(defaultValue.trim()) ||
      _sequenceRange.hasMatch(range) ||
      _sequenceDoc.hasMatch(doc);

  static final _severalWords = RegExp(r'\s');

  static final _sequenceRange = RegExp(
    r'\bthen\b|optional|\bone or more\b|\bper\b|\beach\b|\blist\b|\bwords\b|'
    r'\bkeywords\b|\btext\b|\bmessage\b|\bexpression\b|\btokens\b|\bpaths\b|'
    r'\bstatement\b|\bformat\b|\bidentifiers\b|\bnumbers\b|\bcoefficients\b|\[',
    caseSensitive: false,
  );

  static final _sequenceDoc = RegExp(
    r'rest of the arguments|one argument per|one token per|'
    r'whole argument string|, then the\b|\boptionally\b',
    caseSensitive: false,
  );
}
