import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/tracks/slots/clip_slot.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/slots/track_status_row.dart';

import 'test_support/playing_app.dart';

/// How many frames the whole app draws while clips play (issue #747).
void main() {
  const time = Duration(seconds: 4);

  Future<void> openPianoRoll(WidgetTester tester, PlayingApp app) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(SlotCellView.keyFor(SlotCell(app.track(0), 0))),
        matching: find.text('c0'),
      ),
    );
    await app.run(const Duration(seconds: 1));
    expect(find.byType(PianoRollEditor), findsOneWidget);
  }

  testWidgets('more tracks do not take more frames than the meters do', (
    tester,
  ) async {
    final two = await PlayingApp.start(tester, bars: [4, 4]);
    expect(find.byType(PianoRollEditor), findsNothing);
    var ticks = 0;
    two.player(0).position.addListener(() => ticks++);
    final frames = await two.run(time) / time.inSeconds;
    expect(frames, inInclusiveRange(18, 25));
    // The engine side goes on at the full rate.
    expect(ticks / time.inSeconds, greaterThan(60));
    await two.dispose();

    // Clips of different lengths, so that their lines do not move together.
    final sixteen = await PlayingApp.start(
      tester,
      bars: [for (var i = 0; i < 16; i++) i % 5 + 1],
    );
    expect(await sixteen.run(time) / time.inSeconds, lessThanOrEqualTo(25));
    await sixteen.dispose();
  });

  testWidgets('in silence, only a new beat or pixel takes a frame', (
    tester,
  ) async {
    final app = await PlayingApp.start(tester, bars: [64]);
    final width = tester.getSize(find.byKey(ClipSlot.progressKey)).width * 1.6;
    // 64 bars of 4 beats at 120 BPM.
    final pixels = width * time.inSeconds / 128;
    final frames = await app.run(time, silent: true);
    // Two beats per second.
    expect(frames, inInclusiveRange(pixels.floor(), 8 + pixels.ceil() + 1));
    await app.dispose();
  });

  testWidgets('the meters share the frames of the playhead in the piano roll', (
    tester,
  ) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    await openPianoRoll(tester, app);
    // One per tick of 16 ms.
    expect(await app.run(time) / time.inSeconds, inInclusiveRange(60, 63));
    await app.dispose();
  });

  testWidgets('what plays in a hidden tab takes no frames', (tester) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    await openPianoRoll(tester, app);
    app.layout.activate('mix');
    await app.run(const Duration(seconds: 1), silent: true);
    expect(await app.run(time, silent: true), 0);

    app.layout.activate('tracks');
    await tester.pump();
    final beat = app.player(0).position.value.floor();
    expect(
      tester
          .widgetList<Text>(find.byKey(TrackStatusRow.positionKey))
          .map((text) => text.data),
      everyElement('${beat ~/ 4 + 1}.${beat % 4 + 1}'),
    );
    await app.dispose();
  });
}
