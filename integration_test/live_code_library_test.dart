import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/code/phi_library_script.dart';
import 'package:phi/domain/project/app_settings/audio_settings.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/code_evaluator.dart';
import 'package:phi/engine/bridge/code_evaluator_factory.dart';
import 'package:phi/engine/bridge/registry_mirror_factory.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/code/code_editor_view.dart';
import 'package:phi/surfaces/code/code_error_strip.dart';
import 'package:re_editor/re_editor.dart';

import '../test/engine/test_doubles/fake_code_evaluator.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// The real app bundles the `phi` library and hands it to Python before the first
/// sync, at boot and after an audio session restart (issue #718). The bundled
/// engine has no Python, so a [FakeCodeEvaluator] hears what it would run.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the library goes in first, and a failure shows in Code', (
    tester,
  ) async {
    final gateway = FakeYseGateway();
    final python = FakeCodeEvaluator();
    final evaluator = buildCodeEvaluator(pythonEnabled: true, python: python);
    final engine = PhiEngine(
      gateway,
      registryMirror: buildRegistryMirror(evaluator, pythonEnabled: true),
      liveCodeLibrary: liveCodeLibraryOf(evaluator),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();

    void expectLibraryFirst() {
      final library = python.calls.first;
      expect(library, startsWith('exec('));
      expect(library, contains('def _sync_replace(addresses)'));
      expect(python.calls[1], startsWith('phi._sync_replace('));
      expect(python.calls.where((call) => call == library), hasLength(1));
    }

    await tester.pumpWidget(
      PhiApp(engine: engine, session: session, codeEvaluator: evaluator),
    );
    await tester.pumpAndSettle();
    expectLibraryFirst();

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RailButton && w.label == SurfaceId.code.label,
      ),
    );
    await tester.pumpAndSettle();
    Actions.invoke(
      tester.element(find.byType(CodeEditor)),
      const EvaluateBlockIntent(),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CodeErrorStrip), findsNothing);

    python.calls.clear();
    await engine.switchAudioDevice(const AudioSettings(sampleRate: 96000));
    await tester.pumpAndSettle();
    expectLibraryFirst();

    // What Python answers when that fails: `phi_library_script_test.dart`.
    const failure =
        'Traceback (most recent call last):\n'
        '  File "<script>", line 1, in <module>\n'
        '  File "<phi boot>", line 83, in <module>\n'
        '  File "<phi boot>", line 80, in load_phi\n'
        "PhiLibraryError: Phi's live-code library did not load";
    expect(PhiLibraryScript.isLoadError(failure), isTrue);
    python.emit(const EvalStderr(failure));
    await tester.pumpAndSettle();
    expect(find.byType(CodeErrorStrip), findsOneWidget);
    expect(find.textContaining('library did not load'), findsOneWidget);
    expect(find.text('error · line 1'), findsNothing);

    session.dispose();
    await engine.dispose();
    await evaluator.dispose();
    await gateway.dispose();
  });
}
