import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_bang_square.dart';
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

/// End-to-end proof of the **signal arithmetic and comparison tutorials**
/// (issue #586, the objects libYSE 3.2 added: `~!-`, `~!/`, `~%`, `~+=`,
/// `~delta`, `~==`, `~!=`, `~<`, `~<=`, `~>`, `~>=`, `~maximum`, `~minimum`,
/// `~abs`, `~round`, `~trunc`, `~pong`, `~phasewrap` and `~scale`) through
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

  testWidgets('patcher: every signal arithmetic and comparison tutorial opens '
      'from the Tutorials tab and works the way its notes say', (tester) async {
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
          newLocationPath: '/projects/signal-math.phi',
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
    await searchTutorials(tester, '~pong');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.math),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(PatchTutorialBrowser.entryKey('~pong')), findsOneWidget);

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
    Finder buttonAt(double x, double y) => find.descendant(
      of: nodeAt('.b', x, y),
      matching: find.byType(PatchBangSquare),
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
      required int numbers,
      required int scopes,
    }) async {
      await open(
        type,
        slug: slug,
        notes: 4,
        heading: heading,
        scopes: scopes,
        numbers: numbers,
      );
      await close();
    }

    // ── ~!- ~!/ ~% ~+= ~delta ──────────────────────────────────────────────
    const arithmetic = 'one undoes the other';
    var at = await open(
      '~!-',
      slug: 'signal-arithmetic',
      notes: 4,
      heading: arithmetic,
      scopes: 1,
      numbers: 5,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final ops = [
      for (final x in [60.0, 200.0, 330.0]) at('~number', x, 320),
    ];
    var got = await answers(60, 140, ops); // 4
    expect(got, [-3, 0.25, 1], reason: '1 - 4, 1 / 4, 4 % 3');
    got = await answers(390, 140, ops); // 0
    expect(got, [1, 0, 0], reason: '1 / 0 gives 0');
    final count = at('~number', 60, 540);
    final slope = at('~number', 200, 600);
    await tap(messageAt(60, 420)); // 1
    loudness(blockAt(1000));
    // A second's count, less up to one 100 ms update of the box.
    expect(shown(count), inInclusiveRange(42000, 48000), reason: 'a second');
    expect(shown(slope), 1);
    await tap(messageAt(170, 420)); // 0
    loudness(blockAt(200));
    final held = shown(count);
    loudness(blockAt(300));
    expect(shown(count), held, reason: 'it holds');
    expect(shown(slope), 0);
    await tap(buttonAt(280, 420));
    loudness(blockAt(200));
    expect(shown(count), 0, reason: 'reset');
    await tap(toggleAt(60, 680));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'plucks');
    await tap(messageAt(420, 680)); // 4
    loudness(blockAt(100));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'four a second');
    await scopesDrawn();
    await close();
    for (final type in ['~!/', '~%', '~+=', '~delta']) {
      await opensAs(
        type,
        'signal-arithmetic',
        heading: arithmetic,
        numbers: 5,
        scopes: 1,
      );
    }

    // ── ~== ~!= ~< ~<= ~> ~>= ~maximum ~minimum ────────────────────────────
    const comparison = 'a signal that switches';
    at = await open(
      '~<',
      slug: 'signal-comparison',
      notes: 4,
      heading: comparison,
      scopes: 2,
      numbers: 6,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    final answersOf = [
      for (final x in [60.0, 150.0, 240.0, 330.0, 420.0, 510.0])
        at('~number', x, 340),
    ];
    got = await answers(280, 160, answersOf); // 5.05
    expect(got, [1, 1, 0, 0, 1, 1], reason: '5.05 against 5');
    got = await answers(60, 160, answersOf); // 3
    expect(got, [0, 1, 1, 1, 0, 0], reason: '3 against 5');
    final pulse = at('~scope', 330, 540);
    await tap(toggleAt(60, 420));
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'a square wave');
    expect(share(pulse, 0.5), closeTo(0.5, 0.03));
    await tap(messageAt(310, 420)); // 0.25
    expect(share(pulse, 0.5), closeTo(0.25, 0.03), reason: 'narrower');
    await tap(toggleAt(60, 420));
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    final cut = at('~scope', 420, 980);
    await tap(toggleAt(60, 860));
    await tap(messageAt(200, 920)); // 0.3
    loudness(blockAt(1500));
    var t = gateway.readScope(inst(), cut)!;
    expect(t.first.reduce(math.min), closeTo(0, 1e-4), reason: 'upper half');
    expect(t.second.reduce(math.max), closeTo(0.3, 1e-4), reason: 'cut flat');
    expect(level(), closeTo(0.3 * 0.2 * panned, 0.002));
    await scopesDrawn();
    await close();
    for (final type in [
      '~==',
      '~!=',
      '~<=',
      '~>',
      '~>=',
      '~maximum',
      '~minimum',
    ]) {
      await opensAs(
        type,
        'signal-comparison',
        heading: comparison,
        numbers: 6,
        scopes: 2,
      );
    }

    // ── ~abs ~round ~trunc ──────────────────────────────────────────────────
    const rounding = 'so these give it steps';
    at = await open(
      '~round',
      slug: 'signal-rounding',
      notes: 4,
      heading: rounding,
      scopes: 2,
      numbers: 4,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    final rounded = [
      for (final x in [60.0, 150.0, 240.0, 330.0]) at('~number', x, 320),
    ];
    got = await answers(60, 140, rounded); // -1.7
    for (final (i, want) in [1.7, -1.0, -2.0, -1.5].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: '-1.7: $got');
    }
    await tap(messageAt(330, 200)); // nearest 0
    got = await answers(60, 140, rounded);
    expect(got[3], closeTo(-2, 1e-4), reason: 'rounded down');
    await tap(messageAt(440, 200)); // nearest 1
    final stairs = at('~scope', 330, 520);
    await tap(toggleAt(60, 400));
    expect(level(), closeTo(0.2 * panned, 0.003));
    await tap(messageAt(310, 400)); // 0.5
    loudness(blockAt(100));
    t = gateway.readScope(inst(), stairs)!;
    expect({...t.first, ...t.second}, {-1, -0.5, 0, 0.5, 1}, reason: 'steps');
    await tap(toggleAt(60, 400));
    loudness(blockAt(100));
    await tap(toggleAt(60, 780));
    expect(level(), closeTo(0.5 * 0.4 * panned, 0.003), reason: 'humps');
    await scopesDrawn();
    await close();
    for (final type in ['~abs', '~trunc']) {
      await opensAs(
        type,
        'signal-rounding',
        heading: rounding,
        numbers: 4,
        scopes: 2,
      );
    }

    // ── ~pong ~phasewrap ~scale ─────────────────────────────────────────────
    const ranges = 'wraps an angle in radians';
    at = await open(
      '~pong',
      slug: 'signal-ranges',
      notes: 4,
      heading: ranges,
      scopes: 1,
      numbers: 5,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    final kept = [
      for (final x in [60.0, 170.0, 280.0, 390.0]) at('~number', x, 360),
    ];
    got = await answers(390, 180, kept); // 7
    for (final (i, want) in [1.0, 0.0, 1.0, 7 - 2 * math.pi].indexed) {
      expect(got[i], closeTo(want, 1e-4), reason: '7: $got');
    }
    final folded = at('~scope', 330, 620);
    await tap(toggleAt(60, 440));
    expect(level(), closeTo(0.2 * panned, 0.003));
    // A trace is 1024 samples, 2.35 cycles of 110 Hz.
    final plain = inInclusiveRange(2, 3);
    expect(crossings(folded), plain, reason: 'a sine');
    await tap(messageAt(420, 440)); // 4
    expect(crossings(folded), greaterThan(6), reason: 'folded over');
    expect(level(), closeTo(0.2 * panned, 0.003), reason: 'kept in range');
    await tap(messageAt(420, 500)); // mode clip
    expect(crossings(folded), plain, reason: 'clipped');
    await tap(toggleAt(60, 440));
    loudness(blockAt(100));
    final hz = at('~number', 330, 1060);
    await tap(toggleAt(60, 880));
    await tap(messageAt(370, 880)); // 3
    final sweep = <double>[];
    for (var i = 0; i < 40; i++) {
      loudness(blockAt(100));
      sweep.add(shown(hz));
    }
    expect(sweep.reduce(math.min), closeTo(200, 1));
    expect(sweep.reduce(math.max), closeTo(800, 1));
    expect(sweep.where((v) => v < 500).length, greaterThan(25), reason: 'low');
    await scopesDrawn();
    await close();
    for (final type in ['~phasewrap', '~scale']) {
      await opensAs(
        type,
        'signal-ranges',
        heading: ranges,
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
