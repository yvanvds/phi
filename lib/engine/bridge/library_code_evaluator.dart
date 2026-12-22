import 'dart:async';

import '../../domain/code/phi_library_script.dart';
import 'code_evaluator.dart';
import 'live_code_library.dart';

typedef _Waiting = ({String source, Completer<EvalOutcome> outcome});

/// A [CodeEvaluator] that loads the `phi` library into [_inner] before anything
/// that needs it (issue #718).
///
/// Reading the library takes a moment, and the engine does not wait for it. What
/// is evaluated between [load] and then is kept, and runs after the library in
/// the order it came.
///
/// A library that cannot be read is an error on [events], once.
class LibraryCodeEvaluator implements CodeEvaluator, LiveCodeLibrary {
  /// Owns [_inner]. [_readSource] is called once, on the first [load].
  LibraryCodeEvaluator(this._inner, {required this._readSource});

  final CodeEvaluator _inner;
  final Future<String> Function() _readSource;

  /// The script that loads the library, once it is read.
  String? _script;
  bool _isReading = false;
  bool _isDisposed = false;

  /// What waits for the library, or `null` when nothing has to.
  List<_Waiting>? _waiting;

  @override
  void load() {
    if (_isDisposed) return;
    final script = _script;
    if (script != null) {
      _submit(script);
      return;
    }
    _dropWaiting('the audio engine restarted before this ran');
    _waiting = [];
    if (_isReading) return;
    _isReading = true;
    unawaited(_read());
  }

  Future<void> _read() async {
    String script;
    try {
      script = PhiLibraryScript.load(await _readSource());
    } on Object catch (error) {
      script = PhiLibraryScript.unavailable('$error');
    }
    if (_isDisposed) return;
    _script = script;
    _submit(script);
    final waiting = _waiting ?? const <_Waiting>[];
    _waiting = null;
    for (final (:source, :outcome) in waiting) {
      outcome.complete(_inner.evaluate(source));
    }
  }

  void _submit(String script) {
    // Python reports what goes wrong on [events].
    unawaited(
      _inner
          .evaluate(script)
          .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
    );
  }

  @override
  Future<EvalOutcome> evaluate(String source) {
    final waiting = _waiting;
    if (waiting == null) return _inner.evaluate(source);
    final outcome = Completer<EvalOutcome>();
    waiting.add((source: source, outcome: outcome));
    return outcome.future;
  }

  void _dropWaiting(String reason) {
    for (final (source: _, :outcome) in _waiting ?? const <_Waiting>[]) {
      outcome.complete(EvalOutcome.failed(reason));
    }
    _waiting = null;
  }

  @override
  Stream<EvalEvent> get events => _inner.events;

  @override
  Future<void> dispose() {
    _isDisposed = true;
    _dropWaiting('the evaluator is gone');
    return _inner.dispose();
  }
}
