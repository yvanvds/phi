import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_level_meter.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_toggle_square.dart';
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
import '../test/surfaces/patcher/test_support/open_tutorial_by_search.dart';

/// End-to-end proof of the **signal math function tutorials** (issue #618,
/// the objects libYSE 3.2 added: `~cos`, `~cosx`, `~sinx`, `~tanx`, `~asin`,
/// `~acos`, `~atan`, `~atan2`, `~sinh`, `~cosh`, `~tanh`, `~asinh`, `~acosh`,
/// `~atanh`, `~pow`, `~sqrt` and `~log`) through
/// the real [PhiApp]: real rail navigation, fonts and layout, the real asset
/// bundle and the real patcher engine ([RealPatcherGateway] on an offline
/// libyse session). Only the audio device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the math
/// heading, by searching for each type it covers. The test checks that the
/// notes render, the scopes and signal number boxes draw, and nothing
/// overlaps, then plays the patches with real taps: a tutorial is mounted on
/// the offline session's master bus, so rendering a few blocks and reading
/// the tutorial's signal number boxes and scopes, or the master meter, tells
/// whether the user would see and hear what the notes promise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every signal math function tutorial opens from the '
      'Tutorials tab and works the way its notes say', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final yse = FakeYseGateway();
    final gateway = RealPatcherGateway();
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
          newLocationPath: '/projects/signal-functions.phi',
        ),
        autoStartProject: true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.patcher));
    await tester.pumpAndSettle();
    // The first visit leaves the new project's empty patch empty and stopped
    // (#523): nothing is mounted, and master stays silent, so the meter below
    // hears only the tutorials.
    expect(engine.patcher.graph.nodes, isEmpty);
    expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);

    await tester.tap(
      find.byKey(PatcherPalette.tabKey(PatcherPaletteTab.tutorials)),
    );
    await tester.pumpAndSettle();

    // The signal math objects sit under the math heading.
    await searchTutorials(tester, '~atan2');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.math),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(PatchTutorialBrowser.entryKey('~atan2')), findsOneWidget);

    final library = engine.patchLibrary;
    final patchCount = project.registry
        .childrenOfKind(RegistryKinds.patch)
        .length;

    // ── Listening on master ─────────────────────────────────────────────────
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
    double level() {
      loudness(100);
      return loudness(100);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();
    // A patch reaches each side of the master at √½ of its level.
    const panned = math.sqrt1_2;

    // ── Opening a tutorial ──────────────────────────────────────────────────
    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug, the notes and the layout. Returns a lookup of objects by type and
    // position.
    Future<int Function(String, double, double)> open(
      String type, {
      required String slug,
      required int notes,
      required String heading,
      int meters = 0,
      int scopes = 0,
      int numbers = 0,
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
      expect(find.byType(PatchLevelMeter), findsNWidgets(meters));
      expect(find.byType(PatchScopeScreen), findsNWidgets(scopes));
      expect(find.byType(PatchSignalNumberBox), findsNWidgets(numbers));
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
      loudness(20);
      final graph = gateway.enumerate(tutorial.instanceId);
      return (String t, double x, double y) => graph.objects
          .firstWhere((o) => o.type == t && o.position == Offset(x, y))
          .handleId;
    }

    int inst() => library.tutorial!.instanceId;

    // A section below the fold is panned into view first (#650).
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
    // What a ~number shows.
    double shown(int id) => gateway.readSignalNumber(inst(), id)!.value;

    // The share of a scope's points above [threshold], averaged over ten
    // traces 100 ms apart: a trace need not hold whole cycles.
    double share(int scope, double threshold) {
      var sum = 0.0;
      for (var i = 0; i < 10; i++) {
        loudness(blockAt(100));
        final t = gateway.readScope(inst(), scope)!;
        sum += t.second.where((v) => v > threshold).length / t.second.length;
      }
      return sum / 10;
    }

    // How often a scope's trace crosses 0 going up.
    int crossings(int scope) {
      loudness(blockAt(100));
      final t = gateway.readScope(inst(), scope)!;
      var n = 0;
      for (var i = 1; i < t.first.length; i++) {
        final a = (t.first[i - 1] + t.second[i - 1]) / 2;
        final b = (t.first[i] + t.second[i]) / 2;
        if (a < 0 && b >= 0) n++;
      }
      return n;
    }

    // Taps the message box at ([x], [y]) and reads [boxes] once the signal
    // number boxes, which update every 100 ms, have caught up.
    Future<List<double>> answers(double x, double y, List<int> boxes) async {
      await tap(messageAt(x, y));
      loudness(blockAt(150));
      return [for (final b in boxes) shown(b)];
    }

    Future<void> scopesDrawn() async {
      await tester.pump(const Duration(milliseconds: 100));
      for (final e in find.byType(PatchScopeScreen).evaluate()) {
        expect(
          (e.widget as PatchScopeScreen).trace,
          isNot(isEmpty),
          reason: 'the scope is drawn',
        );
      }
    }

    // Opens [type]'s tutorial and checks it is [slug], then closes it.
    Future<void> opensAs(
      String type,
      String slug, {
      required String heading,
      required int notes,
      required int numbers,
      required int scopes,
    }) async {
      await open(
        type,
        slug: slug,
        notes: notes,
        heading: heading,
        scopes: scopes,
        numbers: numbers,
      );
      await close();
    }

    // ── ~cos ~cosx ~sinx ~tanx ──────────────────────────────────────────────
    const trig = 'where one turn is 2 pi';
    var at = await open(
      '~cosx',
      slug: 'signal-trig',
      notes: 4,
      heading: trig,
      scopes: 3,
      numbers: 4,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    final trigOps = [
      for (final x in [60.0, 150.0, 240.0, 330.0]) at('~number', x, 340),
    ];
    var got = await answers(170, 160, trigOps); // 0.5
    for (final (i, want) in [
      -1.0,
      math.cos(0.5),
      math.sin(0.5),
      math.tan(0.5),
    ].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: 'half a turn or 0.5: $got');
    }
    got = await answers(390, 160, trigOps); // 3.14159
    for (final (i, want) in [
      math.cos(2 * math.pi * 3.14159),
      -1.0,
      0.0,
      0.0,
    ].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: 'pi: $got');
    }
    final cosx = at('~scope', 330, 600);
    await tap(toggleAt(60, 420));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'a cosine');
    // A trace is 1024 samples, 4.7 cycles of 220 Hz.
    expect(crossings(cosx), inInclusiveRange(4, 5));
    await tap(messageAt(420, 420)); // 12.5664
    expect(crossings(cosx), inInclusiveRange(9, 10), reason: 'an octave up');
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(toggleAt(60, 420));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    final sinx = at('~scope', 330, 1060);
    await tap(toggleAt(60, 880));
    expect(level(), closeTo(math.sin(1) * 0.2 * panned, 0.003));
    await tap(messageAt(420, 880)); // 6
    expect(crossings(sinx), inInclusiveRange(12, 16), reason: 'folded over');
    expect(level(), closeTo(0.2 * panned, 0.003));
    await scopesDrawn();
    await close();
    for (final type in ['~cos', '~sinx', '~tanx']) {
      await opensAs(
        type,
        'signal-trig',
        heading: trig,
        notes: 4,
        numbers: 4,
        scopes: 3,
      );
    }

    // ── ~asin ~acos ~atan ~atan2 ────────────────────────────────────────────
    const inverse = 'all the way round from -pi to pi';
    at = await open(
      '~atan2',
      slug: 'signal-inverse-trig',
      notes: 4,
      heading: inverse,
      scopes: 1,
      numbers: 5,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final arcs = [
      for (final x in [60.0, 150.0, 240.0]) at('~number', x, 340),
    ];
    got = await answers(390, 160, arcs); // 2
    for (final (i, want) in [math.pi / 2, 0.0, math.atan(2)].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: '2, clamped: $got');
    }
    final radians = at('~number', 60, 600);
    final degrees = at('~number', 200, 660);
    await tap(messageAt(60, 420)); // y 1
    await tap(messageAt(420, 480)); // x -1
    loudness(blockAt(150));
    expect(shown(radians), closeTo(3 * math.pi / 4, 1e-4), reason: '(-1, 1)');
    expect(shown(degrees), closeTo(135, 1e-3));
    final triangle = at('~scope', 330, 940);
    await tap(toggleAt(60, 760));
    expect(level(), closeTo(0.2 * panned, 0.003));
    // A sine spends 14 % of its time above 0.9, a triangle 5 %.
    expect(share(triangle, 0.9), lessThan(0.1), reason: 'a triangle');
    await tap(messageAt(420, 760)); // 2
    expect(share(triangle, 0.9), greaterThan(0.3), reason: 'flat tips');
    await scopesDrawn();
    await close();
    for (final type in ['~asin', '~acos', '~atan']) {
      await opensAs(
        type,
        'signal-inverse-trig',
        heading: inverse,
        notes: 4,
        numbers: 5,
        scopes: 1,
      );
    }

    // ── ~sinh ~cosh ~tanh ~asinh ~acosh ~atanh ──────────────────────────────
    const hyperbolic = 'a smooth soft clipper';
    at = await open(
      '~tanh',
      slug: 'signal-hyperbolic',
      notes: 3,
      heading: hyperbolic,
      scopes: 1,
      numbers: 6,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final curves = [
      for (final x in [60.0, 150.0, 240.0, 330.0, 420.0, 510.0])
        at('~number', x, 340),
    ];
    got = await answers(390, 160, curves); // 3
    for (final (i, want) in [
      10.01787,
      10.06766,
      0.99505,
      1.81845,
      1.76275,
      8.66434,
    ].indexed) {
      expect(got[i], closeTo(want, 1e-3), reason: '3: $got');
    }
    final clipped = at('~scope', 330, 540);
    await tap(toggleAt(60, 420));
    expect(level(), closeTo(0.76159 * 0.2 * panned, 0.003), reason: 'gentle');
    await tap(messageAt(420, 420)); // 10
    // Above 0.99 two fifths of the time: nearly square.
    expect(share(clipped, 0.99), greaterThan(0.35), reason: 'nearly square');
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'held under 1');
    await scopesDrawn();
    await close();
    for (final type in ['~sinh', '~cosh', '~asinh', '~acosh', '~atanh']) {
      await opensAs(
        type,
        'signal-hyperbolic',
        heading: hyperbolic,
        notes: 3,
        numbers: 6,
        scopes: 1,
      );
    }

    // ── ~pow ~sqrt ~log ─────────────────────────────────────────────────────
    const powers = 'base e unless an argument names another';
    at = await open(
      '~pow',
      slug: 'signal-powers',
      notes: 4,
      heading: powers,
      scopes: 1,
      numbers: 5,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    final roots = [
      for (final x in [60.0, 150.0, 240.0, 330.0]) at('~number', x, 320),
    ];
    got = await answers(390, 140, roots); // 10
    for (final (i, want) in [math.sqrt(10), math.ln10, 1.0, 1024.0].indexed) {
      expect(got[i], closeTo(want, 1e-3), reason: '10: $got');
    }
    got = await answers(60, 140, roots); // -1
    for (final (i, want) in [0.0, 0.0, 0.0, 0.5].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: '-1: $got');
    }
    await tap(toggleAt(60, 400));
    await tap(messageAt(420, 400)); // 3
    loudness(blockAt(200));
    final fade = peaks(blockAt(2000));
    final top = fade.reduce(math.max);
    expect(top, closeTo(0.2 * panned, 0.003));
    expect(
      fade.reduce((a, b) => a + b) / fade.length / top,
      closeTo(1 / 4, 0.02),
      reason: 'a pluck: the ramp cubed averages a quarter',
    );
    await tap(toggleAt(60, 400));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    final hz = at('~number', 330, 1180);
    await tap(toggleAt(60, 880));
    expect(level(), closeTo(0.2 * panned, 0.003));
    final sweep = <double>[];
    for (var i = 0; i < 40; i++) {
      loudness(blockAt(100));
      sweep.add(shown(hz));
    }
    expect(sweep.reduce(math.min), inInclusiveRange(219.9, 240));
    expect(sweep.reduce(math.max), inInclusiveRange(840, 880.1));
    expect(
      sweep.where((v) => v < 440).length,
      inInclusiveRange(17, 23),
      reason: 'the first octave takes half the sweep',
    );
    await scopesDrawn();
    await close();
    for (final type in ['~sqrt', '~log']) {
      await opensAs(
        type,
        'signal-powers',
        heading: powers,
        notes: 4,
        numbers: 5,
        scopes: 1,
      );
    }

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
