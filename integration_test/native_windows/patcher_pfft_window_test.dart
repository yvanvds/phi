import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_object_box.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/create/patch_inline_object_box.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:phi/surfaces/patcher/patcher_surface.dart';
import 'package:phi/surfaces/patcher/placement/patch_placement_bar.dart';
import 'package:phi/surfaces/patcher/subpatch/subpatch_window_view.dart';
import 'package:yse/yse.dart';

import '../../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../../test/domain/project/test_doubles/fake_journal_store.dart';
import '../../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../../test/domain/project/test_doubles/fake_project_store.dart';
import '../../test/engine/test_doubles/fake_midi_gateway.dart';
import '../../test/engine/test_doubles/fake_yse_gateway.dart';
import '../../test/engine/test_support/wall_clock_wait.dart';
import '../../test/surfaces/patcher/test_support/until_window_active.dart';
import 'native_keyboard.dart';
import 'native_windows_test_binding.dart';
import 'text_input_view_rule_check.dart';

/// End-to-end proof that a `~pfft` opens as a subpatch (issue #608), through
/// the real [PhiApp] — rail navigation, fonts, layout, a second **native**
/// window ([NativeWindowsTestBinding]) and a real keyboard ([NativeKeyboard])
/// — on the real patcher engine ([RealPatcherGateway] over an offline libyse
/// session). Only the audio device, MIDI and the project store are fakes.
///
/// The performer types a `~pfft fx 512 4` between a sine and the dac, opens
/// it from its menu, and builds `~fftin 0` → `~fftout 0` (real and imaginary
/// parts) in the window that opens. A `~inlet` typed there is refused in the
/// object box, since a `~pfft`'s pins are its arguments. Back in the main
/// window the box still has the one inlet and outlet its arguments give it,
/// and the sine is heard through it. Deleting the `~fftout` inside silences
/// it; `Ctrl+Z` in the main window brings it back.
void main() {
  NativeWindowsTestBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: a ~pfft opens in its own window, takes ~fftin -> '
      '~fftout and refuses a ~inlet, and passes a signal through', (
    tester,
  ) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);
    final textInput = TextInputViewRuleCheck(
      tester.binding.defaultBinaryMessenger,
    );
    addTearDown(textInput.dispose);
    final keyboard = NativeKeyboard(tester, textInput);
    await tester.binding.setSurfaceSize(const Size(1600, 1000));

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final settings = AppSettingsController(FakeAppSettingsStore());
    final session = SessionState();
    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: gateway,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final project = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (_) => store,
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/pfft.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();

    PatcherController editor() => engine.patcher;

    Finder mainCanvas() =>
        find.byWidgetPredicate((w) => w is PatcherCanvas && w.scope == null);
    Finder windowCanvas() => find.byKey(SubpatchWindowView.canvasKey);

    Finder nodeView(Finder canvas, PatchNodeId id) => find.descendant(
      of: canvas,
      matching: find.byWidgetPredicate(
        (w) => w is PatcherNodeView && w.node.id == id,
      ),
    );

    FlutterView viewOf(Finder f) => tester.viewOf(f);

    // Renders [blocks] blocks offline and returns the loudest master peak.
    double loudness([int blocks = 200]) {
      var peak = 0.0;
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
        final p = Channel.master.peakLinearPost();
        if (p > peak) peak = p;
      }
      return peak;
    }

    // libyse sets a new sound up on a worker thread in wall-clock time, while
    // an offline render runs far ahead of it (#525).
    Future<void> untilMounted() async {
      final id = editor().instanceId;
      await waitUntilAsync(
        () => gateway.isSourceReady(id),
        step: () async {
          System.instance
            ..renderOffline(1)
            ..update();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 1)),
          );
        },
        pause: Duration.zero,
      );
      expect(gateway.isSourceReady(id), isTrue, reason: 'joined the mix');
    }

    Finder fieldIn(Finder canvas) => find.descendant(
      of: canvas,
      matching: find.byKey(PatchInlineObjectBox.fieldKey),
    );

    // Opens the inline object box on the empty grid of [canvas] at [scene]
    // and types [line] into it, with the keyboard of that window.
    Future<void> typeLine(Finder canvas, Offset scene, String line) async {
      final view = viewOf(canvas);
      final at = tester.getTopLeft(canvas) + scene;
      final field = fieldIn(canvas);
      await keyboard.focus(view);
      await untilWindowActive(tester);
      if (field.evaluate().isEmpty) {
        await tester.tapAt(at, view: view);
        await tester.pump();
        await tester.tapAt(at, view: view);
        await tester.pumpAndSettle();
      }
      expect(field, findsOneWidget, reason: 'inline box for "$line"');
      expect(textInput.viewId, view.viewId, reason: 'the field names its view');
      await keyboard.type(field, line);
      expect(keyboard.textIn(field), line, reason: 'the keyboard reached it');
    }

    // Types [line] into a fresh object box at [scene] and presses Enter.
    // Returns the object made.
    Future<PatchNode> create(Finder canvas, Offset scene, String line) async {
      final before = editor().graph.nodes.map((n) => n.id).toSet();
      for (var attempt = 0; attempt < 3; attempt++) {
        await typeLine(canvas, scene, line);
        await keyboard.enter(
          until: () => editor().graph.nodes.length > before.length,
        );
        if (editor().graph.nodes.length > before.length) break;
      }
      final made = editor().graph.nodes.where((n) => !before.contains(n.id));
      expect(made, hasLength(1), reason: '"$line" was made');
      return made.single;
    }

    Offset inletOf(Finder canvas, PatchNodeId id, [int i = 0]) =>
        tester.getRect(nodeView(canvas, id)).topLeft +
        Offset(patchPortOffsetAlongEdge(i), 0);

    Offset outletOf(Finder canvas, PatchNodeId id, [int i = 0]) =>
        tester.getRect(nodeView(canvas, id)).bottomLeft +
        Offset(patchPortOffsetAlongEdge(i), 0);

    // A cable drag from [from] to [to] in [canvas]'s window.
    Future<void> wire(Finder canvas, Offset from, Offset to) async {
      final cables = editor().graph.cables.length;
      final pointer = await tester.startGesture(from, view: viewOf(canvas));
      await tester.pump();
      await pointer.moveTo(Offset.lerp(from, to, 0.5)!);
      await tester.pump();
      await pointer.moveTo(to);
      await tester.pump();
      await pointer.up();
      await tester.pumpAndSettle();
      expect(editor().graph.cables, hasLength(cables + 1));
    }

    // ── The parent: a sine, the ~pfft, a dac ─────────────────────────────
    final sine = await create(mainCanvas(), const Offset(300, 80), '~sine 440');
    final box = await create(
      mainCanvas(),
      const Offset(300, 220),
      '~pfft fx 512 4',
    );
    final dac = await create(mainCanvas(), const Offset(300, 360), '~dac');
    expect(box.type, Obj.dPfft);
    expect(editor().isContainer(box.id), isTrue);
    expect(editor().subpatchNameOf(box.id), 'fx');
    // Its pins are its arguments': one signal inlet and one outlet.
    expect(box.inputs, hasLength(1));
    expect(box.outputs, hasLength(1));

    // ── Open it from its menu: a second native window ────────────────────
    final g = await tester.startGesture(
      tester.getCenter(nodeView(mainCanvas(), box.id)),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    await g.up();
    await tester.pumpAndSettle();
    expect(find.byKey(PatcherSurface.makeAbstractionItemKey), findsNothing);
    expect(find.byKey(PatcherSurface.deencapsulateItemKey), findsNothing);
    await tester.tap(find.byKey(PatcherSurface.openSubpatchItemKey));
    await tester.pumpAndSettle();
    expect(find.byType(SubpatchWindowView), findsOneWidget);
    expect(PlatformDispatcher.instance.views, hasLength(2));
    // The platform sizes a new window after its first frame.
    await waitUntilAsync(
      () => windowCanvas().evaluate().isNotEmpty,
      step: () async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      },
      pause: Duration.zero,
    );
    await tester.pumpAndSettle();
    expect(windowCanvas(), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(SubpatchWindowView.titleKey)).data,
      'fx',
    );

    // ── A ~inlet has no place in it: refused in the box, nothing made ────
    await typeLine(windowCanvas(), const Offset(120, 60), '~inlet 0');
    await keyboard.enter(
      until: () => find
          .text('~inlet does nothing in a ~pfft · use ~fftin / ~fftout')
          .evaluate()
          .isNotEmpty,
    );
    expect(
      find.text('~inlet does nothing in a ~pfft · use ~fftin / ~fftout'),
      findsOneWidget,
    );
    expect(fieldIn(windowCanvas()), findsOneWidget, reason: 'still open');
    expect(editor().nodesIn(box.id), isEmpty);
    // A press elsewhere abandons the box.
    await tester.tapAt(
      tester.getTopLeft(windowCanvas()) + const Offset(500, 400),
      view: viewOf(windowCanvas()),
    );
    await tester.pumpAndSettle();
    expect(fieldIn(windowCanvas()), findsNothing);

    // ── Build ~fftin 0 → ~fftout 0 inside ────────────────────────────────
    final fftin = await create(
      windowCanvas(),
      const Offset(120, 60),
      '~fftin 0',
    );
    final fftout = await create(
      windowCanvas(),
      const Offset(120, 220),
      '~fftout 0',
    );
    for (final n in [fftin, fftout]) {
      expect(n.container, box.id, reason: '${n.type} is inside the box');
    }
    // Real part to real part, imaginary to imaginary.
    await wire(
      windowCanvas(),
      outletOf(windowCanvas(), fftin.id),
      inletOf(windowCanvas(), fftout.id),
    );
    await wire(
      windowCanvas(),
      outletOf(windowCanvas(), fftin.id, 1),
      inletOf(windowCanvas(), fftout.id, 1),
    );

    // Nothing inside moved the box's pins.
    expect(box.inputs, hasLength(1));
    expect(box.outputs, hasLength(1));
    final boxFace = tester.widget<PatchObjectBox>(
      find.descendant(
        of: nodeView(mainCanvas(), box.id),
        matching: find.byType(PatchObjectBox),
      ),
    );
    expect(boxFace.inputPortXs, hasLength(1));
    expect(boxFace.outputPortXs, hasLength(1));

    // ── Wire the parent through it and listen ────────────────────────────
    await keyboard.focus(viewOf(mainCanvas()));
    await wire(
      mainCanvas(),
      outletOf(mainCanvas(), sine.id),
      inletOf(mainCanvas(), box.id),
    );
    await wire(
      mainCanvas(),
      outletOf(mainCanvas(), box.id),
      inletOf(mainCanvas(), dac.id),
    );
    final into = editor().graph.cables.singleWhere(
      (c) => c.source.nodeId == sine.id,
    );
    expect(into.target.nodeId, box.id, reason: 'the cable ends on the box');

    await tester.tap(find.byKey(PatchPlacementBar.placeSelectKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('master').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchPlacementBar.startStopKey));
    await tester.pumpAndSettle();
    await untilMounted();
    loudness(40); // the ~pfft delays its input by its size
    expect(loudness(), greaterThan(0.3), reason: 'heard through the ~pfft');

    // ── Take the ~fftout away inside: nothing is resynthesised ───────────
    await keyboard.focus(viewOf(windowCanvas()));
    await tester.tap(nodeView(windowCanvas(), fftout.id));
    await tester.pumpAndSettle();
    await keyboard.delete(
      until: () => editor().graph.nodeById(fftout.id) == null,
    );
    expect(editor().graph.nodeById(fftout.id), isNull);
    loudness(40);
    expect(loudness(), lessThan(1e-4), reason: 'nothing comes out');

    // Ctrl+Z in the *main* window undoes the edit made in the ~pfft's.
    await keyboard.focus(viewOf(mainCanvas()));
    await tester.tapAt(
      tester.getTopLeft(mainCanvas()) + const Offset(700, 500),
    );
    await tester.pumpAndSettle();
    await keyboard.control(
      LogicalKeyboardKey.keyZ,
      until: () => editor().graph.nodeById(fftout.id) != null,
    );
    expect(editor().containerOf(fftout.id), box.id);
    expect(nodeView(windowCanvas(), fftout.id), findsOneWidget);
    loudness(40);
    expect(loudness(), greaterThan(0.3), reason: 'back after undo');

    // Leaving the patch closes the ~pfft's window; the native window goes a
    // platform round trip after its widgets, before the app is torn down.
    engine.patchLibrary.newPatch();
    await tester.pumpAndSettle();
    expect(find.byType(SubpatchWindowView), findsNothing);
    await waitUntilAsync(
      () => PlatformDispatcher.instance.views.length == 1,
      step: () async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      },
      pause: Duration.zero,
    );
    expect(PlatformDispatcher.instance.views, hasLength(1));
    expect(textInput.errors, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(textInput.errors, isEmpty);
    await engine.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
