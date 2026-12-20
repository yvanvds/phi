import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/design/widgets/dialog/delete_impact_dialog.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_payload.dart';
import 'package:phi/domain/tracks/track_send.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:phi/surfaces/tracks/master_column.dart';
import 'package:phi/surfaces/tracks/track_color_swatches.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_column_header.dart';
import 'package:phi/surfaces/tracks/track_domain_picker.dart';
import 'package:phi/surfaces/tracks/track_drag_handle.dart';
import 'package:phi/surfaces/tracks/track_group_frame.dart';
import 'package:phi/surfaces/tracks/track_send_row.dart';
import 'package:phi/surfaces/tracks/track_sends.dart';
import 'package:phi/surfaces/tracks/tracks_browser_area.dart';
import 'package:phi/surfaces/tracks/tracks_detail_area.dart';
import 'package:phi/surfaces/tracks/tracks_header.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../../engine/test_doubles/fake_yse_gateway.dart';

/// The Tracks surface (issue #688) on `bass`, `drums` (`kick`, `hat`) and the
/// return `verb`.
void main() {
  late FakeYseGateway gateway;
  late PhiEngine engine;
  late ProjectRegistry registry;
  late SessionState session;
  late TracksController controller;

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  setUp(() {
    gateway = FakeYseGateway();
    engine = PhiEngine(gateway)..start();
    registry = ProjectRegistry();
    for (final name in ['main', 'drum']) {
      registry.createEntity(
        addr('domain.$name'),
        payload: TimeDomain(name: name, tempo: 120),
      );
    }
    registry
      ..createEntity(addr('track.bass'), payload: Track())
      ..createGroup(addr('track.drums'), payload: TrackGroup())
      ..createEntity(addr('track.drums.kick'), payload: Track())
      ..createEntity(addr('track.drums.hat'), payload: Track())
      ..createEntity(addr('track.verb'), payload: ReturnTrack());
    engine.bindProject(registry);
    session = SessionState();
    controller = TracksController(registry: registry, live: engine.tracks);
  });

  tearDown(() async {
    controller.dispose();
    await engine.dispose();
    await gateway.dispose();
    registry.dispose();
    session.dispose();
  });

  Future<void> pumpSurface(
    WidgetTester tester, {
    Size size = const Size(1200, 700),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TracksSurface(
            engine: engine,
            session: session,
            controller: controller,
          ),
        ),
      ),
    );
  }

  List<String> tracks() => [
    for (final (address, _) in TrackTree(registry).all)
      address.segments.join('.'),
  ];
  TrackPayload at(String address) =>
      TrackTree(registry).payloadAt(addr(address))!;

  Finder column(String address) =>
      find.byKey(TrackColumn.keyFor(addr(address)));
  Finder inColumn(String address, Finder what) =>
      find.descendant(of: column(address), matching: what);

  Future<void> pick(WidgetTester tester, Finder button, String item) async {
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text(item).last);
    await tester.pumpAndSettle();
  }

  /// Picks from a drop-down, whose list is inside it in the widget tree.
  Future<void> select(WidgetTester tester, Finder dropDown, String item) async {
    await tester.tap(dropDown);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dropDown, matching: find.text(item)).last,
    );
    await tester.pumpAndSettle();
  }

  Future<void> pickFromMenu(WidgetTester tester, String address, String item) =>
      pick(
        tester,
        inColumn(address, find.byKey(TrackColumnHeader.menuKey)),
        item,
      );

  Future<void> drag(WidgetTester tester, String address, Offset to) async {
    final gesture = await tester.startGesture(
      tester.getCenter(inColumn(address, find.byType(TrackDragHandle))),
    );
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Offset leftOf(WidgetTester tester, Finder finder) =>
      tester.getRect(finder).centerLeft + const Offset(10, 0);
  Offset rightOf(WidgetTester tester, Finder finder) =>
      tester.getRect(finder).centerRight - const Offset(20, 0);

  group('columns', () {
    testWidgets('one per track, groups framed, returns and master at the '
        'right', (tester) async {
      await pumpSurface(tester);

      expect(find.byType(TrackColumn), findsNWidgets(5));
      final frame = find.byType(TrackGroupFrame);
      for (final inside in ['drums', 'drums.kick', 'drums.hat']) {
        expect(
          find.descendant(of: frame, matching: column('track.$inside')),
          findsOneWidget,
        );
      }
      double x(Finder finder) => tester.getRect(finder).left;
      expect(x(column('track.bass')), lessThan(x(column('track.drums'))));
      expect(
        x(column('track.verb')),
        greaterThan(x(column('track.drums.hat'))),
      );
      expect(
        x(find.byType(MasterColumn)),
        greaterThan(x(column('track.verb'))),
      );
      expect(
        tester.getRect(find.byType(MasterColumn)).right,
        greaterThan(1180),
      );
    });

    testWidgets('adds a track, a group and a return', (tester) async {
      await pumpSurface(tester);
      for (final what in ['track', 'group', 'return']) {
        await pick(tester, find.byKey(TracksHeader.addKey), 'add $what');
        expect(column('track.${what}_1'), findsOneWidget);
      }
    });

    testWidgets('without tracks it says how to add one', (tester) async {
      registry
        ..remove(addr('track.bass'))
        ..remove(addr('track.drums'));
      await pumpSurface(tester);
      expect(find.textContaining('no tracks yet'), findsOneWidget);
    });

    testWidgets('renames in place', (tester) async {
      await pumpSurface(tester);
      // The first click selects the track, the second edits its name.
      await tester.tap(inColumn('track.bass', find.text('bass')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await tester.tap(inColumn('track.bass', find.text('bass')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Sub Bass');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(column('track.sub_bass'), findsOneWidget);
      expect(tracks().first, 'sub_bass');
    });

    testWidgets('the menu duplicates and colours, a right-click opens it too', (
      tester,
    ) async {
      await pumpSurface(tester);
      await pickFromMenu(tester, 'track.bass', 'duplicate');
      expect(tracks().take(2), ['bass', 'bass_copy']);

      await tester.tap(
        inColumn('track.bass', find.byType(TrackColumnHeader)),
        buttons: kSecondaryButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(TrackColorSwatches.keyFor('voice5')));
      await tester.pumpAndSettle();
      expect(at('track.bass').color, 'voice5');
      expect(find.text('duplicate'), findsNothing);
    });
  });

  group('strip', () {
    testWidgets('one fader drag is one undo step', (tester) async {
      await pumpSurface(tester);
      final fader = inColumn(
        'track.bass',
        find.byKey(ChannelStrip.faderHitAreaKey),
      );
      final gesture = await tester.startGesture(tester.getCenter(fader));
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(0, 12));
        await tester.pump();
      }
      expect((at('track.bass')).volume, 1, reason: 'not saved while dragging');
      final live = engine.tracks.stripAt(addr('track.bass'))!.volume;
      expect(live, lessThan(0.5));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(at('track.bass').volume, live);

      controller.undoScope.undo();
      expect(at('track.bass').volume, 1);
      expect(controller.undoScope.canUndo, isFalse);
    });

    testWidgets('a swipe that scrolls the columns leaves the fader alone', (
      tester,
    ) async {
      await pumpSurface(tester, size: const Size(700, 700));
      final fader = inColumn(
        'track.bass',
        find.byKey(ChannelStrip.faderHitAreaKey),
      );
      final gesture = await tester.startGesture(tester.getCenter(fader));
      await tester.pump(const Duration(milliseconds: 200));
      final strip = engine.tracks.stripAt(addr('track.bass'))!;
      expect(strip.volume, closeTo(0.5, 0.05));
      final before = tester.getTopLeft(fader).dx;
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(-12, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(fader).dx, lessThan(before));
      expect(strip.volume, 1);
      expect(controller.undoScope.canUndo, isFalse);
    });

    testWidgets('mute, and solo except on a return', (tester) async {
      await pumpSurface(tester);
      await tester.tap(inColumn('track.drums', find.text('M')));
      await tester.tap(inColumn('track.drums.kick', find.text('S')));
      await tester.pumpAndSettle();
      expect(at('track.drums').muted, isTrue);
      expect(at('track.drums.kick').soloed, isTrue);
      expect(inColumn('track.verb', find.text('M')), findsOneWidget);
      expect(inColumn('track.verb', find.text('S')), findsNothing);
    });

    testWidgets('the domain picker is only on tracks', (tester) async {
      await pumpSurface(tester);
      await select(
        tester,
        inColumn('track.bass', find.byType(TrackDomainPicker)),
        'drum',
      );
      expect((at('track.bass') as Track).domain, addr('domain.drum'));
      expect(
        inColumn('track.drums', find.byType(TrackDomainPicker)),
        findsNothing,
      );
      expect(
        inColumn('track.verb', find.byType(TrackDomainPicker)),
        findsNothing,
      );
    });

    testWidgets('a send: add, level, before the fader, remove', (tester) async {
      await pumpSurface(tester);
      expect(
        inColumn('track.verb', find.byKey(TrackSends.addKey)),
        findsNothing,
        reason: 'no other return to send to',
      );
      await select(
        tester,
        inColumn('track.bass', find.byKey(TrackSends.addKey)),
        'verb',
      );
      expect(at('track.bass').sends, [TrackSend(to: addr('track.verb'))]);
      expect(
        inColumn('track.bass', find.byKey(TrackSends.addKey)),
        findsNothing,
      );

      await tester.drag(
        inColumn('track.bass', find.byKey(TrackSendRow.levelKey)),
        const Offset(0, 60),
      );
      await tester.pumpAndSettle();
      final level = at('track.bass').sends.single.level;
      expect(level, inExclusiveRange(0.3, 0.8));
      controller.undoScope.undo();
      await tester.pumpAndSettle();
      expect(at('track.bass').sends.single.level, 1);

      await tester.tap(inColumn('track.bass', find.text('POST')));
      await tester.pumpAndSettle();
      expect(at('track.bass').sends.single.preFader, isTrue);

      await tester.tap(
        inColumn('track.bass', find.byKey(TrackSendRow.removeKey)),
      );
      await tester.pumpAndSettle();
      expect(at('track.bass').sends, isEmpty);
    });

    testWidgets('the master fader sets the saved level', (tester) async {
      await pumpSurface(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(MasterColumn),
          matching: find.byKey(ChannelStrip.faderHitAreaKey),
        ),
      );
      await tester.pumpAndSettle();
      expect(session.masterVolume.value, closeTo(0.5, 0.05));
      expect(engine.masterChannel.volume, session.masterVolume.value);
    });

    testWidgets('master has a meter per output', (tester) async {
      engine.masterChannel.applyOutputPeaks(const [0.1, 0.2, 0.3, 0.4]);
      await pumpSurface(tester);
      expect(find.byKey(ChannelStrip.outputMeterKey(3)), findsOneWidget);
      expect(find.byKey(ChannelStrip.outputMeterKey(4)), findsNothing);
    });
  });

  group('drag', () {
    testWidgets('onto the edge of a group: last in the group', (tester) async {
      await pumpSurface(tester);
      final frame = tester.getRect(find.byType(TrackGroupFrame));
      await drag(tester, 'track.bass', frame.centerRight - const Offset(10, 0));
      expect(tracks(), [
        'drums',
        'drums.kick',
        'drums.hat',
        'drums.bass',
        'verb',
      ]);
      controller.undoScope.undo();
      expect(tracks().first, 'bass');
    });

    testWidgets('onto a half of a column: in front of it or after it', (
      tester,
    ) async {
      await pumpSurface(tester);
      await drag(
        tester,
        'track.bass',
        leftOf(tester, column('track.drums.hat')),
      );
      expect(tracks().take(4), [
        'drums',
        'drums.kick',
        'drums.bass',
        'drums.hat',
      ]);
      await drag(
        tester,
        'track.drums.kick',
        rightOf(tester, column('track.drums.bass')),
      );
      expect(tracks().take(4), [
        'drums',
        'drums.bass',
        'drums.kick',
        'drums.hat',
      ]);
    });

    testWidgets("onto the group's own column: in front of it, or first in it", (
      tester,
    ) async {
      await pumpSurface(tester);
      await drag(
        tester,
        'track.drums.hat',
        rightOf(tester, column('track.drums')),
      );
      expect(tracks().take(4), ['bass', 'drums', 'drums.hat', 'drums.kick']);
      await drag(
        tester,
        'track.drums.hat',
        leftOf(tester, column('track.drums')),
      );
      expect(tracks().take(3), ['bass', 'hat', 'drums']);
    });

    testWidgets('onto the free room: out of the group, last', (tester) async {
      await pumpSurface(tester);
      final frame = tester.getRect(find.byType(TrackGroupFrame));
      await drag(
        tester,
        'track.drums.kick',
        frame.centerRight + const Offset(60, 0),
      );
      expect(tracks(), ['bass', 'drums', 'drums.hat', 'verb', 'kick']);
    });

    testWidgets('after a rename it still lands in the right place', (
      tester,
    ) async {
      await pumpSurface(tester);
      controller
        ..rename(addr('track.drums'), 'perc')
        ..rename(addr('track.perc.hat'), 'ride');
      await tester.pumpAndSettle();
      await drag(
        tester,
        'track.bass',
        leftOf(tester, column('track.perc.ride')),
      );
      expect(tracks().take(4), ['perc', 'perc.kick', 'perc.bass', 'perc.ride']);
    });

    testWidgets('let go over itself, a group over its own track, or a track '
        'over a return: nothing', (tester) async {
      await pumpSurface(tester);
      final before = tracks();
      await drag(
        tester,
        'track.drums.kick',
        rightOf(tester, column('track.drums.kick')),
      );
      await drag(
        tester,
        'track.drums',
        rightOf(tester, column('track.drums.hat')),
      );
      await drag(tester, 'track.bass', leftOf(tester, column('track.verb')));
      await drag(tester, 'track.verb', leftOf(tester, column('track.bass')));
      expect(tracks(), before);
      expect(controller.undoScope.canUndo, isFalse);
    });
  });

  group('delete', () {
    testWidgets('a return in use warns, and takes its sends along', (
      tester,
    ) async {
      registry.updateEntityPayload(
        addr('track.bass'),
        Track(sends: [TrackSend(to: addr('track.verb'))]),
      );
      await pumpSurface(tester);

      await pickFromMenu(tester, 'track.verb', 'delete');
      expect(find.byType(DeleteImpactDialog), findsOneWidget);
      expect(find.textContaining('track.bass'), findsOneWidget);
      await tester.tap(find.text('cancel'));
      await tester.pumpAndSettle();
      expect(tracks(), contains('verb'));

      await pickFromMenu(tester, 'track.verb', 'delete');
      await tester.tap(find.widgetWithText(TextButton, 'delete'));
      await tester.pumpAndSettle();
      expect(column('track.verb'), findsNothing);
      expect(at('track.bass').sends, isEmpty);

      controller.undoScope.undo();
      await tester.pumpAndSettle();
      expect(column('track.verb'), findsOneWidget);
      expect(at('track.bass').sends, hasLength(1));
    });

    testWidgets('a group nothing refers to goes without a question', (
      tester,
    ) async {
      await pumpSurface(tester);
      await pickFromMenu(tester, 'track.drums', 'delete');
      expect(find.byType(DeleteImpactDialog), findsNothing);
      expect(tracks(), ['bass', 'verb']);
    });
  });

  group('areas', () {
    testWidgets('the detail area opens, resizes and closes', (tester) async {
      await pumpSurface(tester);
      double height() => tester.getSize(find.byType(TracksDetailArea)).height;
      expect(height(), TracksDetailArea.closedHeight);

      await tester.tap(find.byKey(TracksDetailArea.toggleKey));
      await tester.pumpAndSettle();
      final opened = height();
      expect(opened, greaterThan(100));
      await tester.drag(
        find.byKey(TracksDetailArea.resizeKey),
        const Offset(0, -80),
      );
      await tester.pumpAndSettle();
      expect(height(), greaterThan(opened + 40));
      await tester.drag(
        find.byKey(TracksDetailArea.resizeKey),
        const Offset(0, 600),
      );
      await tester.pumpAndSettle();
      expect(height(), TracksDetailArea.minHeight);

      await tester.tap(find.byKey(TracksDetailArea.toggleKey));
      await tester.pumpAndSettle();
      expect(height(), TracksDetailArea.closedHeight);
    });

    testWidgets('the browser area opens and closes', (tester) async {
      await pumpSurface(tester);
      double width() => tester.getSize(find.byType(TracksBrowserArea)).width;
      expect(width(), TracksBrowserArea.closedWidth);
      await tester.tap(find.byKey(TracksBrowserArea.toggleKey));
      await tester.pumpAndSettle();
      expect(width(), TracksBrowserArea.openWidth);
    });

    for (final size in const [
      Size(1200, 200),
      Size(300, 700),
      Size(120, 100),
      Size(60, 40),
    ]) {
      testWidgets('fits in $size, with every area open', (tester) async {
        registry.updateEntityPayload(
          addr('track.bass'),
          Track(sends: [TrackSend(to: addr('track.verb'))]),
        );
        engine.masterChannel.applyOutputPeaks(List.filled(8, 0.5));
        await pumpSurface(tester);
        await tester.tap(find.byKey(TracksBrowserArea.toggleKey));
        await tester.tap(find.byKey(TracksDetailArea.toggleKey));
        await tester.pumpAndSettle();
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('without a project it says so', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TracksSurface(engine: engine, session: session, controller: null),
      ),
    );
    expect(find.text('no project loaded'), findsOneWidget);
  });
}
