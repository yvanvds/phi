import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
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

/// End-to-end proof of the **phasor clock analysis tutorials** (issue #613,
/// the objects libYSE 3.2 added that read a 0-1 ramp: `~what`, `~where` and
/// `~stepcounter`) through the real [PhiApp]: real rail navigation, fonts and
/// layout, the real asset bundle and the real patcher engine
/// ([RealPatcherGateway] on an offline libyse session). Only the audio device
/// and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// analysis heading, by searching for its type. The test checks that the
/// notes render, the scope and signal number boxes draw, and nothing
/// overlaps, then plays the patches with real taps: a tutorial is mounted on
/// the offline session's master bus, so rendering blocks and reading the
/// master meter, or the tutorial's boxes, tells whether the user would hear
/// and see what the notes promise. The other analysis slices are
/// `patcher_analysis_tutorials_test.dart` (#585) and
/// `patcher_analysis_events_tutorials_test.dart` (#612).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every phasor clock analysis tutorial opens from the '
      'Tutorials tab and plays the way its notes say', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final scratch = Directory.systemTemp.createTempSync('phi-613-');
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
          newLocationPath: '/projects/analysis-clock.phi',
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

    // The phasor clock objects sit under the analysis heading.
    await searchTutorials(tester, '~what');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.analysis),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(PatchTutorialBrowser.entryKey('~what')), findsOneWidget);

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
    bool shows(String type, double x, double y, String text) => find
        .descendant(of: nodeAt(type, x, y), matching: find.textContaining(text))
        .evaluate()
        .isNotEmpty;

    // What a box holds, and what a ~number shows.
    String held(int box) => gateway.guiValue(inst(), box).trim();
    int count(int box) => int.parse(held(box));
    double shown(int id) => gateway.readSignalNumber(inst(), id)!.value;

    // The blocks where a pluck sets in over the next [ms], counted from the
    // first block rendered: rising past a quarter of the loudest within 16
    // blocks of being below an eighth of it.
    List<int> onsets(double ms) {
      final raw = peaks(blockAt(ms));
      final p = [
        for (var i = 0; i < raw.length; i++)
          i == 0 ? raw[0] : math.max(raw[i], raw[i - 1]),
      ];
      final top = p.reduce(math.max);
      return [
        for (var i = 16; i < p.length; i++)
          if (p[i] > top / 4 &&
              p[i - 1] <= top / 4 &&
              p.sublist(i - 16, i).reduce(math.min) < top / 8)
            i,
      ];
    }

    double blocksPer(double ms) => ms * 48 / System.blockSize;
    // The gaps between [heard] onsets, in whole beats of [beat] ms.
    List<int> beats(List<int> heard, double beat) => [
      for (var i = 1; i < heard.length; i++)
        ((heard[i] - heard[i - 1]) / blocksPer(beat)).round(),
    ];
    // The number a ~number box draws.
    double drawn(double x, double y) => double.parse(
      tester
          .widget<PatchSignalNumberBox>(
            find.descendant(
              of: nodeAt('~number', x, y),
              matching: find.byType(PatchSignalNumberBox),
            ),
          )
          .text,
    );

    // ── ~what ───────────────────────────────────────────────────────────────
    var at = await open(
      '~what',
      slug: 'what',
      notes: 4,
      heading: '~what watches a ramp from 0 to 1',
      scopes: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(200, 500));
    expect(beats(onsets(4100), 250).toSet(), {
      2,
      3,
    }, reason: '3 + 3 + 2: 750 and 500 ms');
    expect(
      loudness(blockAt(1600)),
      closeTo(0.3 * panned, 0.01),
      reason: 'plucks on master',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.widget<PatchScopeScreen>(find.byType(PatchScopeScreen)).trace,
      isNot(isEmpty),
      reason: 'the scope is drawn',
    );
    await tap(messageAt(360, 200)); // 0 0.25 0.5 0.75
    loudness(blockAt(600));
    expect(beats(onsets(4100), 250), everyElement(2), reason: 'even, 500 ms');
    await tap(messageAt(170, 140)); // -0.5
    await tap(messageAt(200, 260)); // triggermode 0
    loudness(blockAt(300));
    expect(loudness(blockAt(2500)), lessThan(1e-4), reason: 'rising only');
    await tap(messageAt(340, 260)); // triggermode 1
    expect(onsets(2100).length, inInclusiveRange(4, 5), reason: 'falling');
    await close();

    // ── ~where ──────────────────────────────────────────────────────────────
    at = await open(
      '~where',
      slug: 'where',
      notes: 4,
      heading: '~where measures a ramp from 0 to 1',
      numbers: 3,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    loudness(blockAt(300));
    expect(shown(at('~number', 340, 380)), closeTo(1000, 3));
    await tester.pump(const Duration(milliseconds: 100));
    expect(drawn(340, 380), closeTo(1000, 3), reason: 'the sum is drawn');
    await tap(messageAt(170, 140)); // 2
    loudness(blockAt(800));
    await tester.pump(const Duration(milliseconds: 100));
    expect(drawn(340, 380), closeTo(500, 1.5), reason: 'cycles of 500 ms');
    final events = at('.i', 60, 680);
    final before = count(events);
    loudness(blockAt(2000));
    expect(
      count(events) - before,
      inInclusiveRange(3, 5),
      reason: '2 a second',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(shows('.i', 60, 680, '${count(events)}'), isTrue, reason: 'drawn');
    await tap(toggleAt(340, 620));
    expect(
      beats(onsets(2100), 500),
      everyElement(1),
      reason: 'a beep before every downbeat',
    );
    expect(
      loudness(blockAt(1000)),
      greaterThan(0.1),
      reason: 'beep and note on master',
    );
    await close();

    // ── ~stepcounter ────────────────────────────────────────────────────────
    at = await open(
      '~stepcounter',
      slug: 'stepcounter',
      notes: 5,
      heading: '~stepcounter counts the jumps in a signal',
      numbers: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    await tap(toggleAt(200, 560));
    final rhythm = beats(onsets(4100), 250);
    expect(rhythm.toSet(), {1, 2, 3}, reason: '2 1 3: $rhythm');
    final steps = <double>{};
    for (var i = 0; i < 30; i++) {
      loudness(blockAt(50));
      steps.add(shown(at('~number', 380, 500)));
    }
    expect(steps, {0, 1, 2}, reason: 'three steps');
    await tester.pump(const Duration(milliseconds: 100));
    expect(drawn(380, 500), isIn([0, 1, 2]), reason: 'the step is drawn');
    await tap(messageAt(310, 200)); // 4
    loudness(blockAt(1100));
    expect(beats(onsets(3100), 250), everyElement(4));
    await tap(messageAt(330, 260)); // direction 1
    loudness(blockAt(300));
    expect(loudness(blockAt(2500)), lessThan(1e-4), reason: 'upward only');
    await tap(messageAt(460, 260)); // direction 2
    expect(onsets(3100).length, greaterThan(1), reason: 'downward');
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
