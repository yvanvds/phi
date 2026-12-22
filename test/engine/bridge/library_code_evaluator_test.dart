import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/code/phi_library_script.dart';
import 'package:phi/engine/bridge/code_evaluator.dart';
import 'package:phi/engine/bridge/library_code_evaluator.dart';

import '../test_doubles/fake_code_evaluator.dart';

/// The library goes in before what needs it, however long reading it takes
/// (issue #718).
void main() {
  late FakeCodeEvaluator python;
  late Completer<String> source;
  late int reads;
  late LibraryCodeEvaluator evaluator;
  final library = PhiLibraryScript.load('LIBRARY');

  setUp(() {
    python = FakeCodeEvaluator();
    source = Completer<String>();
    reads = 0;
    evaluator = LibraryCodeEvaluator(
      python,
      readSource: () {
        reads++;
        return source.future;
      },
    );
  });

  tearDown(() => evaluator.dispose());

  test(
    'what comes while the library is read runs after it, in order',
    () async {
      evaluator.load();
      final first = evaluator.evaluate('first');
      final second = evaluator.evaluate('second');
      await pumpEventQueue();
      expect(python.calls, isEmpty);

      source.complete('LIBRARY');
      expect((await first).ok, isTrue);
      expect((await second).ok, isTrue);
      expect(python.calls, [library, 'first', 'second']);

      unawaited(evaluator.evaluate('third'));
      expect(python.calls.last, 'third', reason: 'no longer waits');
    },
  );

  test('a later load puts the library in at once, read once', () async {
    evaluator.load();
    source.complete('LIBRARY');
    await pumpEventQueue();

    evaluator.load();
    unawaited(evaluator.evaluate('after'));

    expect(python.calls, [library, library, 'after']);
    expect(reads, 1);
  });

  test('a restart while the library is read drops what waited', () async {
    evaluator.load();
    final old = evaluator.evaluate('for the old interpreter');
    evaluator.load();
    unawaited(evaluator.evaluate('for the new one'));
    source.complete('LIBRARY');

    expect((await old).ok, isFalse);
    await pumpEventQueue();
    expect(python.calls, [library, 'for the new one']);
    expect(reads, 1);
  });

  test(
    'a library that cannot be read says so, and the rest still runs',
    () async {
      evaluator.load();
      final block = evaluator.evaluate('print(1)');
      source.completeError(StateError('gone'));

      expect((await block).ok, isTrue);
      expect(python.calls, [
        PhiLibraryScript.unavailable('Bad state: gone'),
        'print(1)',
      ]);
    },
  );

  test('events are those of Python', () async {
    final heard = <EvalEvent>[];
    evaluator.events.listen(heard.add);
    python.emit(const EvalStderr('boom'));
    await pumpEventQueue();
    expect(heard, hasLength(1));
  });

  test('disposed while the library is read, nothing runs any more', () async {
    evaluator.load();
    final block = evaluator.evaluate('late');
    await evaluator.dispose();
    source.complete('LIBRARY');

    expect((await block).ok, isFalse);
    await pumpEventQueue();
    expect(python.calls, isEmpty);
  });
}
