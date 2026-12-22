import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/library/patch_entity_strip.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/placement/patch_placement_bar.dart';
import 'package:yse/yse.dart' show Channel, Obj, System;

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/wall_clock_wait.dart';

/// A playing patch goes on playing when it is renamed, and when the group
/// around it is (issue #731), through the real [PhiApp] on the **real** patcher
/// engine: placed and started in the placement bar, renamed in the strip, and
/// measured at the master, block by block. After each rename `Ctrl+Z` and
/// `Ctrl+Y` still walk the edits made before it, and the selection and the zoom
/// are as they were (issue #738).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress addr(String text) => EntityAddress.parse(text);

  testWidgets('a renamed patch is heard without a gap', (tester) async {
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
    final appSettings = AppSettingsController(FakeAppSettingsStore());
    final controller = ProjectController(
      session: session,
      settings: appSettings,
      storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: (registry) {
        seedDefaultProject(registry);
        registry.createEntity(
          addr('patch.kit.tone'),
          payload: PatchPayload.empty,
        );
      },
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
        engine: engine,
        session: session,
        projectController: controller,
        directoryPicker: FakeProjectDirectoryPicker(),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();

    void render(int blocks, [void Function()? onBlock]) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        onBlock?.call();
      }
    }

    /// The master's peak in the softest of the next blocks.
    double softest() {
      var peak = double.infinity;
      render(
        40,
        () => peak = math.min(peak, Channel.master.peakLinearPost(output: 0)),
      );
      return peak;
    }

    Future<void> rename(String address, String name) async {
      await tester.tap(find.byKey(PatchEntityStrip.menuKey(addr(address))));
      await tester.pumpAndSettle();
      await tester.tap(find.text('rename…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, name);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    Finder onBar(String label) => find.descendant(
      of: find.byKey(PatchPlacementBar.startStopKey),
      matching: find.text(label),
    );

    Finder onCanvas(String text) => find.descendant(
      of: find.byType(PatcherCanvas),
      matching: find.textContaining(text),
    );

    Future<void> chord(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    /// The frequency of the sine the engine holds in the patch at [address].
    String nativeSine(String address) => patcher
        .enumerate(engine.patches.instanceIdOf(addr(address))!)
        .objects
        .singleWhere((o) => o.type == Obj.dSine)
        .args;

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RailButton && w.label == SurfaceId.patcher.label,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchEntityStrip.expandToggleKey));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(PatchEntityStrip.rowKey(addr('patch.kit.tone'))),
    );
    await tester.pumpAndSettle();

    // --- A sine, placed on the master and started ----------------------------
    final id = engine.patches.instanceIdOf(addr('patch.kit.tone'))!;
    final editor = engine.patcher;
    PatchNodeId make(String type, Offset at, {String args = ''}) =>
        editor.createObject(
          desc: editor.objectTypes().singleWhere((d) => d.type == type),
          position: at,
          args: args,
        )!;
    final sine = make(Obj.dSine, const Offset(120, 60), args: '440');
    final dac = make(Obj.dDac, const Offset(120, 160));
    editor
      ..connectViaGesture(
        PatchPortId(nodeId: sine, side: PatchPortSide.output, index: 0),
        PatchPortId(nodeId: dac, side: PatchPortSide.input, index: 0),
      )
      ..applyParams(sine, '660')
      ..selectNodes({sine});
    final zoom = Matrix4.diagonal3Values(1.5, 1.5, 1);
    editor.transform.value = zoom;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchPlacementBar.placeSelectKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('master').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchPlacementBar.startStopKey));
    await tester.pumpAndSettle();
    await waitUntilAsync(
      () => patcher.isSourceReady(id),
      step: () => render(1),
    );
    render(60);
    final steady = softest();
    expect(steady, greaterThan(0.1));

    // --- Rename it, then the group around it ---------------------------------
    for (final (from, name, now) in [
      ('patch.kit.tone', 'hum', 'patch.kit.hum'),
      ('patch.kit', 'rig', 'patch.rig.hum'),
    ]) {
      await rename(from, name);
      expect(softest(), greaterThan(steady * 0.9), reason: now);
      expect(engine.patchLibrary.openAddress, addr(now));
      expect(engine.patchLibrary.isRunning(addr(now)), isTrue);
      expect(onBar('STOP'), findsOneWidget);
      expect(onCanvas('660'), findsOneWidget);
      expect(engine.patcher.graph.selectedNodes, {sine});
      expect(engine.patcher.transform.value, zoom);

      // The edit from before the rename, undone and redone at the engine.
      // The other object first: test taps carry no time, so two in a row on one
      // object, a rename apart, count as a double-click.
      await tester.tap(onCanvas('dac'));
      await tester.pumpAndSettle();
      await tester.tap(onCanvas('660'));
      await tester.pumpAndSettle();
      await chord(LogicalKeyboardKey.keyZ);
      expect(onCanvas('440'), findsOneWidget);
      expect(nativeSine(now), '440');
      await chord(LogicalKeyboardKey.keyY);
      expect(onCanvas('660'), findsOneWidget);
      expect(nativeSine(now), '660');
      expect(softest(), greaterThan(steady * 0.9), reason: 'still heard');
    }

    await tester.tap(find.byKey(PatchPlacementBar.startStopKey));
    await tester.pumpAndSettle();
    render(60);
    expect(softest(), lessThan(1e-4));
    expect(onBar('START'), findsOneWidget);
  });
}
