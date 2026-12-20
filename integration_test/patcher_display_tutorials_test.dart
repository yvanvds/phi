import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_grid_meter.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_plot_graph.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_spectrum_graph.dart';
import 'package:phi/design/widgets/patcher/patch_toggle_square.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_kinds.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/palette/patcher_palette.dart';
import 'package:phi/surfaces/patcher/palette/patcher_palette_tab.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:phi/surfaces/patcher/tutorial/patch_tutorial_bar.dart';
import 'package:phi/surfaces/patcher/tutorial/patch_tutorial_browser.dart';
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/bring_into_view.dart';
import '../test/surfaces/patcher/test_support/drawn_plot_lines.dart';
import '../test/surfaces/patcher/test_support/open_tutorial_by_search.dart';

/// End-to-end proof of the **display object tutorials** (issue #614: the
/// analysis objects that hold something for Phi to draw, `~scope`,
/// `~spectroscope`, `~gridmeter` and `~plot`) through the real [PhiApp]: real
/// rail navigation, fonts and layout, the real asset bundle and the real
/// patcher engine ([RealPatcherGateway] on an offline libyse session). Only
/// the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// analysis heading, by searching for its type. The test checks that the
/// notes render and nothing overlaps, that each display draws as its node
/// body (#571) rather than a box, and then works the tutorial with real taps:
/// message boxes, the toggle and a click on a grid meter cell. What a display
/// shows is read off the widget Phi draws, after the poll has picked it up;
/// the engine asset test (`patcher_tutorial_assets_engine_test.dart`) replays
/// every note in detail.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every display object tutorial opens from the '
      'Tutorials tab and draws what its notes say', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final scratch = Directory.systemTemp.createTempSync('phi-614-');
    addTearDown(() => scratch.deleteSync(recursive: true));

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final yse = FakeYseGateway();
    final gateway = RealPatcherGateway(scratchFileFolder: scratch.path);
    final engine = PhiEngine(
      yse,
      patcherGateway: gateway,
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final appSettings = AppSettingsController(FakeAppSettingsStore());
    final project = ProjectController(
      session: session,
      settings: appSettings,
      storeFactory: (_) => store,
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
          newLocationPath: '/projects/display-tutorials.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();
    // The first visit leaves the new project's empty patch empty and stopped
    // (#523): master hears only the tutorials.
    expect(engine.patcher.graph.nodes, isEmpty);
    expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);

    await tester.tap(
      find.byKey(PatcherPalette.tabKey(PatcherPaletteTab.tutorials)),
    );
    await tester.pumpAndSettle();

    // The display objects sit under the analysis heading.
    await searchTutorials(tester, '~gridmeter');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.analysis),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(PatchTutorialBrowser.entryKey('~gridmeter')),
      findsOneWidget,
    );

    final library = engine.patchLibrary;
    final patchCount = project.registry
        .childrenOfKind(RegistryKinds.patch)
        .length;

    // ── Rendering and listening on master ───────────────────────────────────
    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++)
        (() {
          System.instance
            ..renderOffline(1)
            ..update();
          return Channel.master.peakLinearPost();
        })(),
    ];
    double loudness([int blocks = 200]) => peaks(blocks).reduce(math.max);
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;
    // Renders [ms] of audio, then lets the canvas poll its displays.
    Future<void> play(double ms) async {
      loudness(blockAt(ms));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }

    // ── Opening a tutorial ──────────────────────────────────────────────────
    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug, the notes, the displays and the layout.
    Future<void> open(
      String type, {
      required String slug,
      required int notes,
      required String heading,
      required Type display,
      required int displays,
    }) async {
      await openTutorialBySearch(tester, type);
      final tutorial = library.tutorial;
      expect(tutorial, isNotNull, reason: type);
      expect(tutorial!.slug, slug);
      expect(find.byKey(PatchTutorialBar.bannerKey), findsOneWidget);
      expect(find.byType(PatchNoteBox), findsNWidgets(notes), reason: slug);
      expect(
        find.textContaining(heading, findRichText: true),
        findsOneWidget,
        reason: '$slug title note',
      );
      // Drawn as its display, not as an object box (#571).
      expect(find.byType(display), findsNWidgets(displays), reason: slug);
      // Laid out legibly in the real font: no note or object overlaps
      // another one on the canvas.
      final boxes = [
        for (final e in find.byType(PatcherNodeView).evaluate())
          (
            tester.widget<PatcherNodeView>(find.byWidget(e.widget)).node,
            tester.getRect(find.byWidget(e.widget)),
          ),
      ];
      final overlaps = [
        for (var i = 0; i < boxes.length; i++)
          for (var j = i + 1; j < boxes.length; j++)
            if (boxes[i].$2.overlaps(boxes[j].$2))
              '${boxes[i].$1.type} ${boxes[i].$2} / '
                  '${boxes[j].$1.type} ${boxes[j].$2}',
      ];
      expect(overlaps, isEmpty, reason: '$slug: overlapping nodes');
      expect(tester.takeException(), isNull, reason: '$slug: no overflow');
      // libyse sets the new sound up on a worker thread, in wall-clock time,
      // while an offline render runs far ahead of real time. Render with real
      // pauses until the sound is in the mix (#525).
      await waitUntilAsync(
        () => gateway.isSourceReady(tutorial.instanceId),
        step: () => System.instance
          ..renderOffline(1)
          ..update(),
      );
      expect(
        gateway.isSourceReady(tutorial.instanceId),
        isTrue,
        reason: '$slug joined the mix',
      );
      await play(300);
    }

    Future<void> tap(Finder f) async {
      expect(f, findsOneWidget);
      await bringIntoView(tester, f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> close() async {
      await tap(find.byKey(PatchTutorialBar.closeKey));
      expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);
    }

    Finder nodeAt(String type, double x, double y) => find.byWidgetPredicate(
      (w) =>
          w is PatcherNodeView &&
          w.node.type == type &&
          w.node.position == Offset(x, y),
    );
    Finder toggleAt(double x, double y) => find.descendant(
      of: nodeAt('.t', x, y),
      matching: find.byType(PatchToggleSquare),
    );
    Finder messageAt(double x, double y) => find.descendant(
      of: nodeAt('.m', x, y),
      matching: find.byType(PatchMessageBox),
    );
    T drawn<T extends Widget>(String type, double x, double y) =>
        tester.widget<T>(
          find.descendant(of: nodeAt(type, x, y), matching: find.byType(T)),
        );

    // ── ~scope ──────────────────────────────────────────────────────────────
    await open(
      '~scope',
      slug: 'scope',
      notes: 5,
      heading: '~scope draws a signal as a trace',
      display: PatchScopeScreen,
      displays: 2,
    );
    PatchScopeScreen wave() => drawn('~scope', 60, 320);
    PatchScopeScreen xy() => drawn('~scope', 60, 600);
    expect(wave().trace.isEmpty, isFalse, reason: 'the sine is drawn');
    expect(wave().trace.xy, isFalse);
    expect(wave().trace.points, 128);
    expect(
      wave().trace.first.reduce(math.min),
      closeTo(-1, 0.01),
      reason: 'from -1',
    );
    expect(wave().trace.second.reduce(math.max), closeTo(1, 0.01));
    await tap(messageAt(540, 140)); // bufsize 32
    await play(100);
    expect(wave().trace.points, 32, reason: 'a coarser trace');
    await tap(messageAt(650, 140)); // bufsize 128
    // Held still by the trigger: every trace starts on the way up through 0.
    await tap(messageAt(200, 200)); // trigger 1
    for (var i = 0; i < 4; i++) {
      await play(60);
      final t = wave().trace;
      expect(t.first[0], inInclusiveRange(-0.05, 0.15), reason: 'at 0');
      expect(t.first[4], greaterThan(t.first[0]), reason: 'rising');
    }
    // X against Y: a line, then a circle.
    expect(xy().trace.xy, isTrue);
    double radius(int i) => math.sqrt(
      math.pow(xy().trace.first[i], 2) + math.pow(xy().trace.second[i], 2),
    );
    expect(
      [
        for (var i = 0; i < xy().trace.points; i++)
          (xy().trace.first[i] - xy().trace.second[i]).abs(),
      ].reduce(math.max),
      lessThan(1e-3),
      reason: 'X equals Y: a diagonal line',
    );
    await tap(messageAt(420, 480)); // 0.25
    await play(100);
    for (var i = 0; i < xy().trace.points; i++) {
      expect(radius(i), closeTo(1, 0.01), reason: 'a circle');
    }
    await close();

    // ── ~spectroscope ───────────────────────────────────────────────────────
    await open(
      '~spectroscope',
      slug: 'spectroscope',
      notes: 4,
      heading: '~spectroscope shows how strong each frequency',
      display: PatchSpectrumGraph,
      displays: 1,
    );
    PatchSpectrumFrame frame() =>
        drawn<PatchSpectrumGraph>('~spectroscope', 60, 440).frame;
    // The bins over [threshold] that are higher than both neighbours.
    List<int> peaksIn(PatchSpectrumFrame f, [double threshold = 0.05]) => [
      for (var j = 1; j < f.bins.length - 1; j++)
        if (f.bins[j] > threshold &&
            f.bins[j] >= f.bins[j - 1] &&
            f.bins[j] > f.bins[j + 1])
          j,
    ];
    expect(frame().isEmpty, isFalse, reason: 'the spectrum is drawn');
    expect(frame().fftSize, 4096);
    expect(peaksIn(frame()), [128], reason: '1500 Hz');
    expect(frame().binFrequency(128), 1500);
    expect(frame().bins[128], closeTo(0.5, 0.01), reason: 'its amplitude');
    await tap(messageAt(450, 200)); // 0.5 on the right: a ~sine 1600
    await play(300);
    expect(peaksIn(frame()), hasLength(2), reason: 'two sines, two peaks');
    await tap(messageAt(200, 320)); // size 256
    await play(300);
    expect(frame().fftSize, 256);
    expect(frame().bins, hasLength(129));
    expect(peaksIn(frame()), hasLength(1), reason: 'one broad peak');
    await tap(messageAt(310, 320)); // size 4096
    await tap(messageAt(200, 380)); // phasespect 1
    await play(300);
    expect(frame().phase, isTrue, reason: 'the phase is drawn');
    expect(frame().bins.reduce(math.max), lessThanOrEqualTo(math.pi + 1e-4));
    expect(
      frame().bins.reduce(math.min),
      greaterThanOrEqualTo(-math.pi - 1e-4),
    );
    await close();

    // ── ~gridmeter ──────────────────────────────────────────────────────────
    await open(
      '~gridmeter',
      slug: 'gridmeter',
      notes: 4,
      heading: '~gridmeter measures the peak level of several signals',
      display: PatchGridMeter,
      displays: 1,
    );
    PatchGridMeter grid() => drawn('~gridmeter', 480, 560);
    // Past the 300 ms attack.
    await play(700);
    expect(grid().levels, hasLength(4), reason: 'a cell per inlet');
    expect(grid().muted, [false, false, false, false]);
    // 6 dB a step: a tenth darker each, over a 60 dB range.
    final levels = grid().levels;
    expect(levels[0], closeTo(1, 0.05));
    for (var i = 1; i < 4; i++) {
      expect(levels[i - 1] - levels[i], closeTo(0.1, 0.03), reason: '$levels');
    }
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(200, 800));
    expect(loudness(), greaterThan(0.1), reason: 'four sines on master');
    await tap(messageAt(560, 260)); // solo 3
    await play(100);
    expect(grid().muted, [true, true, false, true]);
    expect(
      loudness(),
      closeTo(0.25 * 0.1 * panned, 0.002),
      reason: 'only the third sine, at 0.25, is heard',
    );
    await tap(messageAt(670, 260)); // solo 0
    await play(100);
    expect(grid().muted, everyElement(isFalse));
    // A click on a cell mutes its sine (#571); clicking them all mutes all.
    final cells = tester.getRect(
      find.descendant(
        of: nodeAt('~gridmeter', 480, 560),
        matching: find.byType(PatchGridMeter),
      ),
    );
    Offset cell(int i) =>
        Offset(cells.left + cells.width * (i + 0.5) / 4, cells.center.dy);
    await tester.tapAt(cell(1));
    await tester.pumpAndSettle();
    await play(100);
    expect(grid().muted, [false, true, false, false], reason: 'clicked');
    await tester.tapAt(cell(0));
    await tester.pumpAndSettle();
    await tester.tapAt(cell(2));
    await tester.pumpAndSettle();
    await tester.tapAt(cell(3));
    await tester.pumpAndSettle();
    await play(100);
    expect(grid().muted, everyElement(isTrue));
    expect(loudness(), lessThan(1e-4), reason: 'every sine muted');
    await tap(messageAt(670, 260)); // solo 0
    await play(100);
    expect(grid().muted, everyElement(isFalse));
    expect(loudness(), greaterThan(0.1), reason: 'all four again');
    await tap(messageAt(560, 380)); // range 24
    await play(500);
    expect(
      grid().levels[3],
      closeTo(0.25, 0.08),
      reason: '18 dB down, a quarter of a 24 dB range',
    );
    await close();

    // ── ~plot ───────────────────────────────────────────────────────────────
    await open(
      '~plot',
      slug: 'plot',
      notes: 4,
      heading: '~plot holds values for Phi to draw',
      display: PatchPlotGraph,
      displays: 2,
    );
    PatchPlotGraph lists() => drawn('~plot', 60, 320);
    PatchPlotGraph frames() => drawn('~plot', 60, 720);
    expect(lists().frame.subplots.single.values, everyElement(0));
    await tap(messageAt(60, 140)); // the triangle
    await play(100);
    expect(lists().frame.subplots.single.values, [
      0,
      0.5,
      1,
      0.5,
      0,
      -0.5,
      -1,
      -0.5,
    ]);
    await tap(messageAt(200, 200)); // definerange 0 1
    await tap(messageAt(200, 260)); // definedomain -1 1
    await play(100);
    final axes = lists().frame.subplots.single;
    expect(axes.range, const PatchPlotAxis(start: 0, end: 1, log: false));
    expect(axes.domain, const PatchPlotAxis(start: -1, end: 1, log: false));
    expect(frames().frame.subplots, hasLength(2), reason: 'two subplots');
    final signal = frames().frame.subplots.first.values;
    expect(signal, hasLength(128));
    expect(signal.reduce(math.max), closeTo(1, 0.01), reason: 'the sine');
    expect(signal.reduce(math.min), closeTo(-1, 0.01));
    // The buffer is filled in the background, in wall-clock time.
    await tap(messageAt(200, 540)); // refer wave
    final plot = gateway
        .enumerate(library.tutorial!.instanceId)
        .objects
        .firstWhere(
          (o) => o.type == '~plot' && o.position == const Offset(60, 720),
        )
        .handleId;
    await waitUntilAsync(
      () => gateway
          .readPlot(library.tutorial!.instanceId, plot)!
          .subplots[1]
          .values
          .any((v) => v > 0.9),
      step: () => loudness(4),
    );
    await play(100);
    final buffer = frames().frame.subplots[1].values;
    expect(buffer.reduce(math.max), closeTo(1, 0.02), reason: 'four cycles');
    expect(buffer.reduce(math.min), closeTo(-1, 0.02));
    await tap(messageAt(200, 600)); // definefilter atodb
    await tap(messageAt(360, 600)); // definerange -60 0
    await play(100);
    final db = frames().frame.subplots[1];
    expect(db.decibels, isTrue);
    expect(db.range, const PatchPlotAxis(start: -60, end: 0, log: false));
    // The engine sends dB, and Phi draws them as sent (#643): the peaks
    // flatten out near the top, every zero crossing a deep notch.
    expect(db.values.reduce(math.max), closeTo(0, 0.1), reason: 'the peaks');
    expect(db.values.reduce(math.min), lessThan(-60), reason: 'the notches');
    final painted = drawnPlotLines(
      find.descendant(
        of: nodeAt('~plot', 60, 720),
        matching: find.byType(PatchPlotGraph),
      ),
    );
    final h = painted.size.height;
    final line = painted.lines[1].getBounds();
    expect(line.top, closeTo(0, h * 0.01), reason: '0 dB at the top');
    expect(line.bottom, greaterThan(h), reason: 'notches off the bottom');
    await tap(messageAt(200, 660)); // definefilter none
    await tap(messageAt(360, 660)); // definerange -1 1
    await play(100);
    final amplitudes = frames().frame.subplots[1];
    expect(amplitudes.decibels, isFalse);
    expect(amplitudes.values.reduce(math.max), closeTo(1, 0.02));
    await close();

    expect(library.tutorial, isNull);
    expect(
      project.registry.childrenOfKind(RegistryKinds.patch).length,
      patchCount,
      reason: 'opening tutorials never touches the project',
    );

    await tester.pumpWidget(const SizedBox());
    await engine.dispose();
    await yse.dispose();
    project.dispose();
    appSettings.dispose();
    session.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
