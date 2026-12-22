import 'package:flutter/services.dart';
import 'package:yse/yse.dart';

import '../../domain/code/phi_library_script.dart';
import 'code_evaluator.dart';
import 'library_code_evaluator.dart';
import 'live_code_library.dart';
import 'no_op_code_evaluator.dart';
import 'no_op_live_code_library.dart';
import 'real_code_evaluator.dart';

/// Builds the production [CodeEvaluator] for the Code surface (design
/// `docs/design/live-coding.md` §5, issue #232): a [RealCodeEvaluator] over the
/// engine's embedded CPython when the library was built with Python
/// (`LiveCoding.enabled`), and the [NoOpCodeEvaluator] otherwise — so the
/// surface still ships and stays useful on a Python-less engine build.
///
/// The real one loads the bundled `phi` library ([LibraryCodeEvaluator], issue
/// #718), once the engine is told where to ask: [liveCodeLibraryOf].
///
/// The gate lives here, in the bridge, so nothing above `lib/engine/bridge/`
/// touches `package:yse` (the engine-façade boundary): the app layer calls this
/// and stays yse-free.
///
/// [pythonEnabled] overrides the compile-time probe for tests (which cannot
/// load the native library headlessly); production leaves it null to query
/// `LiveCoding.enabled`. [python] stands in for the [RealCodeEvaluator] there.
CodeEvaluator buildCodeEvaluator({
  bool? pythonEnabled,
  CodeEvaluator? python,
}) => (pythonEnabled ?? LiveCoding.enabled)
    ? LibraryCodeEvaluator(
        python ?? RealCodeEvaluator(),
        readSource: () =>
            rootBundle.loadString(PhiLibraryScript.asset, cache: false),
      )
    : NoOpCodeEvaluator();

/// What loads the `phi` library for [evaluator]: the evaluator itself, or
/// nothing when it runs no Python.
LiveCodeLibrary liveCodeLibraryOf(CodeEvaluator evaluator) =>
    switch (evaluator) {
      final LiveCodeLibrary library => library,
      _ => const NoOpLiveCodeLibrary(),
    };
