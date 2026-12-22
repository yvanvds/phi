import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/shell/project/project_menu.dart';
import 'package:phi/surfaces/patcher/library/patch_entity_strip.dart';
import 'package:yse/yse.dart' show Obj, System;

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// Renaming a patch that another patch uses as an abstraction survives a crash
/// (issue #725), through the real [PhiApp] on the **real** patcher engine: the
/// boxes of the recovered parent name the definitions where they are now, and
/// still follow them. Once for a definition, once for a group around one.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String text) => EntityAddress.parse(text);
  final song = addr('patch.song');

  Map<String, Object?> object(int id, String type, String parms) => {
    'ID': id,
    'gui': {'x': '40.0', 'y': '${40.0 + id * 80}'},
    'parms': parms,
    'type': type,
  };

  void seed(ProjectRegistry registry) {
    seedDefaultProject(registry);
    void patch(String name, List<(String, String)> objects) =>
        registry.createEntity(
          addr(name),
          payload: PatchPayload(
            dump: {
              for (final (id, (type, parms)) in objects.indexed)
                'object $id': object(id, type, parms),
            },
          ),
        );
    patch('patch.song', [
      (Obj.patcher, 'patch.gain'),
      (Obj.patcher, 'patch.tools.tone'),
    ]);
    patch('patch.gain', [(Obj.dMultiply, '0.5')]);
    patch('patch.tools.tone', [(Obj.dSine, '440')]);
  }

  testWidgets('a renamed definition is still followed after a crash', (
    tester,
  ) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    const dir = '/projects/crash.phi';
    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final journal = FakeJournalStore();
    final settings = FakeAppSettingsStore();

    Future<(PhiEngine, RealPatcherGateway)> launch(String key) async {
      final gateway = FakeYseGateway();
      final patcher = RealPatcherGateway();
      final engine = PhiEngine(
        gateway,
        patcherGateway: patcher,
        midiGateway: FakeMidiGateway(),
        telemetryInterval: const Duration(milliseconds: 20),
      );
      final session = SessionState();
      final appSettings = AppSettingsController(settings);
      final controller = ProjectController(
        session: session,
        settings: appSettings,
        storeFactory: (_) => store,
        journalStoreFactory: (_) => journal,
        seedRegistry: seed,
        autosaveIntervalOverride: const Duration(hours: 1),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        await engine.dispose();
        await gateway.dispose();
        controller.dispose();
        appSettings.dispose();
        session.dispose();
      });
      await tester.pumpWidget(
        PhiApp(
          key: ValueKey(key),
          engine: engine,
          session: session,
          projectController: controller,
          directoryPicker: FakeProjectDirectoryPicker(newLocationPath: dir),
          autoStartProject: true,
        ),
      );
      await tester.pumpAndSettle();
      return (engine, patcher);
    }

    /// The arguments of the native [type] objects in the song.
    List<String> native((PhiEngine, RealPatcherGateway) app, String type) => [
      for (final object
          in app.$2.enumerate(app.$1.patches.instanceIdOf(song)!).objects)
        if (object.type == type) object.args,
    ];

    Future<void> rename(String address, String name) async {
      await tester.tap(find.byKey(PatchEntityStrip.menuKey(addr(address))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('rename…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    // --- Save, then rename a definition and a group around another ----------
    final before = await launch('before');
    await tester.tap(
      find.descendant(
        of: find.byType(ProjectMenu),
        matching: find.text('untitled'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RailButton && w.label == SurfaceId.patcher.label,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchEntityStrip.expandToggleKey));
    await tester.pumpAndSettle();
    await rename('patch.gain', 'level');
    await rename('patch.tools', 'kit');
    const renamed = ['patch.level', 'patch.kit.tone'];
    expect(native(before, Obj.patcher), unorderedEquals(renamed));

    // --- Crash: the next launch finds the journal ---------------------------
    final after = await launch('after');
    await tester.tap(find.text('replay all'));
    await tester.pumpAndSettle();
    expect(native(after, Obj.patcher), unorderedEquals(renamed));

    // The boxes follow the definitions: an edit there reaches the copies.
    final library = after.$1.patchLibrary;
    void edit(String definition, String type, String args) {
      final editor = library.editorFor(addr(definition))!;
      final node = editor.graph.nodes.singleWhere((n) => n.type == type);
      editor.applyParams(node.id, args);
    }

    edit('patch.level', Obj.dMultiply, '0.25');
    edit('patch.kit.tone', Obj.dSine, '220');
    await tester.pumpAndSettle();
    expect(native(after, Obj.dMultiply), ['0.25']);
    expect(native(after, Obj.dSine), ['220']);
  });
}
