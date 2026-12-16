import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/log/log_level.dart';
import 'package:phi/domain/log/log_source.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_kinds.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/diagnostics/notice_center.dart';
import 'package:phi/shell/diagnostics/phi_toast.dart';
import 'package:yse/yse.dart' show Obj, System;

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// End-to-end proof that a saved patch the engine cannot restore whole is
/// **not silently changed** (issue #484): since libYSE 3.2 the engine drops a
/// saved cable that closes a signal loop when it parses the patch, and logs
/// nothing a user sees. Opening a project that holds such a patch, through
/// the real [PhiApp] on the **real** patcher engine, toasts a warning naming
/// the patch and logs it, and the patch opens with the other cables.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  final looped = EntityAddress(kind: RegistryKinds.patch, segments: ['looped']);

  // Two oscillators feeding each other: a → b, and b → a closes the loop.
  // libYSE's own dump format, as a patch saved before 3.2 holds it.
  Map<String, Object?> sine(int id, int feeds, double y) => {
    'ID': id,
    'type': Obj.dSine,
    'parms': '440',
    'gui': {'x': '40.0', 'y': '$y'},
    'outputs': {
      'output 0': {
        '0': {'Inlet': 0, 'Object': feeds},
        'Count': 1,
      },
    },
  };

  void seedWithLoop(ProjectRegistry registry) {
    seedDefaultProject(registry);
    registry.createEntity(
      looped,
      payload: PatchPayload(
        dump: {'object 0': sine(0, 1, 20), 'object 1': sine(1, 0, 140)},
      ).toJson(),
    );
  }

  testWidgets('opening a patch that loses a cable on load toasts and logs a '
      'warning', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final gateway = FakeYseGateway();
    final patcher = RealPatcherGateway();
    final engine = PhiEngine(
      gateway,
      patcherGateway: patcher,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final settings = AppSettingsController(FakeAppSettingsStore());
    final controller = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedWithLoop,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    final notices = NoticeCenter.build();

    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: controller,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/looped.phi',
        ),
        autoStartProject: true,
        noticeCenter: notices,
      ),
    );
    await tester.pumpAndSettle();

    // The patch opened, with the cable that did not close the loop.
    expect(engine.patches.isOpen(looped), isTrue);
    final id = engine.patches.instanceIdOf(looped)!;
    final graph = patcher.enumerate(id);
    expect(graph.objects, hasLength(2));
    expect(graph.connections, hasLength(1));

    // The user is told, on screen …
    expect(find.byType(PhiToast), findsOneWidget);
    expect(find.textContaining('without a cable'), findsOneWidget);
    // … and in the unified log, at warning level, naming the patch.
    final logged = notices.log.entries.where(
      (e) => e.source == LogSource.app && e.text.contains(looped.format()),
    );
    expect(logged, isNotEmpty);
    expect(logged.last.level, LogLevel.warning);
    expect(logged.last.text, contains('signal loop'));

    notices.dispose();
    controller.dispose();
    settings.dispose();
    session.dispose();
    await engine.dispose();
    await gateway.dispose();
  });
}
