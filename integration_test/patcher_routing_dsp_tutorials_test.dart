import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_audio_switch.dart';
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

/// End-to-end proof of the **signal routing, subpatch switching and DSP I/O
/// tutorials** (issue #587, the objects libYSE 3.2 added: `~gate`,
/// `~selector`, `~matrix`, `~send`, `~receive`, `~typeroute`, `~mute`,
/// `~pass`, `~begin`, `~ezdac`, `~ezadc`, `~dspstate`, `~dsptime` and
/// `~dspstress`) through the real [PhiApp]: real rail navigation, fonts and
/// layout, the real asset bundle and the real patcher engine
/// ([RealPatcherGateway] on an offline libyse session). Only the audio device
/// and MIDI are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under its
/// heading (routing, encapsulation or I/O), by searching for each type it
/// covers. The test checks that the notes render, the scopes, meters and
/// signal number boxes draw, and nothing overlaps, then plays the patches
/// with real taps: a tutorial is mounted on the offline session's master bus,
/// so rendering a few blocks and reading the tutorial's boxes, meters and
/// scopes, or the master meter, tells whether the user would see and hear
/// what the notes promise. The `~poly` voice objects are in
/// `patcher_poly_tutorials_test` (#623).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every signal routing and DSP I/O tutorial opens from the '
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
          newLocationPath: '/projects/signal-routing.phi',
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

    // Each family sits under its own heading.
    for (final (type, category) in [
      ('~gate', PatchObjectCategory.routing),
      ('~mute', PatchObjectCategory.encapsulation),
      ('~dspstate', PatchObjectCategory.io),
    ]) {
      await searchTutorials(tester, type);
      expect(
        find.descendant(
          of: find.byType(PatchTutorialBrowser),
          matching: find.text(PatcherPalette.categoryLabel(category)),
        ),
        findsOneWidget,
        reason: type,
      );
      expect(find.byKey(PatchTutorialBrowser.entryKey(type)), findsOneWidget);
    }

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
    // A ~ezdac or ~ezadc, drawn as the audio switch button (#624).
    Finder switchAt(String type, double x, double y) => find.descendant(
      of: nodeAt(type, x, y),
      matching: find.byType(PatchAudioSwitch),
    );
    bool lit(Finder f) => tester.widget<PatchAudioSwitch>(f).on;
    // The surface polls GUI values on a timer, in wall-clock time: wait for
    // the button to show [on], with no tight deadline.
    Future<void> expectLit(Finder f, bool on, {String? reason}) async {
      await waitUntilAsync(() => lit(f) == on, step: tester.pump);
      expect(lit(f), on, reason: reason);
    }

    // What a ~number shows.
    double shown(int id) => gateway.readSignalNumber(inst(), id)!.value;
    // What a control box shows.
    String value(int id) => gateway.guiValue(inst(), id);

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
      int meters = 0,
      int numbers = 0,
      int scopes = 0,
    }) async {
      await open(
        type,
        slug: slug,
        notes: notes,
        heading: heading,
        meters: meters,
        scopes: scopes,
        numbers: numbers,
      );
      await close();
    }

    const loud = 0.2 * panned;

    // ── ~gate ~selector ─────────────────────────────────────────────────────
    const switching = 'passes one of several signals on to its outlet';
    var at = await open(
      '~gate',
      slug: 'signal-gate-selector',
      notes: 4,
      heading: switching,
      scopes: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'all closed at first');
    await tap(messageAt(170, 160)); // 1
    expect(level(), closeTo(loud, 0.002), reason: 'outlet 1');
    await tap(messageAt(280, 160)); // 2
    expect(level(), closeTo(0.05 * panned, 0.002), reason: 'outlet 2');
    await tap(messageAt(60, 160)); // 0
    expect(level(), lessThan(1e-4), reason: '0 closes both');
    await tap(messageAt(390, 160)); // next
    expect(level(), closeTo(loud, 0.002), reason: 'next opens outlet 1');
    await tap(messageAt(60, 220)); // ramptime 500
    await tap(messageAt(280, 160)); // 2
    final halfway = loudness(blockAt(250));
    expect(halfway, greaterThan(0.05 * panned + 0.02), reason: 'still fading');
    expect(level(), closeTo(0.05 * panned, 0.002), reason: 'faded across');
    await tap(messageAt(60, 160)); // 0
    await tap(messageAt(390, 480)); // 3: the triangle
    loudness(blockAt(100));
    expect(level(), closeTo(loud, 0.015), reason: 'the triangle');
    await tap(messageAt(60, 480)); // 0
    loudness(blockAt(100));
    expect(loudness(), lessThan(1e-4));
    await tap(toggleAt(60, 820));
    expect(level(), closeTo(loud, 0.003), reason: 'the trill');
    await scopesDrawn();
    await close();
    await opensAs(
      '~selector',
      'signal-gate-selector',
      heading: switching,
      notes: 4,
      scopes: 1,
    );

    // ── ~matrix ─────────────────────────────────────────────────────────────
    at = await open(
      '~matrix',
      slug: 'sig-matrix',
      notes: 5,
      heading: 'Nothing is connected at first',
      meters: 2,
    );
    expect(loudness(), lessThan(1e-4), reason: 'nothing connected');
    final out0 = at('~meter', 330, 460);
    final out1 = at('~meter', 440, 460);
    double meter(int id) => gateway.readMeter(inst(), id)!.level;
    await tap(messageAt(60, 160)); // connect 0 0
    expect(level(), closeTo(loud, 0.002));
    await tap(messageAt(200, 160)); // connect 1 0 0.5
    loudness(blockAt(300));
    expect(meter(out0), closeTo(1.5, 0.001), reason: '220 and half a 330');
    await tap(messageAt(60, 220)); // connect 0 1
    loudness(blockAt(300));
    expect(meter(out1), closeTo(1, 0.001), reason: 'seen on output 1');
    await tap(messageAt(200, 220)); // clear
    loudness(blockAt(300));
    expect(loudness(), lessThan(1e-4), reason: 'clear');
    expect(meter(out1), lessThan(1e-3));
    await tap(messageAt(310, 220)); // ramp 1000
    await tap(messageAt(60, 160)); // connect 0 0
    final fadeIn = [for (var i = 0; i < 10; i++) loudness(blockAt(100))];
    expect(fadeIn.first, lessThan(0.03), reason: 'a slow fade: $fadeIn');
    expect(level(), closeTo(loud, 0.002), reason: 'in after a second');
    await tap(messageAt(420, 220)); // ramp 10
    await tap(messageAt(60, 280)); // exclusive 2
    await tap(messageAt(200, 280)); // connect 1 0
    loudness(blockAt(300));
    expect(meter(out0), closeTo(1, 0.001), reason: 'the 330 replaces it');
    await tester.pump(const Duration(milliseconds: 100));
    await close();

    // ── ~send ~receive ──────────────────────────────────────────────────────
    const bus = 'subpatches included';
    at = await open(
      '~send',
      slug: 'signal-send-receive',
      notes: 3,
      heading: bus,
      numbers: 1,
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(60, 300));
    expect(level(), closeTo(loud, 0.002), reason: 'low');
    // A set takes effect once the engine's background worker has rebound the
    // name, in wall-clock time, while an offline render runs far ahead of it:
    // render with real pauses until the level is [want], then measure.
    Future<void> listen(
      double x,
      double want,
      double within,
      String why,
    ) async {
      await tap(messageAt(x, 300));
      await waitUntilAsync(
        () => (loudness(40) - want).abs() <= within,
        pause: const Duration(milliseconds: 10),
      );
      expect(level(), closeTo(want, within), reason: why);
    }

    await listen(280, 2 * loud, 0.004, 'set chord: both, added up');
    await listen(500, 0, 1e-4, 'set: no name, nothing');
    final loop = at('~number', 200, 820);
    loudness(blockAt(300));
    expect(shown(loop), closeTo(2, 1e-4));
    await tap(messageAt(310, 640)); // 0.9
    loudness(blockAt(500));
    expect(shown(loop), closeTo(10, 1e-3));
    await close();
    await opensAs(
      '~receive',
      'signal-send-receive',
      heading: bus,
      notes: 3,
      numbers: 1,
    );

    // ── ~typeroute ──────────────────────────────────────────────────────────
    at = await open(
      '~typeroute',
      slug: 'typeroute',
      notes: 2,
      heading: 'Nothing is converted',
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(330, 280));
    expect(level(), closeTo(loud, 0.002));
    await tap(messageAt(200, 160)); // 330
    expect(double.parse(value(at('.f', 200, 340))), 330);
    await tap(messageAt(420, 160)); // 1 2 3
    expect(value(at('.l', 310, 340)), '1 2 3');
    expect(level(), closeTo(loud, 0.002), reason: 'the sine unchanged');
    await close();

    // ── ~mute ~pass ~begin ──────────────────────────────────────────────────
    const muting = 'One ~mute can control several subpatches';
    at = await open(
      '~mute',
      slug: 'mute-pass',
      notes: 5,
      heading: muting,
      numbers: 1,
    );
    expect(nodeAt('patcher', 60, 280), findsOneWidget, reason: 'the box');
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(200, 340));
    expect(level(), closeTo(0.2 * panned, 0.005), reason: '220 and 330');
    await tap(messageAt(60, 160)); // 1
    expect(level(), lessThan(1e-4), reason: 'muted');
    await tap(messageAt(280, 160)); // 1 1
    await tap(messageAt(170, 160)); // 0
    expect(level(), closeTo(0.1 * panned, 0.003), reason: 'fifth stays muted');
    await tap(messageAt(390, 160)); // 0 1
    expect(level(), closeTo(0.2 * panned, 0.005), reason: 'everything back');
    expect(shown(at('~number', 60, 680)), 0.5, reason: '~begin adds 0');
    await close();
    for (final type in ['~pass', '~begin']) {
      await opensAs(type, 'mute-pass', heading: muting, notes: 5, numbers: 1);
    }

    // ── ~ezdac ~ezadc ~dspstate ~dsptime ~dspstress ─────────────────────────
    const audioSwitch = 'Every patch has an audio switch';
    at = await open(
      '~ezdac',
      slug: 'ezdac-dspstate',
      notes: 5,
      heading: audioSwitch,
    );
    final speaker = switchAt('~ezdac', 60, 340);
    final microphone = switchAt('~ezadc', 420, 400);
    expect(speaker, findsOneWidget, reason: 'a button, not a box');
    expect(microphone, findsOneWidget);
    expect(tester.widget<PatchAudioSwitch>(speaker).input, isFalse);
    expect(tester.widget<PatchAudioSwitch>(microphone).input, isTrue);
    expect(lit(speaker), isTrue, reason: 'a patch starts on');
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    await tap(toggleAt(200, 160));
    expect(level(), closeTo(loud, 0.002));
    await tap(buttonAt(60, 480));
    loudness(2);
    final state = at('.i', 60, 600);
    expect(value(state), '1');
    expect(double.parse(value(at('.f', 170, 600))), 48000);
    expect(value(at('.i', 280, 600)), '128');
    expect(value(at('.i', 390, 600)), '128');
    await tap(speaker);
    expect(level(), lessThan(1e-4), reason: 'the patch switched off');
    expect(value(state), '0', reason: 'reported by itself');
    await expectLit(speaker, false);
    await expectLit(microphone, false, reason: 'one switch, both buttons');
    await tap(buttonAt(60, 700));
    loudness(2);
    final stopped = double.parse(value(at('.f', 60, 820)));
    loudness(blockAt(500));
    await tap(buttonAt(60, 700));
    loudness(2);
    expect(double.parse(value(at('.f', 60, 820))), stopped, reason: 'still');
    await tap(messageAt(420, 340)); // start, into ~ezadc
    expect(level(), closeTo(loud, 0.002), reason: 'one switch');
    expect(value(state), '1');
    await expectLit(speaker, true, reason: '~ezdac follows a start elsewhere');
    await tap(buttonAt(60, 700));
    loudness(2);
    expect(
      double.parse(value(at('.f', 60, 820))),
      lessThan(1000),
      reason: 'counted from 0 again',
    );
    expect(
      double.parse(value(at('.f', 280, 820))),
      inExclusiveRange(0, 100),
      reason: 'a load',
    );
    // The microphone is a button on the same switch.
    await tap(microphone);
    expect(level(), lessThan(1e-4), reason: 'off from ~ezadc');
    await expectLit(speaker, false);
    await tap(speaker);
    expect(level(), closeTo(loud, 0.002), reason: 'on from ~ezdac');
    await expectLit(microphone, true);
    await close();
    for (final type in ['~ezadc', '~dspstate', '~dsptime', '~dspstress']) {
      await opensAs(type, 'ezdac-dspstate', heading: audioSwitch, notes: 5);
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
