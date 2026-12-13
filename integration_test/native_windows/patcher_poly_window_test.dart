import 'dart:ui';

import 'package:flutter/gestures.dart';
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
import '../../test/engine/test_support/midi_keyboard.dart';
import '../../test/engine/test_support/wall_clock_wait.dart';
import '../../test/surfaces/patcher/test_support/until_window_active.dart';
import 'native_keyboard.dart';
import 'native_windows_test_binding.dart';
import 'text_input_view_rule_check.dart';

/// End-to-end proof that a `~poly` opens as a subpatch whose contents are a
/// voice (issue #622), through the real [PhiApp] — rail navigation, fonts,
/// layout, a second **native** window ([NativeWindowsTestBinding]) and a real
/// keyboard ([NativeKeyboard]) — on the real patcher engine
/// ([RealPatcherGateway] over an offline libyse session). Only the audio
/// device, the MIDI gateway and the project store are fakes; the notes reach
/// the patch's `.notein` through libYSE's own MIDI input (`MidiIn.inject`,
/// #570), as a keyboard's would, played by a [MidiKeyboard] on a port it
/// keeps free.
///
/// The performer types `.notein` → `.pack 0 0` → `.prepend midinote` →
/// `~poly synth 4 1 1` → `~dac`, opens the `~poly` from its menu, and builds
/// a sine voice in the window that opens: `.in 0` → `.unpack 0 0`, the pitch
/// through `.mtof` to a `~sine`, the velocity through `./ 127` to the gain of
/// a `~* 0` and to `~thispoly` (busy while it sounds), and `~out 0`. A `~dac`
/// typed there is refused in the object box. The box keeps the pins its
/// arguments give it. Played a note, one voice sounds; a second note adds a
/// second voice; each note-off silences its own.
void main() {
  NativeWindowsTestBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: a ~poly opens in its own window, refuses a ~dac, '
      'takes a voice, and plays notes on separate voices', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);
    // A MIDI input port with no device behind it, kept that way for the whole
    // test: the keyboard holds the machine-wide MIDI lock (#626). A device
    // another process opens between choosing the port and typing the
    // `.notein` would be opened by it, and its notes would sound before any
    // note was played here (#642).
    final keys = await MidiKeyboard.free();
    if (keys == null) fail('every MIDI input port is a device');
    addTearDown(keys.close);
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
          newLocationPath: '/projects/poly.phi',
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
    double loudness([int blocks = 100]) {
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

    final port = keys.port;

    // ── The parent: MIDI notes into the ~poly, the ~poly to the dac ──────
    final notein = await create(
      mainCanvas(),
      const Offset(300, 60),
      '.notein $port',
    );
    // Every element an argument, typed in the box (#633): a pitch and a
    // velocity, so two inlets.
    final pack = await create(
      mainCanvas(),
      const Offset(300, 160),
      '.pack 0 0',
    );
    expect(pack.inputs, hasLength(2));
    final prepend = await create(
      mainCanvas(),
      const Offset(300, 260),
      '.prepend midinote',
    );
    final box = await create(
      mainCanvas(),
      const Offset(300, 360),
      '~poly synth 4 1 1',
    );
    final dac = await create(mainCanvas(), const Offset(300, 460), '~dac');
    expect(box.type, Obj.dPoly);
    expect(editor().isContainer(box.id), isTrue);
    expect(editor().subpatchNameOf(box.id), 'synth');
    // Its pins are its arguments': one inlet; one signal outlet and the one
    // that sends the voice number.
    expect(box.inputs, hasLength(1));
    expect(box.outputs, hasLength(2));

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
      'synth',
    );

    // ── A ~dac does nothing in a voice: refused in the box ───────────────
    const refusal =
        '~dac does nothing in a ~poly · use ~in / ~out / .in / .out';
    await typeLine(windowCanvas(), const Offset(60, 40), '~dac');
    await keyboard.enter(until: () => find.text(refusal).evaluate().isNotEmpty);
    expect(find.text(refusal), findsOneWidget);
    expect(fieldIn(windowCanvas()), findsOneWidget, reason: 'still open');
    expect(editor().nodesIn(box.id), isEmpty);
    // A press elsewhere abandons the box.
    await tester.tapAt(
      tester.getTopLeft(windowCanvas()) + const Offset(700, 500),
      view: viewOf(windowCanvas()),
    );
    await tester.pumpAndSettle();
    expect(fieldIn(windowCanvas()), findsNothing);

    // ── Build one voice inside ───────────────────────────────────────────
    final vin = await create(windowCanvas(), const Offset(60, 30), '.in 0');
    final split = await create(
      windowCanvas(),
      const Offset(60, 100),
      '.unpack 0 0',
    );
    expect(split.outputs, hasLength(2));
    final mtof = await create(windowCanvas(), const Offset(60, 170), '.mtof');
    final level = await create(
      windowCanvas(),
      const Offset(260, 170),
      './ 127',
    );
    final busy = await create(
      windowCanvas(),
      const Offset(440, 170),
      '~thispoly',
    );
    final sine = await create(windowCanvas(), const Offset(60, 240), '~sine');
    final gain = await create(windowCanvas(), const Offset(60, 310), '~* 0');
    final vout = await create(windowCanvas(), const Offset(60, 380), '~out 0');
    for (final n in [vin, split, mtof, level, busy, sine, gain, vout]) {
      expect(n.container, box.id, reason: '${n.type} is inside the box');
    }
    final w = windowCanvas();
    await wire(w, outletOf(w, vin.id), inletOf(w, split.id));
    await wire(w, outletOf(w, split.id), inletOf(w, mtof.id));
    await wire(w, outletOf(w, mtof.id), inletOf(w, sine.id));
    await wire(w, outletOf(w, split.id, 1), inletOf(w, level.id));
    await wire(w, outletOf(w, split.id, 1), inletOf(w, busy.id));
    await wire(w, outletOf(w, level.id), inletOf(w, gain.id, 1));
    await wire(w, outletOf(w, sine.id), inletOf(w, gain.id));
    await wire(w, outletOf(w, gain.id), inletOf(w, vout.id));

    // Nothing inside moved the box's pins.
    expect(box.inputs, hasLength(1));
    expect(box.outputs, hasLength(2));
    final boxFace = tester.widget<PatchObjectBox>(
      find.descendant(
        of: nodeView(mainCanvas(), box.id),
        matching: find.byType(PatchObjectBox),
      ),
    );
    expect(boxFace.inputPortXs, hasLength(1));
    expect(boxFace.outputPortXs, hasLength(2));

    // ── Wire the parent and listen ───────────────────────────────────────
    final m = mainCanvas();
    await keyboard.focus(viewOf(m));
    await wire(m, outletOf(m, notein.id), inletOf(m, pack.id));
    await wire(m, outletOf(m, notein.id, 1), inletOf(m, pack.id, 1));
    await wire(m, outletOf(m, pack.id), inletOf(m, prepend.id));
    await wire(m, outletOf(m, prepend.id), inletOf(m, box.id));
    await wire(m, outletOf(m, box.id), inletOf(m, dac.id));
    final into = editor().graph.cables.singleWhere(
      (c) => c.source.nodeId == prepend.id,
    );
    expect(into.target.nodeId, box.id, reason: 'the cable ends on the box');

    await tester.tap(find.byKey(PatchPlacementBar.placeSelectKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('master').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PatchPlacementBar.startStopKey));
    await tester.pumpAndSettle();
    await untilMounted();
    expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');

    // ── Play: each note takes a voice of its own ─────────────────────────
    keys.send([0x90, 60, 100]);
    final one = loudness();
    expect(one, greaterThan(0.3), reason: 'one voice sounds');
    keys.send([0x90, 67, 100]);
    expect(loudness(), greaterThan(one * 1.5), reason: 'a second voice joins');
    keys.send([0x80, 60, 0]);
    expect(
      loudness(),
      closeTo(one, one * 0.1),
      reason: 'the voice playing 67 plays on',
    );
    keys.send([0x80, 67, 0]);
    expect(loudness(), lessThan(1e-4), reason: 'both notes are off');

    // Leaving the patch closes the ~poly's window; the native window goes a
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
