import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_filter_band_bar.dart';
import 'package:phi/design/widgets/patcher/patch_filter_graph.dart';
import 'package:phi/design/widgets/patcher/patch_z_plane.dart';
import 'package:phi/design/widgets/patcher/patch_z_plane_bar.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band_mode.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_state.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_view.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root_kind.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_state.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_view.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_object_types.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/patch_canvas_mode.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/placement/patch_placement_bar.dart';
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// End-to-end proof of the filter editors (issue #485) through the real
/// [PhiApp] and the real patcher engine ([RealPatcherGateway] on an offline
/// libyse session): a `~filtergraph` and a `~zplane` placed on a new patch
/// are drawn as their editors, are inert in edit mode, and in run mode a
/// handle drag, an Alt-drag, the band strip, a pole drag and the stability
/// check reach the objects — the coefficient list changing and flowing on
/// from the `~filtergraph` into the `~zplane` — and everything survives a
/// reload of the patch.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('a ~filtergraph band and a ~zplane pole are dragged in run '
      'mode, and keep their places through a reload', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: gateway,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final project = ProjectController(
      session: session,
      settings: AppSettingsController(FakeAppSettingsStore()),
      storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );

    await tester.binding.setSurfaceSize(const Size(1600, 1100));
    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/filters.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();

    final patcher = engine.patcher;
    expect(patcher.graph.nodes, isEmpty, reason: 'a new patch opens empty');

    PatchNode place(String type, Offset position, {String args = ''}) {
      final d = NodeTypeRegistry.instance.find(type)!;
      return patcher.addNode(
        desc: NodeDescriptor(
          type: type,
          defaultSize: d.defaultSize,
          defaultArgs: args,
          inputs: d.inputs,
          outputs: d.outputs,
          buildBody: d.buildBody,
          readsGuiValue: d.readsGuiValue,
          guiValueRead: d.guiValueRead,
        ),
        position: position,
      );
    }

    final eqNode = place(
      PatchObjectTypes.dFiltergraph,
      const Offset(40, 40),
      args: 'nfilters 2',
    );
    final planeNode = place(PatchObjectTypes.dZplane, const Offset(40, 260));
    expect(
      patcher.connect(
        PatchPortId(nodeId: eqNode.id, side: PatchPortSide.output, index: 0),
        PatchPortId(nodeId: planeNode.id, side: PatchPortSide.input, index: 0),
      ),
      isTrue,
    );
    await tester.pumpAndSettle();

    // The open patch's instance — a reload opens another.
    int inst() => engine.patcher.instanceId;
    int handleOf(String type) => gateway
        .enumerate(inst())
        .objects
        .firstWhere((o) => o.type == type)
        .handleId;
    FilterGraphState bands() => FilterGraphState.parse(
      gateway.guiValue(inst(), handleOf(Obj.dFiltergraph)),
    )!;
    ZPlaneState roots() =>
        ZPlaneState.parse(gateway.guiValue(inst(), handleOf(Obj.dZplane)))!;

    // ─── drawn as editors, at their tuned sizes ────────────────────────────
    final graphView = find.byType(PatchFilterGraph);
    final planeView = find.byType(PatchZPlane);
    expect(graphView, findsOneWidget);
    expect(planeView, findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    PatchFilterGraph graph() => tester.widget<PatchFilterGraph>(graphView);
    PatchZPlane plane() => tester.widget<PatchZPlane>(planeView);
    expect(graph().state!.bands, hasLength(2));
    expect(graph().sampleRate, 48000);
    expect(find.text('band 1/2'), findsOneWidget);

    // A point of [finder]'s own (untransformed) layout on screen.
    Offset onScreen(Finder finder, (double, double) local) {
      final rect = tester.getRect(finder);
      final size = tester.getSize(finder);
      return rect.topLeft +
          Offset(
            local.$1 * rect.width / size.width,
            local.$2 * rect.height / size.height,
          );
    }

    FilterGraphView graphLayout() {
      final size = tester.getSize(graphView);
      return FilterGraphView(
        width: size.width,
        height: size.height,
        sampleRate: gateway.sampleRate,
      );
    }

    Future<void> drag(Offset from, Offset to) async {
      final gesture = await tester.startGesture(from);
      await tester.pump();
      for (var i = 1; i <= 8; i++) {
        await gesture.moveTo(Offset.lerp(from, to, i / 8)!);
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    // ─── edit mode: a press on the editor moves the node, edits nothing ────
    final before = bands();
    final position = eqNode.position;
    await drag(
      onScreen(graphView, graphLayout().handleOf(before.bands[0])),
      onScreen(graphView, graphLayout().handleOf(before.bands[0])) +
          const Offset(30, 20),
    );
    expect(eqNode.position, isNot(position), reason: 'the drag moved it');
    expect(bands(), before);

    // ─── run mode ──────────────────────────────────────────────────────────
    await tester.tap(find.byKey(PatchPlacementBar.modeKey));
    await tester.pumpAndSettle();
    expect(
      tester.widget<PatcherCanvas>(find.byType(PatcherCanvas)).mode,
      PatchCanvasMode.run,
    );

    // The second band, made a bell from the strip, then dragged to 300 Hz
    // and up 9 dB: the coefficient list changes and reaches the ~zplane.
    await tester.tap(find.byKey(PatchFilterBandBar.nextKey));
    await tester.pumpAndSettle();
    expect(bands().edited, 1);
    expect(find.text('band 2/2'), findsOneWidget);
    await tester.tap(find.text('lowpass'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('peak/notch').last);
    await tester.pumpAndSettle();
    expect(bands().bands[1].mode, FilterBandMode.peaknotch);

    final sectionsBefore = roots().sections;
    final bell = bands().bands[1];
    var layout = graphLayout();
    await drag(
      onScreen(graphView, layout.handleOf(bell)),
      onScreen(graphView, (layout.xOf(300), layout.yOfDb(9))),
    );
    final state = bands();
    expect(state.edited, 1);
    expect(state.bands[1].frequency, closeTo(300, 10));
    expect(FilterGraphView.toDb(state.bands[1].gain), closeTo(9, 0.5));
    expect(state.bands[1].section, isNot(bell.section));
    expect(state.bands[0], before.bands[0], reason: 'the other band stays');
    expect(roots().sections, hasLength(2));
    expect(roots().sections[1], isNot(sectionsBefore[1]), reason: 'sent on');
    expect(roots().sections[1].a0, closeTo(state.bands[1].section.a0, 1e-5));
    expect(graph().state, state, reason: 'the editor draws what it holds');

    // An Alt-drag up a band's handle raises its Q, an octave per 30 px.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    layout = graphLayout();
    final at = onScreen(graphView, layout.handleOf(state.bands[1]));
    final scale = tester.getRect(graphView).height / layout.height;
    await drag(at, at - Offset(0, 30 * scale));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(bands().bands[1].q, closeTo(2 * bell.q, 0.05 * bell.q));
    expect(bands().bands[1].frequency, state.bands[1].frequency);

    // A pole of the bell's section dragged towards the centre: its mirror
    // image follows.
    final zSize = tester.getSize(planeView);
    final zLayout = ZPlaneView(
      width: zSize.width,
      height: zSize.height,
      extent: plane().extent,
    );
    final pole = plane().state!.roots.firstWhere(
      (r) => r.kind == ZPlaneRootKind.pole && r.section == 1 && r.imaginary > 0,
    );
    await drag(
      onScreen(planeView, zLayout.toPixel(pole.real, pole.imaginary)),
      onScreen(planeView, zLayout.toPixel(0.5, 0.3)),
    );
    final moved = roots().roots
        .where((r) => r.kind == ZPlaneRootKind.pole && r.section == 1)
        .map((r) => (r.real, r.imaginary.abs()))
        .toList();
    expect(moved, hasLength(2));
    for (final (re, im) in moved) {
      expect(re, closeTo(0.5, 2 * zLayout.step));
      expect(im, closeTo(0.3, 2 * zLayout.step));
    }
    await tester.tap(find.byKey(PatchZPlaneBar.constrainKey));
    await tester.pumpAndSettle();
    expect(roots().constrainPoles, isTrue);
    expect(plane().state!.constrainPoles, isTrue);

    // ─── both survive save and reload ──────────────────────────────────────
    // Duplicating flushes the live dump to the patch's payload and opens the
    // copy from it, as a reload does.
    final savedBands = bands();
    final savedRoots = roots();
    final library = engine.patchLibrary;
    library.duplicate(library.openAddress!);
    await tester.pumpAndSettle();
    expect(library.openAddress!.name, endsWith('_copy'));
    expect(graphView, findsOneWidget);
    expect(planeView, findsOneWidget);
    expect(bands(), savedBands);
    expect(graph().state, savedBands, reason: 'drawn as it was');
    final reloaded = roots();
    expect(reloaded.constrainPoles, isTrue);
    for (var i = 0; i < savedRoots.roots.length; i++) {
      expect(reloaded.roots[i].real, closeTo(savedRoots.roots[i].real, 1e-5));
      expect(
        reloaded.roots[i].imaginary,
        closeTo(savedRoots.roots[i].imaginary, 1e-5),
      );
    }
    expect(tester.takeException(), isNull);
  });
}
