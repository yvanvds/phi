import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_list_box.dart';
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

/// End-to-end proof of the **analysis event tutorials** (issue #612, the
/// objects libYSE 3.2 added that turn a signal into events, and `~capture`:
/// `~fzero`, `~zerox`, `~edge`, `~change`, `~thresh`, `~spike` and
/// `~capture`) through the real [PhiApp]: real rail navigation, fonts and
/// layout, the real asset bundle and the real patcher engine
/// ([RealPatcherGateway] on an offline libyse session, with a scratch folder
/// of its own for the file `~capture` writes). Only the audio device and MIDI
/// are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// analysis heading, by searching for each type it covers. The test checks
/// that the notes render, the scopes, signal number boxes and list boxes draw,
/// and nothing overlaps, then plays the patches with real taps: a tutorial is
/// mounted on the offline session's master bus, so rendering blocks and
/// reading the tutorial's boxes, or the master meter, tells whether the user
/// would see and hear what the notes promise. The first analysis slice is
/// `patcher_analysis_tutorials_test.dart` (#585).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every analysis event tutorial opens from the '
      'Tutorials tab and reports the way its notes say', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final scratch = Directory.systemTemp.createTempSync('phi-612-');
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
          newLocationPath: '/projects/analysis-events.phi',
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

    // The event objects sit under the analysis heading.
    await searchTutorials(tester, '~fzero');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.analysis),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(PatchTutorialBrowser.entryKey('~fzero')), findsOneWidget);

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
      int scopes = 0,
      int numbers = 0,
      int lists = 0,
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
      expect(find.byType(PatchListBox), findsNWidgets(lists));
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
    double number(int box) => double.parse(held(box));
    int count(int box) => int.parse(held(box));
    double shown(int id) => gateway.readSignalNumber(inst(), id)!.value;

    // ── ~fzero ──────────────────────────────────────────────────────────────
    var at = await open(
      '~fzero',
      slug: 'fzero',
      notes: 5,
      heading: '~fzero looks at the last 2048 samples',
      lists: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final pitch = at('.f', 60, 680);
    loudness(blockAt(200));
    expect(number(pitch), closeTo(220, 0.01));
    expect(number(at('.f', 160, 680)), closeTo(0.5, 1e-4));
    final notes = at('.i', 260, 800);
    final before = count(notes);
    await tap(messageAt(170, 140)); // 330
    loudness(blockAt(100));
    expect(number(pitch), closeTo(330, 0.01));
    expect(count(notes), before + 1, reason: 'a new note');
    await tap(messageAt(440, 200)); // 2: the sawtooth
    loudness(blockAt(100));
    expect(number(pitch), closeTo(330, 0.2), reason: 'the saw reads its note');
    await tap(toggleAt(60, 740));
    expect(level(), closeTo(0.5 * 0.2 * panned, 0.003));
    await tap(messageAt(200, 560)); // onsetlist 1
    await tap(messageAt(60, 140)); // 220
    loudness(blockAt(100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(shows('.l', 360, 680, '220'), isTrue, reason: 'the onset list');
    await close();

    // ── ~zerox ──────────────────────────────────────────────────────────────
    at = await open(
      '~zerox',
      slug: 'zerox',
      notes: 4,
      heading: '~zerox counts how many times a signal changes sign',
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final crossings = at('~number', 60, 400);
    loudness(blockAt(200));
    expect(shown(crossings), 2);
    await tap(messageAt(170, 140)); // 1500
    loudness(blockAt(200));
    expect(shown(crossings), 8);
    await tester.pump(const Duration(milliseconds: 100));
    expect(shows('~number', 60, 400, '8'), isTrue, reason: 'drawn');
    await tap(toggleAt(200, 400));
    expect(level(), closeTo(0.2 * panned, 1e-3), reason: 'the clicks');
    await close();

    // ── ~edge / ~spike ──────────────────────────────────────────────────────
    at = await open(
      '~edge',
      slug: 'edge-spike',
      notes: 5,
      heading: '~edge turns the switching of a signal into messages',
    );
    final on = at('.i', 60, 380);
    final off = at('.i', 200, 380);
    await tap(toggleAt(60, 140));
    loudness(2);
    expect([count(on), count(off)], [1, 0]);
    await tap(toggleAt(60, 140));
    loudness(2);
    expect([count(on), count(off)], [1, 1]);
    await tester.pump(const Duration(milliseconds: 100));
    expect(shows('.i', 200, 380, '1'), isTrue, reason: 'the count is drawn');
    await close();

    at = await open(
      '~spike',
      slug: 'edge-spike',
      notes: 5,
      heading: '~edge turns the switching of a signal into messages',
    );
    final interval = at('.f', 60, 700);
    loudness(blockAt(500));
    expect(number(interval), closeTo(125, 0.05));
    await tap(messageAt(310, 580)); // 200
    loudness(blockAt(800));
    expect(number(interval), closeTo(250, 0.05), reason: 'every other pulse');
    await close();

    // ── ~thresh ─────────────────────────────────────────────────────────────
    at = await open(
      '~thresh',
      slug: 'sig-thresh',
      notes: 3,
      heading: '~thresh is a Schmitt trigger',
    );
    final schmitt = at('.i', 60, 560);
    final plain = at('.i', 330, 560);
    await tap(messageAt(200, 440)); // 0
    loudness(blockAt(3000));
    expect(count(schmitt), inInclusiveRange(2, 4), reason: 'once a second');
    expect(count(plain), greaterThan(4 * count(schmitt)), reason: 'chatter');
    await tap(messageAt(330, 260)); // 0.2 0.2
    await tap(messageAt(200, 440)); // 0
    loudness(blockAt(3000));
    expect(count(schmitt), greaterThan(12), reason: 'it chatters too');
    await close();

    // ── ~change ─────────────────────────────────────────────────────────────
    at = await open(
      '~change',
      slug: 'sig-change',
      notes: 4,
      heading: '~change compares each sample with the one before it',
      scopes: 1,
      numbers: 1,
    );
    final direction = at('~number', 60, 400);
    await tap(messageAt(60, 140)); // 1 2000
    loudness(blockAt(500));
    expect(shown(direction), 1, reason: 'rising');
    loudness(blockAt(2000));
    expect(shown(direction), 0, reason: 'held');
    await tap(messageAt(500, 140)); // 2
    loudness(blockAt(1000));
    final square = gateway.readScope(inst(), at('~scope', 200, 400))!;
    expect(square.first.reduce(math.min), -1);
    expect(square.second.reduce(math.max), 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.widget<PatchScopeScreen>(find.byType(PatchScopeScreen)).trace,
      isNot(isEmpty),
      reason: 'the scope is drawn',
    );
    await close();

    // ── ~capture ────────────────────────────────────────────────────────────
    at = await open(
      '~capture',
      slug: 'sig-capture',
      notes: 4,
      heading: '~capture stores the samples of a signal',
      lists: 3,
    );
    loudness(blockAt(200));
    await tap(messageAt(60, 400)); // dump
    loudness(1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(held(at('.l', 60, 520)).split(RegExp(r'\s+')), [
      for (var i = 0; i < 8; i++) '$i.',
    ]);
    expect(shows('.l', 60, 520, '0. 1. 2.'), isTrue, reason: 'drawn');
    expect(count(at('.i', 500, 520)), 8);
    final file = File(path.join(scratch.path, 'capture.txt'));
    await tap(messageAt(170, 600)); // write capture.txt
    await waitUntilAsync(
      () => file.existsSync() && file.readAsLinesSync().length == 8,
      step: () => loudness(1),
    );
    expect(file.readAsLinesSync(), hasLength(8), reason: 'written');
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
