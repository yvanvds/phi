import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/tokens/phi_colors.dart';
import 'package:phi/design/widgets/button/phi_mini_button.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/launch_quantisation.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:phi/surfaces/tracks/detail_header.dart';
import 'package:phi/surfaces/tracks/master_column.dart';
import 'package:phi/surfaces/tracks/slots/clip_slot.dart';
import 'package:phi/surfaces/tracks/slots/empty_slot.dart';
import 'package:phi/surfaces/tracks/slots/queued_blink.dart';
import 'package:phi/surfaces/tracks/slots/scene_launch_buttons.dart';
import 'package:phi/surfaces/tracks/slots/slot_button.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/slots/slot_drag_feedback.dart';
import 'package:phi/surfaces/tracks/slots/slot_progress_painter.dart';
import 'package:phi/surfaces/tracks/slots/slot_record_button.dart';
import 'package:phi/surfaces/tracks/slots/slot_recording.dart';
import 'package:phi/surfaces/tracks/slots/track_status_row.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_domain_picker.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../../domain/tracks/track_fixtures.dart';
import '../../engine/state/tracks/track_players_rig.dart';
import 'surface_in_pane.dart';

/// The clip slots of the Tracks surface (issue #689): `bass` with the clips `a`,
/// `b` and `c`, `keys` with only `c`, and the return `verb`.
void main() {
  late TrackPlayersRig rig;
  late SessionState session;
  late TracksController controller;

  setUp(() {
    rig = TrackPlayersRig()
      ..add('bass', TrackPlayersRig.track())
      ..add('keys', TrackPlayersRig.track(slots: [TrackPlayersRig.slot('c')]));
    rig.registry.createEntity(addr('track.verb'), payload: ReturnTrack());
    session = SessionState();
    controller = TracksController(
      registry: rig.registry,
      live: rig.engine.tracks,
    );
  });

  tearDown(() async {
    controller.dispose();
    session.dispose();
    await rig.dispose();
  });

  Future<void> pumpSurface(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    bool disableAnimations = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // What still plays has a timer.
    addTearDown(rig.engine.tracks.panic);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            disableAnimations: disableAnimations,
          ),
          child: Scaffold(
            body: SurfaceInPane(
              child: TracksSurface(
                engine: rig.engine,
                session: session,
                controller: controller,
              ),
            ),
          ),
        ),
      ),
    );
  }

  SlotCell cell(String track, int row) => SlotCell(addr('track.$track'), row);
  Finder cellAt(String track, int row) =>
      find.byKey(SlotCellView.keyFor(cell(track, row)));
  Finder inCell(String track, int row, Finder what) =>
      find.descendant(of: cellAt(track, row), matching: what);
  Finder inColumn(String track, Finder what) => find.descendant(
    of: find.byKey(TrackColumn.keyFor(addr('track.$track'))),
    matching: what,
  );
  ClipSlot clipSlot(WidgetTester tester, String track, int row) =>
      tester.widget(inCell(track, row, find.byType(ClipSlot)));

  List<TrackSlot?> slots(String track) =>
      TrackTree(rig.registry).trackAt(addr('track.$track'))!.slots;
  List<String?> clips(String track) => [
    for (final slot in slots(track)) slot?.clip.name,
  ];

  String textAt(WidgetTester tester, String track, Key key) =>
      tester.widget<Text>(inColumn(track, find.byKey(key))).data!;

  /// Drags the slot in [from] to [to], with [key] held when it is let go.
  Future<void> drag(
    WidgetTester tester,
    Finder from,
    Finder to, {
    LogicalKeyboardKey? key,
    String? label,
  }) async {
    final gesture = await tester.startGesture(tester.getCenter(from));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(to));
    await tester.pump();
    if (key != null) await tester.sendKeyDownEvent(key);
    await tester.pump();
    if (label != null) {
      expect(
        find.descendant(
          of: find.byType(SlotDragFeedback),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    await gesture.up();
    if (key != null) await tester.sendKeyUpEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> openMenu(WidgetTester tester, String track, int row) async {
    await tester.tap(cellAt(track, row), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  Finder menuItem(String item) => find.ancestor(
    of: find.text(item),
    matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
  );

  Future<void> pick(WidgetTester tester, String item) async {
    await tester.tap(menuItem(item));
    await tester.pumpAndSettle();
  }

  group('drag', () {
    testWidgets('moves', (tester) async {
      await pumpSurface(tester);
      await drag(tester, cellAt('bass', 0), cellAt('keys', 2), label: 'move a');
      expect(clips('bass'), [null, 'b', 'c']);
      expect(clips('keys'), ['c', null, 'a']);
      expect(controller.selectedCell, cell('keys', 2));
      controller.undoScope.undo();
      expect(controller.undoScope.canUndo, isFalse);
      expect(clips('bass'), ['a', 'b', 'c']);
    });

    testWidgets('with Ctrl copies, over what is there', (tester) async {
      await pumpSurface(tester);
      await drag(
        tester,
        cellAt('bass', 0),
        cellAt('keys', 0),
        key: LogicalKeyboardKey.controlLeft,
        label: 'copy a',
      );
      expect(clips('bass'), ['a', 'b', 'c']);
      expect(clips('keys'), ['keys_1']);
      expect(inCell('keys', 0, find.byKey(ClipSlot.ghostKey)), findsNothing);
    });

    testWidgets('with Alt ghosts, and make unique ends that', (tester) async {
      await pumpSurface(tester);
      expect(inCell('bass', 0, find.byKey(ClipSlot.ghostKey)), findsNothing);
      await drag(
        tester,
        cellAt('bass', 0),
        cellAt('keys', 1),
        key: LogicalKeyboardKey.altLeft,
        label: 'ghost a',
      );
      expect(clips('keys'), ['c', 'a']);
      for (final (track, row) in [('bass', 0), ('keys', 1)]) {
        expect(inCell(track, row, find.byKey(ClipSlot.ghostKey)), findsOne);
        expect(inCell(track, row, find.text('×2')), findsOne);
      }
      expect(inCell('bass', 1, find.byKey(ClipSlot.ghostKey)), findsNothing);

      await openMenu(tester, 'keys', 1);
      await pick(tester, 'make unique');
      expect(clips('keys'), ['c', 'keys_1']);
      expect(inCell('bass', 0, find.byKey(ClipSlot.ghostKey)), findsNothing);
      expect(inCell('keys', 1, find.byKey(ClipSlot.ghostKey)), findsNothing);
    });

    testWidgets('on itself, a return or the strip: nothing', (tester) async {
      await pumpSurface(tester);
      for (final to in [
        cellAt('bass', 0),
        find.byKey(TrackColumn.keyFor(addr('track.verb'))),
        inColumn('keys', find.byKey(TrackStatusRow.stopKey)),
      ]) {
        await drag(tester, cellAt('bass', 0), to);
      }
      expect(controller.undoScope.canUndo, isFalse);
    });
  });

  testWidgets('pointing at a ghost, or selecting it, lights up the others', (
    tester,
  ) async {
    await pumpSurface(tester);
    bool isLit(String track, int row) =>
        clipSlot(tester, track, row).highlighted;

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(cellAt('keys', 0)));
    await tester.pump();
    expect(isLit('bass', 2), isTrue);
    expect(isLit('bass', 0), isFalse);
    await mouse.moveTo(tester.getCenter(cellAt('bass', 0)));
    await tester.pump();
    expect(isLit('bass', 2), isFalse);
    expect(isLit('bass', 0), isFalse, reason: 'its clip is in one slot only');

    await tester.tap(cellAt('keys', 0));
    await tester.pumpAndSettle();
    expect(isLit('bass', 2), isTrue);
    expect(clipSlot(tester, 'keys', 0).selected, isTrue);
  });

  testWidgets('a slot shows the length of its clip, or that it is gone', (
    tester,
  ) async {
    await pumpSurface(tester);
    expect(inCell('bass', 0, find.text('1b')), findsOne);
    rig.registry.updateEntityPayload(
      addr('clip.a'),
      TrackPlayersRig.clip([60], bars: 6),
    );
    await tester.pump();
    expect(inCell('bass', 0, find.text('6b')), findsOne);

    rig.registry.remove(addr('clip.a'));
    await tester.pump();
    expect(inCell('bass', 0, find.text('a')), findsOne);
    await tester.tap(inCell('bass', 0, find.byKey(ClipSlot.launchKey)));
    await tester.pump();
    expect(rig.player('bass').queued, isNull);
  });

  testWidgets('without its time domain a track cannot play, and says why', (
    tester,
  ) async {
    await pumpSurface(tester);
    await tester.tap(inColumn('bass', find.byKey(ChannelStrip.armButtonKey)));
    await tester.pumpAndSettle();
    final launch = inCell('bass', 0, find.byKey(ClipSlot.launchKey));
    final record = inCell('bass', 0, find.byKey(ClipSlot.recordKey));
    final recordEmpty = inCell('bass', 3, find.byKey(EmptySlot.recordKey));
    final row = find.byKey(SceneLaunchButtons.keyFor(0));
    SlotButton buttonIn(Finder finder) => tester.widget(
      find.descendant(
        of: finder,
        matching: find.byType(SlotButton),
        matchRoot: true,
      ),
    );
    bool rowIsEnabled() => tester.widget<PhiMiniButton>(row).onPressed != null;
    void expectPlayable(bool playable) {
      expect(buttonIn(launch).onPressed, playable ? isNotNull : isNull);
      expect(buttonIn(record).onPressed, playable ? isNotNull : isNull);
      expect(recordEmpty, playable ? findsOneWidget : findsNothing);
      expect(rowIsEnabled(), playable);
      expect(
        inColumn('bass', find.text('main is gone')),
        playable ? findsNothing : findsOneWidget,
      );
    }

    expectPlayable(true);
    expect(buttonIn(launch).tooltip, 'Launch a');

    rig.registry.remove(addr('domain.main'));
    await tester.pumpAndSettle();
    expectPlayable(false);
    await tester.tap(launch);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(rig.players.isPlaying.value, isFalse);

    // The reason shows on the button itself.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(launch));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('The time domain domain.main is gone'),
      findsOneWidget,
    );
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();

    final domains = inColumn('bass', find.byType(TrackDomainPicker));
    await tester.tap(domains);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: domains, matching: find.text('waltz')).last,
    );
    await tester.pumpAndSettle();
    expectPlayable(true);
    await tester.tap(launch);
    rig.go(1, domain: 'waltz');
    await tester.pump();
    expect(rig.player('bass').playing!.id, 'a');
  });

  testWidgets('+ makes a clip and selects it', (tester) async {
    await pumpSurface(tester);
    await tester.tap(inCell('keys', 3, find.byKey(EmptySlot.createKey)));
    await tester.pumpAndSettle();
    expect(clips('keys'), ['c', null, null, 'keys_1']);
    expect(controller.selectedCell, cell('keys', 3));
  });

  group('keys', () {
    testWidgets('select, launch, duplicate and empty', (tester) async {
      await pumpSurface(tester);
      await tester.tap(cellAt('bass', 0));
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(controller.selectedCell, cell('keys', 1));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(rig.players.isPlaying.value, isFalse);
      expect(controller.undoScope.canUndo, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(controller.selectedCell, cell('bass', 0));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(rig.player('bass').queued!.id, 'a');
      rig.players.stopAll();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(clips('bass'), ['a', 'b', 'c', 'bass_1']);
      expect(controller.selectedCell, cell('bass', 3));

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(clips('bass'), ['a', 'b', 'c', null]);
      expect(rig.registry.contains(addr('clip.bass_1')), isTrue);
      await tester.pumpAndSettle();
    });

    testWidgets('go to the track once its header is clicked', (tester) async {
      await pumpSurface(tester);
      await tester.tap(cellAt('bass', 0));
      await tester.tap(inColumn('bass', find.text('bass')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(clips('bass'), ['a', 'b', 'c']);
    });

    testWidgets('scroll the selected row into view, in every column', (
      tester,
    ) async {
      await pumpSurface(tester, size: const Size(1200, 420));
      await tester.tap(cellAt('bass', 0));
      await tester.pump();
      double top(String track, int row) =>
          tester.getTopLeft(cellAt(track, row)).dy;
      final before = top('keys', 0);
      for (var i = 0; i < 7; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(controller.selectedCell, cell('bass', 7));
      expect(top('keys', 0), lessThan(before));
      expect(top('keys', 0), top('bass', 0));
      expect(
        tester.getCenter(find.byKey(SceneLaunchButtons.keyFor(7))).dy,
        closeTo(tester.getCenter(cellAt('bass', 7)).dy, 1),
      );
      expect(cellAt('bass', 7).hitTestable(), findsOne);
    });
  });

  group('menu', () {
    testWidgets('renames the clip in every slot', (tester) async {
      await pumpSurface(tester);
      await openMenu(tester, 'bass', 2);
      await pick(tester, 'rename clip');
      final field = inCell('bass', 2, find.byType(TextField));
      expect(tester.widget<TextField>(field).controller!.text, 'c');
      // The keys belong to the field now.
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.enterText(field, 'Chorus Riff');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(clips('bass'), ['a', 'b', 'chorus_riff']);
      expect(clips('keys'), ['chorus_riff']);
      expect(inCell('bass', 2, find.byType(TextField)), findsNothing);

      // And to the slots again.
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(clips('bass'), ['a', 'b', null]);
    });

    testWidgets('a click elsewhere ends a rename and has the keys', (
      tester,
    ) async {
      await pumpSurface(tester);
      Future<void> rename(String name) async {
        await openMenu(tester, 'bass', 2);
        await pick(tester, 'rename clip');
        await tester.enterText(inCell('bass', 2, find.byType(TextField)), name);
      }

      await rename('riff');
      await tester.tap(find.byKey(DetailHeader.nameKey));
      await tester.pumpAndSettle();
      expect(clips('bass'), ['a', 'b', 'riff']);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(clips('bass'), ['a', 'b', 'riff']);

      // On a slot, they are for that slot.
      await rename('chorus');
      await tester.tap(cellAt('bass', 0));
      await tester.pumpAndSettle();
      expect(clips('bass'), ['a', 'b', 'chorus']);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(clips('bass'), [null, 'b', 'chorus']);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('sets the loop and the launch quantisation, and empties', (
      tester,
    ) async {
      await pumpSurface(tester);
      await openMenu(tester, 'bass', 0);
      await pick(tester, 'loop');
      expect(slots('bass').first!.loop, isFalse);
      await openMenu(tester, 'bass', 0);
      await pick(tester, 'launch on the beat');
      expect(slots('bass').first!.launch, LaunchQuantisation.beat);

      await openMenu(tester, 'bass', 0);
      expect(
        tester.widget<PopupMenuItem<Object?>>(menuItem('make unique')).enabled,
        isFalse,
      );
      await pick(tester, 'empty');
      expect(clips('bass'), [null, 'b', 'c']);
    });
  });

  group('playing', () {
    testWidgets('queued slots blink, the playing one shows how far it is', (
      tester,
    ) async {
      await pumpSurface(tester);
      bool blinks(String track, int row) => tester
          .widget<QueuedBlink>(inCell(track, row, find.byType(QueuedBlink)))
          .active;
      double? progress(String track, int row) {
        final line = find.descendant(
          of: inCell(track, row, find.byKey(ClipSlot.progressKey)),
          matching: find.byType(CustomPaint),
        );
        final paint = tester.widgetList<CustomPaint>(line).firstOrNull;
        return (paint?.painter as SlotProgressPainter?)?.fraction();
      }

      Future<void> go(double beat) async {
        rig.go(beat);
        await tester.pump();
      }

      expect(textAt(tester, 'bass', TrackStatusRow.nextKey), isEmpty);
      await tester.tap(inCell('bass', 0, find.byKey(ClipSlot.launchKey)));
      await tester.pump();
      expect(controller.selectedCell, isNull);
      expect(blinks('bass', 0), isTrue);
      expect(textAt(tester, 'bass', TrackStatusRow.nextKey), '→ a');

      final start = rig.starts('bass').single;
      await go(start + 2);
      expect(blinks('bass', 0), isFalse);
      expect(progress('bass', 0), closeTo(0.5, 0.001));
      expect(textAt(tester, 'bass', TrackStatusRow.positionKey), '1.3');

      await tester.tap(inCell('bass', 1, find.byKey(ClipSlot.launchKey)));
      await tester.pump();
      expect(blinks('bass', 1), isTrue);
      expect(textAt(tester, 'bass', TrackStatusRow.nextKey), '→ b');
      await go(start + 5);
      expect(progress('bass', 0), isNull);
      expect(progress('bass', 1), closeTo(0.25, 0.001));

      await tester.tap(inColumn('bass', find.byKey(TrackStatusRow.stopKey)));
      await tester.pump();
      expect(textAt(tester, 'bass', TrackStatusRow.nextKey), '→ stop');
      await go(start + 8);
      expect(rig.player('bass').playing, isNull);
      expect(
        inColumn('bass', find.byKey(TrackStatusRow.positionKey)),
        findsNothing,
      );
      await tester.pumpAndSettle();
    });

    testWidgets(
      'a clip that code plays in no slot is in the status row, and in '
      'no slot',
      (tester) async {
        await pumpSurface(tester);
        final keys = addr('track.keys');
        expect(rig.players.playClip(keys, addr('clip.a')), isTrue);
        await tester.pump();
        expect(textAt(tester, 'keys', TrackStatusRow.nextKey), '→ a');

        final start = rig.starts('keys').single;
        rig.go(start + 2);
        await tester.pump();
        final row = find.byType(TrackStatusRow);
        Finder inRow(String text) => inColumn(
          'keys',
          find.descendant(of: row, matching: find.text(text)),
        );
        expect(inRow('a'), findsOneWidget);
        expect(textAt(tester, 'keys', TrackStatusRow.positionKey), '1.3');
        expect(clipSlot(tester, 'keys', 0).position, isNull);

        rig.registry.move(addr('clip.a'), addr('clip.intro'));
        await tester.pump();
        expect(inRow('intro'), findsOneWidget);

        await tester.tap(inColumn('keys', find.byKey(TrackStatusRow.stopKey)));
        await tester.pump();
        expect(textAt(tester, 'keys', TrackStatusRow.nextKey), '→ stop');
        rig.go(start + 4);
        await tester.pumpAndSettle();
        expect(inRow('—'), findsOneWidget);
      },
    );

    testWidgets('a row launches on every track with a slot there, and stop '
        'all stops them', (tester) async {
      await pumpSurface(tester);
      await tester.tap(inCell('bass', 1, find.byKey(ClipSlot.launchKey)));
      rig.go(1);
      await tester.tap(find.byKey(SceneLaunchButtons.keyFor(0)));
      expect(rig.player('bass').queued!.id, 'a');
      expect(rig.player('keys').queued!.id, 'c');
      rig.go(8);
      expect(rig.player('keys').playing!.id, 'c');

      // Row 2 leaves keys alone.
      await tester.tap(find.byKey(SceneLaunchButtons.keyFor(1)));
      expect(rig.player('bass').queued!.id, 'b');
      expect(rig.player('keys').queued, isNull);
      expect(rig.player('keys').isStopping, isFalse);

      await tester.tap(find.byKey(MasterColumn.stopAllKey));
      expect(rig.players.isPlaying.value, isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('without animations a queued slot is dimmed', (tester) async {
      await pumpSurface(tester, disableAnimations: true);
      await tester.tap(inCell('bass', 0, find.byKey(ClipSlot.launchKey)));
      await tester.pump();
      double opacity() => tester
          .widget<FadeTransition>(
            inCell('bass', 0, find.byType(FadeTransition)),
          )
          .opacity
          .value;
      expect(opacity(), 0.5);
      await tester.pump(const Duration(milliseconds: 100));
      expect(opacity(), 0.5);
      rig.players.stopAll();
      await tester.pump();
      expect(opacity(), 1);
    });
  });

  group('the armed track (issue #693)', () {
    Finder arm(String track) =>
        inColumn(track, find.byKey(ChannelStrip.armButtonKey));
    SlotRecording recording(WidgetTester tester, String track, int row) =>
        tester
            .widget<SlotRecordButton>(
              inCell(track, row, find.byType(SlotRecordButton)),
            )
            .recording;

    Future<void> pressArm(WidgetTester tester, String track) async {
      await tester.tap(arm(track));
      await tester.pumpAndSettle();
    }

    testWidgets('only a track has an arm button, and one is armed', (
      tester,
    ) async {
      await pumpSurface(tester);
      expect(arm('verb'), findsNothing);
      expect(find.byType(SlotRecordButton), findsNothing);

      await pressArm(tester, 'bass');
      expect(
        inColumn('bass', find.byType(SlotRecordButton)),
        findsNWidgets(controller.slotRows),
      );
      await pressArm(tester, 'keys');
      expect(inColumn('bass', find.byType(SlotRecordButton)), findsNothing);
      expect(inColumn('keys', find.byType(SlotRecordButton)), findsWidgets);
      await pressArm(tester, 'keys');
      expect(find.byType(SlotRecordButton), findsNothing);
    });

    testWidgets('records into an empty slot, and gives it the keys', (
      tester,
    ) async {
      await pumpSurface(tester, disableAnimations: true);
      await pressArm(tester, 'keys');
      await tester.tap(inCell('keys', 2, find.byKey(EmptySlot.recordKey)));
      await tester.pump();
      expect(clips('keys')[2], 'keys_1');
      expect(controller.selectedCell, cell('keys', 2));
      expect(recording(tester, 'keys', 2), SlotRecording.waiting);

      rig.go(1);
      await tester.pump();
      expect(recording(tester, 'keys', 2), SlotRecording.recording);
      expect(recording(tester, 'keys', 0), SlotRecording.ready);
      final name = inColumn('keys', find.byType(TrackStatusRow));
      expect(
        tester
            .widget<Text>(
              find.descendant(of: name, matching: find.text('keys_1')),
            )
            .style!
            .color,
        PhiColors.hot,
      );

      // The keys are for the slots.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(controller.selectedCell, cell('keys', 1));

      await tester.tap(inCell('keys', 2, find.byKey(ClipSlot.recordKey)));
      await tester.pump();
      expect(rig.engine.tracks.recorder.slot, isNull);
      expect(rig.player('keys').playing, isNotNull);
      expect(recording(tester, 'keys', 2), SlotRecording.ready);
    });

    testWidgets('a clip that is gone cannot be recorded into', (tester) async {
      await pumpSurface(tester);
      await pressArm(tester, 'keys');
      rig.registry.remove(addr('clip.c'));
      await tester.pumpAndSettle();
      await tester.tap(inCell('keys', 0, find.byKey(ClipSlot.recordKey)));
      await tester.pumpAndSettle();
      expect(rig.engine.tracks.recorder.slot, isNull);
    });
  });

  testWidgets('the slots of a track moved into view start at the same row', (
    tester,
  ) async {
    await pumpSurface(tester, size: const Size(1200, 420));
    await tester.drag(
      find.byKey(SceneLaunchButtons.keyFor(1)),
      const Offset(0, -60),
      kind: PointerDeviceKind.touch,
    );
    await tester.pumpAndSettle();
    rig.add('new', Track());
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(cellAt('new', 0)).dy,
      tester.getTopLeft(cellAt('bass', 0)).dy,
    );
    expect(
      tester.getTopLeft(cellAt('bass', 0)).dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(TrackColumn.keyFor(addr('track.bass'))))
            .dy,
      ),
    );
  });

  test('a selected cell follows its track', () {
    controller.selectCell(cell('bass', 1));
    controller.rename(addr('track.bass'), 'sub');
    expect(
      controller.selectedCell,
      SlotCell(EntityAddress.parse('track.sub'), 1),
    );
  });
}
