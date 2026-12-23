import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/design/widgets/patcher/patch_level_meter.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/shell/bottom_status/cpu_chip.dart';
import 'package:phi/surfaces/midi/piano_roll_editor.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/slots/track_status_row.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:yse/yse.dart';

import 'test_support/playing_app.dart';

/// What the whole app updates for a screen reader while clips play (issue #748).
void main() {
  /// Less than the beat of half a second.
  const partOfABeat = Duration(milliseconds: 400);

  late int updates;
  void onUpdate() => updates++;

  setUp(() => updates = 0);

  SemanticsOwner owner(WidgetTester tester) =>
      tester.binding.renderViews.single.owner!.semanticsOwner!;

  /// The widgets that a screen reader can reach and that wait for an update.
  Set<String> marked(WidgetTester tester) {
    final found = <String>{};
    void visit(RenderObject object) {
      if (object.debugNeedsSemanticsUpdate) {
        found.add('${object.debugCreator ?? object}');
      }
      object.visitChildrenForSemantics(visit);
    }

    visit(tester.binding.renderViews.single);
    return found;
  }

  Future<void> untilNextBeat(PlayingApp app) async {
    int beat() => app.player(0).position.value.floor();
    final now = beat();
    while (beat() == now) {
      await app.run(const Duration(milliseconds: 8));
    }
  }

  /// Between two beats the meters, the CPU load, the lines and the playhead move.
  /// None of that may update the tree, or even make it look for changes.
  Future<void> expectQuietBetweenBeats(
    WidgetTester tester,
    PlayingApp app,
  ) async {
    await untilNextBeat(app);
    owner(tester).addListener(onUpdate);
    final seen = <String>{};
    final frames = await app.run(
      partOfABeat,
      onPainted: () => seen.addAll(marked(tester)),
    );
    owner(tester).removeListener(onUpdate);
    expect(frames, greaterThan(5));
    expect(seen, isEmpty);
    expect(updates, 0);
  }

  testWidgets('nothing between two beats, with many tracks', (tester) async {
    final app = await PlayingApp.start(
      tester,
      bars: [for (var i = 0; i < 16; i++) i % 5 + 1],
    );
    await expectQuietBetweenBeats(tester, app);
    await app.dispose();
  });

  testWidgets('nothing for the playhead in the piano roll', (tester) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    await tester.tap(
      find.descendant(
        of: find.byKey(SlotCellView.keyFor(SlotCell(app.track(0), 0))),
        matching: find.text('c0'),
      ),
    );
    await app.run(const Duration(seconds: 1));
    expect(find.byType(PianoRollEditor), findsOneWidget);
    await expectQuietBetweenBeats(tester, app);
    await app.dispose();
  });

  testWidgets('nothing for the meters of the Mix surface', (tester) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    app.layout.activate('mix');
    await app.run(const Duration(seconds: 1));
    await expectQuietBetweenBeats(tester, app);
    await app.dispose();
  });

  testWidgets('nothing for the meters and graphs of a patch', (tester) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    await app.showPatch([
      Obj.dMeter,
      Obj.dGridmeter,
      Obj.dScope,
      Obj.dSpectroscope,
    ]);
    double level() =>
        tester.widget<PatchLevelMeter>(find.byType(PatchLevelMeter)).level;
    final before = level();
    await expectQuietBetweenBeats(tester, app);
    expect(level(), isNot(before));
    await app.dispose();
  });

  testWidgets('the position on a beat', (tester) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    await untilNextBeat(app);
    owner(tester).addListener(onUpdate);
    await app.run(const Duration(seconds: 2));
    // At 120 BPM, for both tracks at once.
    expect(updates, inInclusiveRange(3, 4));
    owner(tester).removeListener(onUpdate);

    final beat = app.player(0).position.value.floor();
    expect(
      tester.getSemantics(find.byKey(TrackStatusRow.positionKey).first).label,
      '${beat ~/ 4 + 1}.${beat % 4 + 1}',
    );
    await app.dispose();
  });

  testWidgets('a fader that is moved, and the controls next to it', (
    tester,
  ) async {
    final app = await PlayingApp.start(tester, bars: [4, 4]);
    Finder inStrip(Finder what) => find.descendant(
      of: find.byKey(TrackColumn.keyFor(app.track(1))),
      matching: what,
    );
    final fader = inStrip(find.byKey(ChannelStrip.faderHitAreaKey));
    Matcher faderAt(String value) => isSemantics(
      label: 't1 volume',
      value: value,
      isSlider: true,
      hasIncreaseAction: true,
      hasDecreaseAction: true,
    );
    expect(tester.getSemantics(fader), faderAt('100 %'));

    await tester.tapAt(tester.getCenter(fader));
    await app.run(partOfABeat);
    expect(tester.getSemantics(fader), faderAt('50 %'));

    tester.semantics.increase(find.semantics.byLabel('t1 volume'));
    await app.run(partOfABeat);
    expect(tester.getSemantics(fader), faderAt('55 %'));

    for (final label in ['M', 'S', '●']) {
      expect(
        tester.getSemantics(inStrip(find.text(label))),
        isSemantics(label: label, hasTapAction: true),
      );
    }
    expect(
      tester.getSemantics(find.byType(CpuChip)),
      isSemantics(label: 'CPU', value: '1 %'),
    );

    await tester.tap(inStrip(find.text('M')));
    await app.run(partOfABeat);
    expect(tester.getSemantics(inStrip(find.text('muted'))).label, 'muted');
    await app.dispose();
  });
}
