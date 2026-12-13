import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/design/widgets/patcher/patch_note_box.dart';
import 'package:phi/design/widgets/patcher/patch_toggle_square.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/patcher/patch_node.dart';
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
import 'package:phi/surfaces/patcher/nodes/number_node_body.dart';
import 'package:phi/surfaces/patcher/palette/patcher_palette.dart';
import 'package:phi/surfaces/patcher/palette/patcher_palette_tab.dart';
import 'package:phi/surfaces/patcher/patch_canvas_mode.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:phi/surfaces/patcher/subpatch/subpatch_window_view.dart';
import 'package:phi/surfaces/patcher/tutorial/patch_tutorial_bar.dart';
import 'package:phi/surfaces/patcher/tutorial/patch_tutorial_browser.dart';
import 'package:yse/yse.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/midi_keyboard.dart';
import '../test/engine/test_support/midi_machine_lock.dart';
import '../test/engine/test_support/wall_clock_wait.dart';
import '../test/surfaces/patcher/test_support/bring_into_view.dart';
import '../test/surfaces/patcher/test_support/open_tutorial_by_search.dart';

/// End-to-end proof of the **voice tutorials inside a `~poly`** (issue #623:
/// `~poly`, `~thispoly`, `.in`, `.out`, `~in`, `~out` and `.polymidiin`)
/// through the real [PhiApp]: real rail navigation, fonts and layout, the real
/// asset bundle, the real patcher engine ([RealPatcherGateway] on an offline
/// libyse session) and a **second native window** for each `~poly`. Only the
/// audio device and the MIDI gateway are fakes.
///
/// Every tutorial is opened from the palette's Tutorials tab, under the
/// subpatchers heading (`.polymidiin` under MIDI), by searching for each type
/// it covers. The test checks the notes and that nothing overlaps, plays the
/// patch with real taps, and reads which voices sound off the tutorial's
/// spectroscope and what the `~poly` reports off its number boxes and
/// message box. It then double-clicks the `~poly`, as the notes say, and
/// checks the window that opens: named after the box, read-only in run mode,
/// the voice and its note laid out without overlaps. Closing the tutorial
/// closes the window.
///
/// The poly-voices tutorial's `.notein` listens on port 0, a real MIDI port:
/// the test holds the machine's MIDI lock from start to end (#645). The
/// keyboard is played there by [MidiKeyboard]: with `MidiIn.inject` where no
/// device holds port 0, through the ALSA `Midi Through` loopback where that
/// is the device. Only a machine with another device, a real keyboard, on
/// port 0 skips the keyboard step.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('patcher: every voice tutorial inside a ~poly opens from the '
      'Tutorials tab, works the way its notes say, and opens its ~poly in '
      'its own window', (tester) async {
    // The lock outlives the session, whose close shuts the last port.
    await MidiMachineLock.acquire();
    addTearDown(MidiMachineLock.release);
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final keys = await MidiKeyboard.on(0);
    addTearDown(() => keys?.close());
    // ignore: avoid_print
    print(switch (keys) {
      null => 'a device holds MIDI input port 0: keyboard step skipped',
      MidiKeyboard(injects: true) => 'MIDI input port 0: MidiIn.inject',
      _ => 'MIDI input port 0: the Midi Through loopback',
    });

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
          newLocationPath: '/projects/poly-tutorials.phi',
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

    // The ~poly and the objects that work inside one sit under the
    // subpatchers heading; .polymidiin under MIDI.
    Future<void> expectHeading(String type, PatchObjectCategory heading) async {
      await searchTutorials(tester, type);
      expect(
        find.descendant(
          of: find.byType(PatchTutorialBrowser),
          matching: find.text(PatcherPalette.categoryLabel(heading)),
        ),
        findsOneWidget,
        reason: type,
      );
      expect(find.byKey(PatchTutorialBrowser.entryKey(type)), findsOneWidget);
    }

    await expectHeading('~poly', PatchObjectCategory.encapsulation);
    await expectHeading('~thispoly', PatchObjectCategory.encapsulation);
    await expectHeading('.polymidiin', PatchObjectCategory.midi);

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

    Finder mainCanvas() =>
        find.byWidgetPredicate((w) => w is PatcherCanvas && w.scope == null);
    Finder windowCanvas() => find.byKey(SubpatchWindowView.canvasKey);

    // No note or object in [canvas] overlaps another one, in the real font.
    void expectNoOverlaps(Finder canvas, String where) {
      final views = find.descendant(
        of: canvas,
        matching: find.byType(PatcherNodeView),
      );
      final boxes = [
        for (final e in views.evaluate())
          (
            (e.widget as PatcherNodeView).node,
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
      expect(overlaps, isEmpty, reason: '$where: overlapping nodes');
    }

    // ── Opening a tutorial ──────────────────────────────────────────────────
    // Opens [type]'s tutorial from the browser and checks the banner, the
    // slug, the notes and the layout. Returns a lookup of objects by type and
    // position.
    Future<int Function(String, double, double)> open(
      String type, {
      required String slug,
      required String heading,
    }) async {
      await openTutorialBySearch(tester, type);
      final tutorial = library.tutorial;
      expect(tutorial, isNotNull, reason: type);
      expect(tutorial!.slug, slug);
      expect(find.byKey(PatchTutorialBar.bannerKey), findsOneWidget);
      // The title note and notes 1 to 4; the note inside a ~poly is drawn
      // in its window only.
      expect(
        find.descendant(of: mainCanvas(), matching: find.byType(PatchNoteBox)),
        findsNWidgets(5),
        reason: slug,
      );
      expect(
        find.textContaining(heading, findRichText: true),
        findsOneWidget,
        reason: '$slug title note',
      );
      expectNoOverlaps(mainCanvas(), slug);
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
      expect(f, findsOneWidget, reason: 'tap target: $f');
      await bringIntoView(tester, f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    // Closes the tutorial, which closes a ~poly window it opened. The native
    // window goes a platform round trip after its widgets.
    Future<void> close() async {
      await tap(find.byKey(PatchTutorialBar.closeKey));
      expect(find.byType(SubpatchWindowView), findsNothing);
      await waitUntilAsync(
        () => tester.binding.platformDispatcher.views.length == 1,
        step: tester.pump,
      );
      expect(tester.binding.platformDispatcher.views, hasLength(1));
      expect(gateway.isSourceReady(engine.patcher.instanceId), isFalse);
    }

    Finder nodeAt(Finder canvas, String type, double x, double y) =>
        find.descendant(
          of: canvas,
          matching: find.byWidgetPredicate(
            (w) =>
                w is PatcherNodeView &&
                w.node.type == type &&
                w.node.position == Offset(x, y),
          ),
        );
    Finder toggleAt(double x, double y) => find.descendant(
      of: nodeAt(mainCanvas(), '.t', x, y),
      matching: find.byType(PatchToggleSquare),
    );
    Finder messageAt(double x, double y) => find.descendant(
      of: nodeAt(mainCanvas(), '.m', x, y),
      matching: find.byType(PatchMessageBox),
    );
    Future<void> click(double x, double y) => tap(messageAt(x, y));

    // Lets a few blocks run and the surface's live-value poll come due.
    Future<void> settle() async {
      loudness(5);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
    }

    // What the number box at ([x], [y]) shows on the canvas.
    Future<String> number(double x, double y) async {
      await settle();
      final field = find.descendant(
        of: nodeAt(mainCanvas(), '.i', x, y),
        matching: find.descendant(
          of: find.byType(NumberNodeBody),
          matching: find.byType(TextField),
        ),
      );
      expect(field, findsOneWidget, reason: '.i at ($x, $y)');
      return tester.widget<TextField>(field).controller!.text;
    }

    // What the message box at ([x], [y]) shows on the canvas.
    Future<String> messageText(double x, double y) async {
      await settle();
      final text = find.descendant(
        of: messageAt(x, y),
        matching: find.byType(Text),
      );
      expect(text, findsOneWidget, reason: '.m at ($x, $y)');
      return tester.widget<Text>(text).data ?? '';
    }

    // The newest frame of a spectroscope after 300 ms of sound: long enough
    // for its 4096 sample window to hold only what plays now.
    PatchSpectrumFrame spectrum(int scope) {
      loudness(blockAt(300));
      final f = gateway.readSpectrum(inst(), scope)!;
      expect(f.isEmpty, isFalse, reason: 'the spectroscope drew a frame');
      return f;
    }

    // The magnitude of [f] at [hz]: its largest bin within one of [hz].
    double mag(PatchSpectrumFrame f, double hz) {
      final bin = (hz / f.binFrequency(1)).round();
      return f.bins.sublist(bin - 1, bin + 2).reduce(math.max);
    }

    double mtof(int pitch) => 440 * math.pow(2, (pitch - 69) / 12).toDouble();
    // The pitches of [all] whose voice sounds in [f]: a voice's ~tri puts
    // 0.36 to 0.38 on its fundamental.
    List<int> sounding(PatchSpectrumFrame f, List<int> all) => [
      for (final p in all)
        if (mag(f, mtof(p)) > 0.2) p,
    ];

    // Double-clicks the ~poly at ([x], [y]), as the notes say, and checks
    // the window that opens: titled [name], read-only in run mode, holding
    // the voice [inside] (type and arguments) and one note, nothing
    // overlapping.
    Future<void> openWindow(
      double x,
      double y, {
      required String name,
      required Set<String> inside,
    }) async {
      final editor = library.tutorial!.editor;
      final box = editor.graph.nodes.singleWhere(
        (n) => n.type == Obj.dPoly && n.position == Offset(x, y),
      );
      final line = find.descendant(
        of: mainCanvas(),
        matching: find.byKey(PatcherNodeView.objectLineKey(box.id)),
      );
      await tester.tap(line);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(line);
      await tester.pumpAndSettle();
      expect(find.byType(SubpatchWindowView), findsOneWidget);
      expect(tester.binding.platformDispatcher.views, hasLength(2));
      // The platform sizes a new window after its first frame.
      await waitUntilAsync(
        () => windowCanvas().evaluate().isNotEmpty,
        step: tester.pump,
      );
      await tester.pumpAndSettle();
      expect(windowCanvas(), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(SubpatchWindowView.titleKey)).data,
        name,
      );
      expect(find.byKey(SubpatchWindowView.modeKey), findsNothing);
      expect(
        tester.widget<PatcherCanvas>(windowCanvas()).mode,
        PatchCanvasMode.run,
      );
      final drawn = {
        for (final e
            in find
                .descendant(
                  of: windowCanvas(),
                  matching: find.byType(PatcherNodeView),
                )
                .evaluate())
          if ((e.widget as PatcherNodeView).node case final PatchNode n
              when n.type != '.text')
            '${n.type} ${editor.argsOf(n.id)}'.trim(),
      };
      expect(drawn, inside, reason: name);
      expect(
        find.descendant(
          of: windowCanvas(),
          matching: find.byType(PatchNoteBox),
        ),
        findsOneWidget,
        reason: '$name: its note',
      );
      expectNoOverlaps(windowCanvas(), 'inside $name');
    }

    // ── ~poly .in ~out ──────────────────────────────────────────────────────
    var at = await open(
      '~poly',
      slug: 'poly-voices',
      heading: 'holds one voice of an instrument',
    );
    expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');
    var spec = at('~spectroscope', 240, 460);
    const all = [60, 64, 67, 72, 76];
    // Note 1: a chord on three voices; 60's note-off fades only 60.
    await click(60, 140);
    await click(230, 140);
    await click(400, 140);
    expect(sounding(spectrum(spec), all), [60, 64, 67]);
    expect(loudness(), allOf(greaterThan(0.15), lessThan(0.5)));
    await click(60, 200);
    loudness(blockAt(800));
    expect(sounding(spectrum(spec), all), [64, 67], reason: '60 faded');
    // Note 2: the voice in its own window.
    await openWindow(
      60,
      400,
      name: 'synth',
      inside: {
        '.in 0',
        '.unpack 0 0',
        '.mtof',
        '~tri',
        '~*',
        '~out 0',
        './ 127',
        '~adsr 10 100 0.6 600',
        '~thispoly',
      },
    );
    // Note 3: four voices full, 76 dropped, then stealing the oldest.
    await click(60, 140);
    await click(60, 260);
    await click(230, 260);
    expect(sounding(spectrum(spec), all), [60, 64, 67, 72], reason: 'full');
    await click(60, 320);
    await click(230, 260);
    expect(sounding(spectrum(spec), all), [60, 67, 72, 76], reason: 'stolen');
    await click(400, 260);
    loudness(blockAt(800));
    expect(loudness(), lessThan(1e-4), reason: 'allnotesoff');
    await click(170, 320);
    // Note 4: a key on port 0, through .notein -> .pack -> .prepend midinote.
    // The loopback delivers in wall-clock time: render with real pauses.
    if (keys != null) {
      Future<void> heard(List<int> pitches) async {
        await waitUntilAsync(
          () {
            final f = gateway.readSpectrum(inst(), spec);
            return f != null &&
                !f.isEmpty &&
                sounding(f, [62, 69]).toString() == pitches.toString();
          },
          step: () async {
            loudness(10);
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 5)),
            );
          },
          pause: Duration.zero,
        );
        expect(sounding(spectrum(spec), [62, 69]), pitches, reason: 'keys');
      }

      keys.send([0x90, 62, 100]);
      keys.send([0x90, 69, 100]);
      await heard([62, 69]);
      keys.send([0x80, 62, 0]);
      await heard([69]);
      keys.send([0x80, 69, 0]);
      await heard([]);
    }
    await close();
    for (final type in ['.in', '~out']) {
      await openTutorialBySearch(tester, type);
      expect(library.tutorial?.slug, 'poly-voices', reason: type);
      await close();
    }

    // ── ~thispoly ───────────────────────────────────────────────────────────
    at = await open('~thispoly', slug: 'thispoly', heading: 'sits in a ~poly');
    expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');
    Future<String> map() => messageText(310, 520);
    expect(await map(), '0 0 0');
    // Note 1: three busy voices, a dropped fourth note, a note-off frees one.
    await click(60, 140);
    await click(230, 140);
    await click(400, 140);
    expect(loudness(), allOf(greaterThan(0.15), lessThan(0.5)));
    await click(370, 260); // busymap 1
    expect(await map(), '1 1 1');
    await click(60, 260); // 74: no free voice
    await click(230, 200); // 65 off
    await click(370, 260);
    expect(await map(), '1 0 1');
    await click(60, 260); // 74 takes voice 2
    await click(370, 260);
    expect(await map(), '1 1 1');
    // Note 2: a bang through .in 1; .out 0 and the voice number.
    await click(60, 320);
    expect([await number(200, 520), await number(440, 520)], ['3', '3']);
    await click(170, 320); // target 2
    await click(60, 320);
    expect([await number(200, 520), await number(440, 520)], ['2', '2']);
    await click(290, 320); // target 0
    // Note 3: mute voice 2, and back.
    await click(60, 380);
    await click(490, 260); // mutemap 1
    expect(await map(), '0 1 0');
    await click(180, 380);
    await click(490, 260);
    expect(await map(), '0 0 0');
    // Note 4: automute; every voice freed is muted.
    await click(300, 380);
    await click(230, 260); // allnotesoff
    await click(490, 260);
    expect(await map(), '1 1 1');
    expect(loudness(), lessThan(1e-4));
    await click(430, 380); // automute 0
    await openWindow(
      60,
      460,
      name: 'drone',
      inside: {
        '.in 0',
        '.unpack 0 0',
        '.mtof',
        '~sine',
        '~* 0',
        '~out 0',
        './ 127',
        '.in 1',
        '~thispoly',
        '.out 0',
      },
    );
    await close();

    // ── ~in .out ────────────────────────────────────────────────────────────
    at = await open(
      '~in',
      slug: 'poly-in-out',
      heading: 'three resonant filters on one sawtooth',
    );
    expect(loudness(), lessThan(1e-4), reason: 'the toggle starts off');
    spec = at('~spectroscope', 240, 440);
    double h(PatchSpectrumFrame f, int n) => mag(f, 110.0 * n);
    Future<List<String>> report() async => [
      await number(240, 380),
      await number(350, 380),
    ];
    // Note 1: one band on 1000 Hz, then the vowel.
    await tap(toggleAt(60, 140));
    expect(loudness(), allOf(greaterThan(0.1), lessThan(0.5)));
    var f = spectrum(spec);
    expect(h(f, 9), greaterThan(h(f, 7) * 3), reason: 'one band');
    await click(200, 140);
    expect(await report(), ['770', '1']);
    await click(370, 140);
    await click(550, 140);
    expect(await report(), ['2860', '3']);
    f = spectrum(spec);
    for (final n in [7, 11, 26]) {
      expect(h(f, n), greaterThan(h(f, n - 2) * 2), reason: 'band at $n');
    }
    // Note 3: target 2, then 1650.
    await click(200, 200);
    await click(310, 200);
    expect(await report(), ['1650', '2']);
    f = spectrum(spec);
    expect(h(f, 15), greaterThan(h(f, 11) * 2), reason: 'voice 2 moved');
    // Note 4: target 0, every voice reports.
    await click(420, 200);
    await click(310, 200);
    expect(await report(), ['1650', '3']);
    await tap(toggleAt(60, 140));
    loudness(40);
    expect(loudness(), lessThan(1e-4));
    await openWindow(
      60,
      320,
      name: 'bands',
      inside: {'~in 0', '.in 1', '~reson 1 1000 20', '~out 0', '.out 0'},
    );
    await close();
    await openTutorialBySearch(tester, '.out');
    expect(library.tutorial?.slug, 'poly-in-out');
    await close();

    // ── .polymidiin ─────────────────────────────────────────────────────────
    at = await open(
      '.polymidiin',
      slug: 'polymidiin',
      heading: 'carries a MIDI message as bytes',
    );
    expect(loudness(), lessThan(1e-4), reason: 'no note, no sound');
    spec = at('~spectroscope', 240, 440);
    // Note 1: three note-ons, and a note-off for 67.
    await click(60, 140);
    await click(260, 140);
    await click(460, 140);
    f = spectrum(spec);
    expect(sounding(f, [60, 64, 67]), [60, 64, 67]);
    final one = mag(f, mtof(64));
    await click(460, 200);
    loudness(blockAt(600));
    expect(sounding(spectrum(spec), [60, 64, 67]), [60, 64]);
    // Note 3: poly pressure doubles the voice holding 64 only.
    await click(60, 260);
    f = spectrum(spec);
    expect(mag(f, mtof(64)), closeTo(one * 2, one * 0.1), reason: '64');
    expect(mag(f, mtof(60)), closeTo(one, one * 0.15), reason: '60');
    await click(260, 260);
    // Note 4: allnotesoff.
    await click(460, 260);
    loudness(blockAt(600));
    expect(loudness(), lessThan(1e-4));
    await openWindow(
      60,
      380,
      name: 'keys',
      inside: {
        '.polymidiin',
        '.route 144 128 160',
        '.unpack 0 0',
        '.mtof',
        '~tri',
        '~*',
        '~* 1',
        '~out 0',
        './ 127',
        '~adsr 10 100 0.6 400',
        '~thispoly',
        '.+ 1',
      },
    );
    await close();

    expect(library.tutorial, isNull);
    expect(
      project.registry.childrenOfKind(RegistryKinds.patch).length,
      patchCount,
      reason: 'opening tutorials never touches the project',
    );

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await engine.dispose();
    await yse.dispose();
    project.dispose();
    appSettings.dispose();
    session.dispose();
    await tester.binding.setSurfaceSize(null);
  });
}
