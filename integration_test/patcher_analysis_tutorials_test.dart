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

/// End-to-end proof of the **analysis tutorials** (issue #585, the objects
/// libYSE 3.2 added that turn a signal into numbers or a level: `~snapshot`,
/// `~number`, `~peakamp`, `~meter`, `~avg`, `~average`, `~minmax`,
/// `~levelmeter` and `~loudness`) through the real [PhiApp]: real rail
/// navigation, fonts and layout, the real asset bundle and the real patcher
/// engine ([RealPatcherGateway] on an offline libyse session). Only the audio
/// device and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// analysis heading, by searching for each type it covers. The test checks
/// that the notes render, the meters, scope and signal number boxes draw, and
/// nothing overlaps, then plays the patches with real taps: a tutorial is
/// mounted on the offline session's master bus, so rendering a few blocks and
/// reading the tutorial's number boxes and meters, or the master meter, tells
/// whether the user would see and hear what the notes promise.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every analysis tutorial opens from the Tutorials tab '
      'and reports the way its notes say', (tester) async {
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
          newLocationPath: '/projects/analysis.phi',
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

    // The analysis objects sit under the analysis heading.
    await searchTutorials(tester, '~peakamp');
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
      find.byKey(PatchTutorialBrowser.entryKey('~peakamp')),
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
    Finder meterAt(String type, double x, double y) => find.descendant(
      of: nodeAt(type, x, y),
      matching: find.byType(PatchLevelMeter),
    );
    Finder signalNumberAt(double x, double y) => find.descendant(
      of: nodeAt('~number', x, y),
      matching: find.byType(PatchSignalNumberBox),
    );

    // What a number box holds, and what a ~number shows.
    double number(int box) => double.parse(gateway.guiValue(inst(), box));
    double shown(int id) => gateway.readSignalNumber(inst(), id)!.value;

    // ── ~snapshot / ~number ─────────────────────────────────────────────────
    var at = await open(
      '~snapshot',
      slug: 'snapshot-number',
      notes: 4,
      heading: 'A signal changes on every sample',
      numbers: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final snap = at('.f', 60, 320);
    final ramp = <double>{};
    for (var i = 0; i < 32; i++) {
      loudness(blockAt(62.5));
      ramp.add(number(snap));
    }
    expect(ramp.length, 8, reason: 'steps of an eighth: $ramp');
    await tap(messageAt(200, 140)); // stop
    loudness(blockAt(300));
    final held = number(snap);
    loudness(blockAt(500));
    expect(number(snap), held, reason: 'held');
    await tap(buttonAt(60, 140));
    expect(number(snap), isNot(held), reason: 'a click reports at once');
    await close();

    at = await open(
      '~number',
      slug: 'snapshot-number',
      notes: 4,
      heading: 'A signal changes on every sample',
      numbers: 2,
    );
    final out = at('~number', 200, 500);
    final mon = at('~number', 330, 560);
    await tap(toggleAt(60, 440));
    expect(loudness(), lessThan(1e-4), reason: 'it puts out 0');
    await tap(messageAt(200, 440)); // 0.2
    expect(shown(out), closeTo(0.2, 1e-6));
    expect(level(), closeTo(0.2 * panned, 0.003));
    loudness(blockAt(200));
    expect(shown(mon), closeTo(0.2, 1e-6), reason: 'the monitor follows');
    await tap(messageAt(530, 440)); // 0 50
    loudness(blockAt(60));
    expect(loudness(5), lessThan(1e-3), reason: 'faded out');
    // A click on a box in monitor mode switches it to output mode, and a
    // click on the mark switches it back.
    expect(gateway.readSignalNumber(inst(), mon)!.monitoring, isTrue);
    await tap(signalNumberAt(330, 560));
    expect(gateway.readSignalNumber(inst(), mon)!.monitoring, isFalse);
    await tap(
      find.descendant(
        of: nodeAt('~number', 330, 560),
        matching: find.byKey(PatchSignalNumberBox.markKey),
      ),
    );
    expect(gateway.readSignalNumber(inst(), mon)!.monitoring, isTrue);
    await close();

    // ── ~peakamp / ~meter ───────────────────────────────────────────────────
    at = await open(
      '~peakamp',
      slug: 'peakamp-meter',
      notes: 5,
      heading: 'The peak amplitude of a signal',
      meters: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final peak = at('.f', 60, 380);
    loudness(blockAt(200));
    expect(number(peak), closeTo(0.5, 1e-4));
    await tap(messageAt(200, 140)); // 0.1
    loudness(blockAt(200));
    expect(number(peak), closeTo(0.1, 1e-4));
    await tap(toggleAt(60, 140));
    expect(level(), closeTo(0.1 * 0.2 * panned, 0.002));
    await close();

    at = await open(
      '~meter',
      slug: 'peakamp-meter',
      notes: 5,
      heading: 'The peak amplitude of a signal',
      meters: 1,
    );
    final meter = at('~meter', 540, 200);
    await tap(messageAt(420, 140)); // 1.5
    loudness(blockAt(200));
    await tester.pump(const Duration(milliseconds: 100));
    expect(gateway.readMeter(inst(), meter)!.clip, isTrue);
    expect(
      tester.widget<PatchLevelMeter>(meterAt('~meter', 540, 200)).clip,
      isTrue,
      reason: 'the clip light is drawn',
    );
    await tap(messageAt(200, 140)); // 0.1
    loudness(blockAt(200));
    expect(gateway.readMeter(inst(), meter)!.clip, isTrue, reason: 'still');
    // A click on the meter clears it, as clear does.
    await tap(meterAt('~meter', 540, 200));
    loudness(2);
    expect(gateway.readMeter(inst(), meter)!.clip, isFalse);
    await close();

    // ── ~avg / ~average ─────────────────────────────────────────────────────
    at = await open(
      '~avg',
      slug: 'avg-average',
      notes: 4,
      heading: 'A peak tells how high a signal goes',
      scopes: 1,
      numbers: 1,
    );
    loudness(blockAt(100));
    await tap(buttonAt(200, 140));
    loudness(1);
    expect(number(at('.f', 60, 380)), closeTo(2 / math.pi, 0.003));
    await close();

    at = await open(
      '~average',
      slug: 'avg-average',
      notes: 4,
      heading: 'A peak tells how high a signal goes',
      scopes: 1,
      numbers: 1,
    );
    final avgNumber = at('~number', 60, 680);
    loudness(100);
    expect(shown(avgNumber), closeTo(math.sqrt1_2, 1e-3), reason: 'rms');
    await tap(messageAt(310, 500)); // absolute
    loudness(100);
    expect(shown(avgNumber), closeTo(2 / math.pi, 1e-3));
    await tap(messageAt(420, 560)); // 30
    loudness(100);
    final wobble = gateway.readScope(inst(), at('~scope', 200, 640))!;
    expect(
      wobble.second.reduce(math.max) - wobble.first.reduce(math.min),
      greaterThan(0.2),
      reason: 'it wobbles with the wave',
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      tester.widget<PatchScopeScreen>(find.byType(PatchScopeScreen)).trace,
      isNot(isEmpty),
      reason: 'the scope is drawn',
    );
    await close();

    // ── ~minmax ─────────────────────────────────────────────────────────────
    at = await open(
      '~minmax',
      slug: 'minmax',
      notes: 4,
      heading: '~minmax remembers the lowest and the highest sample',
      numbers: 2,
    );
    final low = at('.f', 330, 340);
    final high = at('.f', 440, 340);
    await tap(messageAt(310, 140)); // 0.8
    loudness(blockAt(1100));
    await tap(messageAt(420, 140)); // 0.5
    loudness(blockAt(1100));
    await tap(buttonAt(200, 200));
    loudness(1);
    expect([number(low), number(high)], [-0.8, 0.8], reason: 'kept');
    await tap(messageAt(310, 200)); // reset
    loudness(blockAt(1100));
    await tap(buttonAt(200, 200));
    loudness(1);
    expect([number(low), number(high)], [-0.5, 0.5], reason: 'over');
    await tap(toggleAt(420, 200));
    loudness(blockAt(300));
    expect(
      shown(at('~number', 60, 340)),
      shown(at('~number', 200, 340)),
      reason: 'both follow the signal',
    );
    await close();

    // ── ~levelmeter / ~loudness ─────────────────────────────────────────────
    at = await open(
      '~levelmeter',
      slug: 'levelmeter-loudness',
      notes: 4,
      heading: '~levelmeter is a meter in dB',
      meters: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    final vu = at('.f', 540, 340);
    loudness(blockAt(2000));
    expect(number(vu), closeTo(11, 0.1));
    await tap(messageAt(200, 200)); // mode 0
    loudness(blockAt(100));
    expect(number(vu), closeTo(-9.03, 0.01));
    await tap(toggleAt(60, 140));
    expect(level(), closeTo(0.5 * 0.2 * panned, 0.002));
    await close();

    at = await open(
      '~loudness',
      slug: 'levelmeter-loudness',
      notes: 4,
      heading: '~levelmeter is a meter in dB',
      meters: 1,
    );
    final momentary = at('.f', 60, 380);
    loudness(blockAt(600));
    expect(number(momentary), closeTo(-9, 0.1));
    await tap(messageAt(310, 140)); // 0.1
    loudness(blockAt(600));
    expect(number(momentary), closeTo(-23, 0.1));
    final sample = at('.f', 200, 780);
    await tap(messageAt(200, 660)); // 0.125
    loudness(blockAt(100));
    await tap(messageAt(420, 660)); // reset
    loudness(blockAt(500));
    expect(number(sample), closeTo(-3.01, 0.01));
    expect(number(at('.f', 330, 780)), closeTo(0, 0.1), reason: 'true peak');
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
