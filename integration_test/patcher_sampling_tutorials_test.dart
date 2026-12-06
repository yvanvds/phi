import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/design/widgets/patcher/patch_signal_number_box.dart';
import 'package:phi/design/widgets/patcher/patch_toggle_square.dart';
import 'package:phi/design/widgets/patcher/patch_waveform_display.dart';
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
import '../test/surfaces/patcher/test_support/open_tutorial_by_search.dart';

/// End-to-end proof of the **sampling tutorials** (issue #583, the buffer
/// objects libYSE 3.2 added that work in memory) through the real [PhiApp]:
/// real rail navigation, fonts and layout, the real asset bundle and the real
/// patcher engine ([RealPatcherGateway] on an offline libyse session, its
/// tutorial files in a temp folder of this test's own). Only the audio device
/// and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// sampling heading, by searching for each type it covers. The test checks
/// that the notes render, the waveform view, scopes and number boxes draw,
/// and nothing overlaps, then plays the patches with real taps and listens on
/// master: a tutorial is mounted on the offline session's master bus, so
/// rendering a few blocks and reading the master meter, or the tutorial's own
/// displays, tells whether the user would hear what the notes promise. A
/// buffer is filled, recorded or saved in the background, in wall-clock time,
/// so those steps render with real pauses.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every sampling tutorial opens from the Tutorials tab '
      'and sounds on master the way its notes say', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final scratch = Directory.systemTemp.createTempSync('phi-583-');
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
          newLocationPath: '/projects/sampling.phi',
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

    // The sampling objects sit under the sampling heading.
    await searchTutorials(tester, '~groove');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.sampling),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(PatchTutorialBrowser.entryKey('~groove')),
      findsOneWidget,
    );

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
    // The loudest master peak once a change has settled: the amplitude of a
    // steady tone.
    double level([int blocks = 100]) {
      loudness(100);
      return loudness(blocks);
    }

    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();

    // ── Opening a tutorial ──────────────────────────────────────────────────
    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug, the notes and the layout. Returns a lookup of objects by type and
    // position.
    Future<int Function(String, double, double)> open(
      String type, {
      required String slug,
      required int notes,
      required String heading,
      int waveforms = 0,
      int scopes = 0,
      int numbers = 0,
      int signalNumbers = 0,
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
      expect(find.byType(PatchWaveformDisplay), findsNWidgets(waveforms));
      expect(find.byType(PatchScopeScreen), findsNWidgets(scopes));
      // A ~number draws a number box too.
      expect(
        find.byType(PatchNumberBox),
        findsNWidgets(numbers + signalNumbers),
      );
      expect(find.byType(PatchSignalNumberBox), findsNWidgets(signalNumbers));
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
      for (var i = 0; i < 5000; i++) {
        if (gateway.isSourceReady(tutorial.instanceId)) break;
        System.instance
          ..renderOffline(1)
          ..update();
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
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
      await tester.ensureVisible(f);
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

    // A mono patch reaches master through the pan law.
    const panned = math.sqrt1_2;

    // Background work — a buffer message, a file, a buffer filled at load —
    // runs on worker threads in wall-clock time: render with real pauses
    // until [done] holds.
    Future<void> settle(bool Function() done, {required String reason}) async {
      for (var i = 0; i < 3000 && !done(); i++) {
        loudness(1);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(done(), isTrue, reason: reason);
    }

    Future<void> pause(int ms) async {
      for (var i = 0; i < ms; i++) {
        loudness(1);
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    }

    // The loudest sample of the columns a waveform view draws.
    double drawnPeak() {
      final view = tester
          .widget<PatchWaveformDisplay>(find.byType(PatchWaveformDisplay))
          .view;
      return [
        ...view.maxima,
        ...view.minima.map((v) => -v),
      ].fold(0.0, math.max);
    }

    // What the node at ([x], [y]) shows on the canvas.
    bool shows(String type, double x, double y, String text) => find
        .descendant(of: nodeAt(type, x, y), matching: find.textContaining(text))
        .evaluate()
        .isNotEmpty;

    // The newest trace of a ~scope on the canvas is drawn.
    Future<void> expectScopesDrawn() async {
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester
            .widgetList<PatchScopeScreen>(find.byType(PatchScopeScreen))
            .every((s) => !s.trace.isEmpty),
        isTrue,
        reason: 'the scopes are drawn',
      );
    }

    // ── ~buffer / ~info ─────────────────────────────────────────────────────
    var at = await open(
      '~buffer',
      slug: 'buffer-info',
      notes: 6,
      heading: '~buffer holds audio samples under a name',
      waveforms: 1,
      numbers: 3,
    );
    expect(loudness(), lessThan(1e-4));
    await tester.pump(const Duration(milliseconds: 100));
    expect(drawnPeak(), 0, reason: 'a second of silence');
    await tap(messageAt(200, 140)); // fill sin 220
    final view = at('~waveform', 60, 560);
    await settle(
      () =>
          gateway.readWaveform(inst(), view)!.maxima.fold(0.0, math.max) > 0.99,
      reason: 'filled',
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(drawnPeak(), closeTo(1, 0.01), reason: 'the view draws the sine');
    await tap(messageAt(60, 700)); // 1
    expect(loudness(blockAt(900)), closeTo(0.3 * panned, 0.002));
    // Saved to the tutorial's scratch folder, and read back into ~info.
    await tap(messageAt(200, 320)); // write tone.wav
    final file = File(path.join(scratch.path, 'tone.wav'));
    await settle(
      () => file.existsSync() && file.lengthSync() > 50000,
      reason: 'written to the scratch folder',
    );
    await pause(100);
    await tap(messageAt(440, 140)); // clear
    await tap(messageAt(330, 320)); // read tone.wav
    await settle(
      () => gateway.guiValue(inst(), at('.l', 400, 840)).contains('tone.wav'),
      reason: 'read back',
    );
    await tester.pump(const Duration(milliseconds: 200));
    expect(shows('.l', 400, 840, 'tone.wav'), isTrue, reason: 'the file name');
    expect(shows('.f', 400, 780, '48000'), isTrue, reason: 'the rate');
    expect(shows('.f', 480, 780, '1000'), isTrue, reason: 'the length');
    await close();
    at = await open(
      '~info',
      slug: 'buffer-info',
      notes: 6,
      heading: '~buffer holds audio samples under a name',
      waveforms: 1,
      numbers: 3,
    );
    await close();

    // ── ~play ───────────────────────────────────────────────────────────────
    at = await open(
      '~play',
      slug: 'play',
      notes: 5,
      heading: '~play plays the buffer of its name',
      numbers: 1,
    );
    await pause(300); // the buffer fills on load
    expect(loudness(), lessThan(1e-4), reason: 'starts stopped');
    await tap(messageAt(280, 400)); // start 0 500
    expect(loudness(blockAt(100)), closeTo(0.3 * panned, 0.003));
    loudness(blockAt(500));
    expect(loudness(), lessThan(1e-4), reason: 'half a second');
    await tester.pump(const Duration(milliseconds: 100));
    expect(shows('.i', 240, 780, '1'), isTrue, reason: 'the end counted');
    await tap(messageAt(170, 840)); // 1000 4000, through ~line
    loudness(blockAt(100));
    expect(loudness(blockAt(200)), closeTo(0.3 * panned, 0.01));
    await close();

    // ── ~record ─────────────────────────────────────────────────────────────
    at = await open(
      '~record',
      slug: 'record',
      notes: 4,
      heading: '~record writes the signal in its left inlet',
      signalNumbers: 1,
    );
    expect(loudness(), lessThan(1e-4));
    await tap(messageAt(200, 140)); // 1
    loudness(blockAt(1000));
    expect(
      gateway.readSignalNumber(inst(), at('~number', 60, 620))!.value,
      closeTo(0.5, 0.06),
      reason: 'half way through the take',
    );
    loudness(blockAt(1100));
    expect(loudness(), lessThan(1e-4), reason: 'only the playback sounds');
    await tap(messageAt(60, 680)); // 1, ~play take
    expect(loudness(blockAt(500)), closeTo(0.5 * 0.3 * panned, 0.003));
    await close();

    // ── ~groove / ~phasegroove ──────────────────────────────────────────────
    at = await open(
      '~groove',
      slug: 'groove-phasegroove',
      notes: 6,
      heading: '~groove plays the buffer of its name at the speed',
      signalNumbers: 2,
    );
    await pause(300);
    expect(loudness(), lessThan(1e-4), reason: 'speed 0');
    await tap(messageAt(310, 520)); // loop 1
    await tap(messageAt(60, 400)); // 1
    loudness(blockAt(1500));
    expect(
      loudness(blockAt(1000)),
      closeTo(0.3 * panned, 0.003),
      reason: 'round the loop',
    );
    await tap(messageAt(310, 460)); // stop
    loudness(4);
    expect(loudness(), lessThan(1e-4));
    await close();
    at = await open(
      '~phasegroove',
      slug: 'groove-phasegroove',
      notes: 6,
      heading: '~groove plays the buffer of its name at the speed',
      signalNumbers: 2,
    );
    await pause(300);
    await tap(messageAt(170, 780)); // 1 Hz
    expect(loudness(blockAt(1000)), closeTo(0.3 * panned, 0.003));
    loudness(blockAt(250));
    final sync = gateway.readSignalNumber(inst(), at('~number', 200, 1020))!;
    expect(sync.value, inInclusiveRange(0, 1));
    await close();

    // ── ~peek / ~index / ~poke ──────────────────────────────────────────────
    at = await open(
      '~peek',
      slug: 'peek-index-poke',
      notes: 4,
      heading: '~buffer steps holds eight samples here',
      numbers: 3,
      signalNumbers: 1,
    );
    await pause(300);
    for (final y in [320.0, 380.0]) {
      for (final x in [60.0, 170.0, 280.0, 390.0]) {
        await tap(messageAt(x, y));
      }
    }
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(200, 820));
    expect(loudness(blockAt(500)), closeTo(0.2 * panned, 0.002));
    final steps = <double>{};
    for (var i = 0; i < 16; i++) {
      loudness(blockAt(125));
      steps.add(
        gateway.readSignalNumber(inst(), at('~number', 200, 760))!.value,
      );
    }
    expect(steps, {220.0, 330.0, 440.0, 550.0, 660.0}, reason: 'the melody');
    await close();
    for (final type in ['~index', '~poke']) {
      await open(
        type,
        slug: 'peek-index-poke',
        notes: 4,
        heading: '~buffer steps holds eight samples here',
        numbers: 3,
        signalNumbers: 1,
      );
      await close();
    }

    // ── ~wave / ~2d.wave ────────────────────────────────────────────────────
    at = await open(
      '~wave',
      slug: 'wave-2d-wave',
      notes: 6,
      heading: '~wave reads a region of a buffer as one cycle',
      scopes: 2,
    );
    await pause(300);
    expect(loudness(), lessThan(1e-4), reason: 'the toggles start off');
    await tap(toggleAt(200, 500));
    expect(level(), closeTo(0.2 * panned, 0.002));
    await tap(messageAt(200, 440)); // interp 0
    await tap(toggleAt(200, 500));
    await tap(toggleAt(560, 900));
    expect(
      loudness(blockAt(4000)),
      closeTo(0.2 * panned, 0.01),
      reason: 'the loudest row',
    );
    await expectScopesDrawn();
    await close();
    await open(
      '~2d.wave',
      slug: 'wave-2d-wave',
      notes: 6,
      heading: '~wave reads a region of a buffer as one cycle',
      scopes: 2,
    );
    await close();

    // ── ~lookup ─────────────────────────────────────────────────────────────
    at = await open(
      '~lookup',
      slug: 'lookup',
      notes: 5,
      heading: '~lookup uses a buffer as a transfer function',
      scopes: 1,
    );
    await pause(300);
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(200, 640));
    expect(level(), closeTo(0.707 * 0.2 * panned, 0.003));
    await tap(messageAt(420, 400)); // 1
    expect(level(), closeTo(0.2 * panned, 0.006), reason: 'driven to the top');
    await expectScopesDrawn();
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
