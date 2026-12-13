import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_bang_square.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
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

/// End-to-end proof of the **delay tutorials** (issue #568, the first of the
/// libYSE 3.2 object families) through the real [PhiApp]: real rail
/// navigation, fonts and layout, the real asset bundle and the real patcher
/// engine ([RealPatcherGateway] on an offline libyse session). Only the audio
/// device and MIDI are fakes.
///
/// The `~tapin`/`~tapout`, `~delay`, `~comb`/`~teeth` and
/// `~pitchshift`/`~retune` tutorials are opened from the palette's Tutorials
/// tab, under the Delay heading. The test checks that the notes render and
/// nothing overlaps, then plays the patches with real taps and listens on
/// master: a tutorial is mounted on the offline session's master bus, so
/// rendering a few blocks and reading the master meter tells whether the user
/// would hear what the notes promise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  Finder message(String text) => find.descendant(
    of: find.byType(PatchMessageBox),
    matching: find.text(text),
  );

  testWidgets('patcher: every delay tutorial opens from the Tutorials tab '
      'and sounds on master the way its notes say', (tester) async {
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
          newLocationPath: '/projects/delay.phi',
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
    var idle = 0.0;
    for (var i = 0; i < 400; i++) {
      System.instance
        ..renderOffline(1)
        ..update();
      final p = Channel.master.peakLinearPost();
      if (p > idle) idle = p;
    }
    expect(idle, 0, reason: 'nothing plays before a tutorial opens');

    await tester.tap(
      find.byKey(PatcherPalette.tabKey(PatcherPaletteTab.tutorials)),
    );
    await tester.pumpAndSettle();

    // The four tutorials sit under the Delay heading the palette uses for
    // the category libYSE 3.2 added (#565).
    await searchTutorials(tester, '~tap');
    expect(
      find.descendant(
        of: find.byType(PatchTutorialBrowser),
        matching: find.text(
          PatcherPalette.categoryLabel(PatchObjectCategory.delay),
        ),
      ),
      findsOneWidget,
    );
    for (final type in ['~tapin', '~tapout']) {
      expect(find.byKey(PatchTutorialBrowser.entryKey(type)), findsOneWidget);
    }

    final library = engine.patchLibrary;
    final patchCount = project.registry
        .childrenOfKind(RegistryKinds.patch)
        .length;

    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug and the notes. Returns a lookup of objects by type and position.
    Future<int Function(String, double, double)> open(
      String type, {
      required String slug,
      required int notes,
      required String heading,
    }) async {
      // Search for the type, the way a user finds it (#524, #527).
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
      // Every tutorial is mounted while open, a silent one too (#528).
      // libyse sets the new sound up on a worker thread, in wall-clock
      // time, while an offline render runs far ahead of real time. Render
      // with real pauses until the sound is in the mix, so that nothing
      // below measures blocks rendered before it joined (#525).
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
      // And let whatever the last tutorial left ringing drain away.
      for (var i = 0; i < 20; i++) {
        System.instance
          ..renderOffline(1)
          ..update();
      }
      final graph = gateway.enumerate(tutorial.instanceId);
      return (String t, double x, double y) => graph.objects
          .firstWhere((o) => o.type == t && o.position == Offset(x, y))
          .handleId;
    }

    String value(int id) => gateway.guiValue(library.tutorial!.instanceId, id);

    Future<void> tap(Finder f) async {
      expect(f, findsOneWidget);
      await bringIntoView(tester, f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    // Closes the tutorial. Back on the project patch, which is still empty
    // and stopped (#523).
    Future<void> close() async {
      await tap(find.byKey(PatchTutorialBar.closeKey));
      expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);
    }

    double read(int id) => double.parse(value(id));

    // The canvas view of the [type] object placed at ([x], [y]).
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

    // Renders [blocks] blocks of the offline session and returns the loudest
    // master peak among them: what reaches the speakers.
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

    // The mean of the per-block master peaks over [blocks] blocks, after 20
    // blocks for a change to settle. A stable level for noise, filters and
    // sweeps, where the single loudest block varies from run to run (#525).
    double level([int blocks = 400]) {
      loudness(20);
      var sum = 0.0;
      for (var i = 0; i < blocks; i++) {
        sum += loudness(1);
      }
      return sum / blocks;
    }

    Finder messageAt(double x, double y) => find.descendant(
      of: nodeAt('.m', x, y),
      matching: find.byType(PatchMessageBox),
    );

    Finder buttonAt(double x, double y) => find.descendant(
      of: nodeAt('.b', x, y),
      matching: find.byType(PatchBangSquare),
    );

    // The master peak of each of the next [blocks] blocks.
    List<double> peaks(int blocks) => [
      for (var i = 0; i < blocks; i++) loudness(1),
    ];

    // The block a sound [ms] after the first of a run of [peaks] lands in.
    int blockAt(double ms) => (ms * 48 / System.blockSize).floor();

    // The loudest of [p] within a block either side of [block].
    double around(List<double> p, int block) =>
        p.sublist(block - 1, block + 2).reduce(math.max);

    // ── ~tapin / ~tapout: echoes, a new delay, the feedback, freeze ─────────
    await open(
      '~tapin',
      slug: 'tapin-tapout',
      notes: 5,
      heading: 'A ~tapin writes its input into a delay line',
    );
    expect(loudness(), lessThan(1e-4), reason: 'silent until clicked');
    // A tap can take a while to land: the bang reaches the engine during
    // the pump, while the offline session waits. Its first loud block is
    // the start.
    Future<List<double>> clickAndListen(
      Finder button,
      int blocks, {
      double floor = 1e-3,
    }) async {
      await tap(button);
      final p = peaks(blocks + 20);
      final start = p.indexWhere((v) => v > floor);
      expect(start, isNonNegative, reason: 'the click sounds');
      return p.sublist(start, start + blocks);
    }

    var p = await clickAndListen(buttonAt(60, 140), blockAt(1000));
    final dry = p.first;
    expect(dry, greaterThan(0.1), reason: 'the click on master');
    expect(around(p, blockAt(300)), closeTo(dry, 0.01 * dry));
    expect(around(p, blockAt(600)), closeTo(dry / 2, 0.01 * dry));
    await tap(messageAt(420, 140)); // clear
    loudness(2);
    expect(loudness(blockAt(1000)), lessThan(1e-4), reason: 'cleared');
    await tap(message('600'));
    p = await clickAndListen(buttonAt(60, 140), blockAt(1300));
    expect(around(p, blockAt(600)), closeTo(dry, 0.01 * dry), reason: '600');
    expect(p.sublist(2, blockAt(600) - 1).reduce(math.max), lessThan(1e-4));
    await tap(messageAt(420, 140)); // clear
    await tap(message('300'));
    await tap(message('0.'));
    p = await clickAndListen(buttonAt(60, 140), blockAt(1000));
    expect(around(p, blockAt(300)), closeTo(dry, 0.01 * dry));
    expect(
      p.sublist(blockAt(300) + 2).reduce(math.max),
      lessThan(1e-4),
      reason: 'feedback 0. leaves one echo',
    );
    await tap(message('freeze 1'));
    await tap(message('freeze 0'));
    await close();

    // ── ~delay: in step, cancelled, a crossfade ─────────────────────────────
    await open(
      '~delay',
      slug: 'sig-delay',
      notes: 5,
      heading: 'A ~delay plays its input late',
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(60, 140));
    final inStep = level(100);
    expect(inStep, greaterThan(0.1), reason: 'twice the sine');
    await tap(message('0.5 ms'));
    expect(level(100), lessThan(0.01 * inStep), reason: 'cancelled');
    await tap(message('1 ms'));
    expect(level(100), closeTo(inStep, 0.01 * inStep), reason: 'in step');
    await tap(message('0'));
    await tap(message('ramp 500'));
    await tap(message('0.5 ms'));
    // The crossfade is under way: neither the old level nor silence yet.
    final fading = peaks(blockAt(700));
    expect(fading.first, inExclusiveRange(0.05 * inStep, 1.01 * inStep));
    expect(fading.last, lessThan(0.01 * inStep), reason: 'faded out');
    expect(
      fading.where((v) => v > 0.2 * inStep && v < 0.8 * inStep),
      isNotEmpty,
      reason: 'a crossfade, not a jump',
    );
    await tap(message('ramp 0'));
    await close();

    // ── ~comb / ~teeth: a resonator, a pluck, two delays ────────────────────
    await open(
      '~comb',
      slug: 'comb-teeth',
      notes: 5,
      heading: 'A ~comb adds its input',
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(60, 140));
    final ring = level();
    await tap(messageAt(200, 200)); // 0.
    final hiss = level();
    expect(hiss, greaterThan(0.005), reason: 'the noise, quieter');
    expect(ring, greaterThan(3 * hiss), reason: 'the feedback rings');
    await tap(toggleAt(60, 140));
    loudness(200);
    p = await clickAndListen(buttonAt(60, 520), blockAt(500));
    final start = p.sublist(0, 3).reduce(math.max);
    expect(
      p.sublist(blockAt(350), blockAt(400)).reduce(math.max),
      greaterThan(0.05 * start),
      reason: 'the pluck rings on',
    );
    loudness(blockAt(5000));
    await tap(message('0.9'));
    p = await clickAndListen(buttonAt(60, 520), blockAt(500));
    expect(
      p.sublist(blockAt(350), blockAt(400)).reduce(math.max),
      lessThan(0.002 * start),
      reason: '0.9 damps it',
    );
    p = await clickAndListen(buttonAt(60, 840), blockAt(100));
    final hit = p.first;
    expect(p.sublist(blockAt(20)).reduce(math.max), greaterThan(0.01 * hit));
    await tap(messageAt(200, 840)); // 0.
    p = await clickAndListen(buttonAt(60, 840), blockAt(100));
    expect(p.sublist(2).reduce(math.max), lessThan(1e-4), reason: 'c = 0.');
    await close();
    await open('~teeth', slug: 'comb-teeth', notes: 5, heading: 'A ~comb');
    await close();

    // ── ~pitchshift / ~retune: a shifted copy, the latency, onto A ──────────
    var at = await open(
      '~pitchshift',
      slug: 'pitchshift-retune',
      notes: 5,
      heading: 'A ~pitchshift moves the pitch',
    );
    expect(loudness(), lessThan(1e-4), reason: 'both toggles start off');
    final latency = at('.f', 340, 320);
    expect(read(latency), 2, reason: 'reportlatency 1, unshifted');
    await tap(toggleAt(60, 140));
    expect(level(200), greaterThan(0.1), reason: 'the sine and its copy');
    await tap(message('2.'));
    loudness(20);
    await tester.pumpAndSettle();
    expect(read(latency), 642, reason: 'an octave up');
    await tap(message('quality better'));
    loudness(20);
    await tester.pumpAndSettle();
    expect(read(latency), 2048, reason: 'the phase vocoder');
    // The box on the canvas shows it too.
    expect(
      find.descendant(
        of: nodeAt('.f', 340, 320),
        matching: find.textContaining('2048'),
      ),
      findsOneWidget,
    );
    await tap(toggleAt(60, 140));
    await tap(toggleAt(60, 580));
    expect(level(400), greaterThan(0.05), reason: 'the retuned sine');
    expect(read(at('.f', 400, 760)), closeTo(450, 1), reason: 'heard');
    expect(read(at('.f', 400, 880)), closeTo(440, 3), reason: 'onto A');
    await tap(message('330'));
    loudness(400);
    expect(read(at('.f', 400, 880)), closeTo(330, 3), reason: 'locked');
    await tap(message('retune 0'));
    await tap(messageAt(310, 640)); // 0
    loudness(400);
    expect(read(at('.f', 400, 880)), closeTo(450, 1), reason: 'untouched');
    await close();
    at = await open(
      '~retune',
      slug: 'pitchshift-retune',
      notes: 5,
      heading: 'A ~pitchshift',
    );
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
