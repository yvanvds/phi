import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/tokens/phi_colors.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/design/widgets/channel_strip/fader_meter_painter.dart';
import 'package:phi/design/widgets/channel_strip/level_readout_painter.dart';
import 'package:phi/design/widgets/channel_strip/output_meters.dart';

void main() {
  group('ChannelStrip', () {
    Widget host({
      String name = 'drum',
      double volume = 0.5,
      double peak = 0.0,
      ValueListenable<double>? peaks,
      bool muted = false,
      bool soloed = false,
      bool isMaster = false,
      ValueChanged<double>? onVolumeChanged,
      VoidCallback? onVolumeChangeStart,
      VoidCallback? onVolumeChangeEnd,
      VoidCallback? onMuteToggle,
      VoidCallback? onSoloToggle,
      ValueChanged<String>? onRename,
      VoidCallback? onRemove,
      List<double>? outputPeaks,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: Center(
            child: ChannelStrip(
              name: name,
              volume: volume,
              peak: peaks ?? AlwaysStoppedAnimation(peak),
              muted: muted,
              soloed: soloed,
              voiceColor: PhiColors.voice1,
              voiceGlow: PhiColors.voice1Soft,
              isMaster: isMaster,
              outputPeaks: outputPeaks == null
                  ? null
                  : AlwaysStoppedAnimation(outputPeaks),
              onVolumeChanged: onVolumeChanged ?? (_) {},
              onVolumeChangeStart: onVolumeChangeStart,
              onVolumeChangeEnd: onVolumeChangeEnd,
              onMuteToggle: onMuteToggle,
              onSoloToggle: onSoloToggle,
              onRename: onRename,
              onRemove: onRemove,
            ),
          ),
        ),
      );
    }

    testWidgets('renders one meter bar per output when given output peaks', (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          name: 'master',
          isMaster: true,
          outputPeaks: const [0.2, 0.5, 0.9],
        ),
      );

      expect(find.byKey(ChannelStrip.outputMeterKey(0)), findsOneWidget);
      expect(find.byKey(ChannelStrip.outputMeterKey(1)), findsOneWidget);
      expect(find.byKey(ChannelStrip.outputMeterKey(2)), findsOneWidget);
      expect(find.byKey(ChannelStrip.outputMeterKey(3)), findsNothing);
    });

    // Issue #458: a device with many outputs (ALSA `default` under PipeWire
    // reports 128) overflowed the master strip, because the fixed 2px gaps
    // alone outgrew the 68px meter row. Every output keeps its bar, inside the
    // strip, for any count; the gaps survive only while they fit.
    for (final count in const [2, 6, 17, 18, 94, 128]) {
      testWidgets('keeps $count output bars within the master strip', (
        tester,
      ) async {
        await tester.pumpWidget(
          host(
            name: 'master',
            isMaster: true,
            outputPeaks: List<double>.generate(count, (i) => (i % 10) / 10),
          ),
        );

        expect(tester.takeException(), isNull);
        final strip = tester.getRect(find.byType(ChannelStrip));
        final first = tester.getRect(
          find.byKey(ChannelStrip.outputMeterKey(0)),
        );
        final last = tester.getRect(
          find.byKey(ChannelStrip.outputMeterKey(count - 1)),
        );
        expect(find.byKey(ChannelStrip.outputMeterKey(count)), findsNothing);
        expect(first.left, greaterThanOrEqualTo(strip.left));
        expect(last.right, lessThanOrEqualTo(strip.right));

        final second = tester.getRect(
          find.byKey(ChannelStrip.outputMeterKey(1)),
        );
        final gap = second.left - first.right;
        // 68px of meter row fits 17 bars with 2px gaps (each bar >= 2px).
        expect(gap, closeTo(count <= 17 ? 2.0 : 0.0, 0.01));
      });
    }

    testWidgets('renders no per-output bars when output peaks are empty', (
      tester,
    ) async {
      await tester.pumpWidget(host(name: 'pad'));

      expect(find.byKey(ChannelStrip.outputMeterKey(0)), findsNothing);
    });

    testWidgets('renders name and mute/solo buttons for a user strip', (
      tester,
    ) async {
      await tester.pumpWidget(host(name: 'pad'));

      expect(find.text('pad'), findsOneWidget);
      expect(find.text('M'), findsOneWidget);
      expect(find.text('S'), findsOneWidget);
    });

    testWidgets('hides mute/solo buttons on the master strip', (tester) async {
      await tester.pumpWidget(host(name: 'master', isMaster: true));

      expect(find.text('master'), findsOneWidget);
      expect(find.text('M'), findsNothing);
      expect(find.text('S'), findsNothing);
    });

    testWidgets('reads "muted" instead of a dB value when muted', (
      tester,
    ) async {
      await tester.pumpWidget(host(peak: 0.5, muted: true));

      expect(find.text('muted'), findsOneWidget);
    });

    T? painterOf<T extends CustomPainter>(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((paint) => paint.painter)
        .whereType<T>()
        .singleOrNull;

    testWidgets('a new level is painted, and nothing is built or told (#748)', (
      tester,
    ) async {
      final peaks = ValueNotifier(0.2);
      addTearDown(peaks.dispose);
      await tester.pumpWidget(host(peaks: peaks));
      final meter = painterOf<FaderMeterPainter>(tester)!;
      final readout = painterOf<LevelReadoutPainter>(tester);
      var updates = 0;
      void onUpdate() => updates++;
      final owner = tester.binding.renderViews.single.owner!.semanticsOwner!
        ..addListener(onUpdate);

      peaks.value = 0.7;
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
      expect(meter.level(), 0.7);
      expect(painterOf<FaderMeterPainter>(tester), same(meter));
      expect(painterOf<LevelReadoutPainter>(tester), same(readout));
      expect(updates, 0);
      owner.removeListener(onUpdate);

      // Less than a pixel of the meter and a tenth in the readout.
      peaks.value = 0.7001;
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a muted strip has no meter', (tester) async {
      await tester.pumpWidget(host(peak: 0.5, muted: true));
      expect(painterOf<FaderMeterPainter>(tester), isNull);
      expect(painterOf<LevelReadoutPainter>(tester), isNull);
    });

    test('the readout is the level in dB', () {
      expect(LevelReadoutPainter.format(0), '−∞');
      expect(LevelReadoutPainter.format(0.5), '−10.0');
      expect(LevelReadoutPainter.format(1.4), '−0.0');
    });

    testWidgets('fewer outputs while the bars are painted is no error', (
      tester,
    ) async {
      final peaks = ValueNotifier([0.1, 0.2, 0.3]);
      addTearDown(peaks.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: OutputMeters(peaks: peaks)),
        ),
      );
      peaks.value = [0.5];
      await tester.pump();
      expect(find.byKey(OutputMeters.keyFor(0)), findsOneWidget);
      expect(find.byKey(OutputMeters.keyFor(1)), findsNothing);
      peaks.value = [];
      await tester.pump();
      expect(find.byKey(OutputMeters.keyFor(0)), findsNothing);
    });

    testWidgets('a screen reader gets the fader and its volume', (
      tester,
    ) async {
      Matcher fader(String value) => isSemantics(
        label: 'drum volume',
        value: value,
        isSlider: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        hasTapAction: false,
        hasScrollUpAction: false,
        hasScrollDownAction: false,
      );
      SemanticsNode node() =>
          tester.getSemantics(find.byKey(ChannelStrip.faderHitAreaKey));
      await tester.pumpWidget(host(volume: 0.5));
      expect(node(), fader('50 %'));
      await tester.pumpWidget(host(volume: 0.75));
      expect(node(), fader('75 %'));
    });

    testWidgets('a screen reader moves the fader in whole edits (#749)', (
      tester,
    ) async {
      final events = <String>[];
      await tester.pumpWidget(
        host(
          volume: 0.7,
          onVolumeChangeStart: () => events.add('start'),
          onVolumeChanged: (volume) => events.add('$volume'),
          onVolumeChangeEnd: () => events.add('end'),
        ),
      );
      final fader = find.semantics.byLabel('drum volume');
      tester.semantics.increase(fader);
      expect(events, ['start', '0.75', 'end']);
      events.clear();
      tester.semantics.decrease(fader);
      expect(events, ['start', '0.65', 'end']);
    });

    testWidgets('tap near the bottom of the fader emits a small volume', (
      tester,
    ) async {
      double? captured;
      await tester.pumpWidget(
        host(volume: 1.0, onVolumeChanged: (v) => captured = v),
      );

      final faderRect = tester.getRect(
        find.byKey(ChannelStrip.faderHitAreaKey),
      );
      await tester.tapAt(Offset(faderRect.center.dx, faderRect.bottom - 5));
      await tester.pump();

      expect(captured, isNotNull);
      expect(captured!, lessThan(0.1));
    });

    testWidgets('drag upward emits an increasing volume', (tester) async {
      final emitted = <double>[];
      await tester.pumpWidget(host(volume: 0.0, onVolumeChanged: emitted.add));

      final faderRect = tester.getRect(
        find.byKey(ChannelStrip.faderHitAreaKey),
      );
      final start = Offset(faderRect.center.dx, faderRect.bottom - 5);
      final end = Offset(faderRect.center.dx, faderRect.top + 5);

      final g = await tester.startGesture(start);
      await g.moveTo(end);
      await g.up();
      await tester.pump();

      expect(emitted, isNotEmpty);
      expect(emitted.last, greaterThan(0.8));
    });

    testWidgets('a fader drag brackets the volume changes with start/end', (
      tester,
    ) async {
      final events = <String>[];
      await tester.pumpWidget(
        host(
          volume: 0.0,
          onVolumeChanged: (v) => events.add('change'),
          onVolumeChangeStart: () => events.add('start'),
          onVolumeChangeEnd: () => events.add('end'),
        ),
      );

      final faderRect = tester.getRect(
        find.byKey(ChannelStrip.faderHitAreaKey),
      );
      final g = await tester.startGesture(
        Offset(faderRect.center.dx, faderRect.bottom - 5),
      );
      await g.moveTo(Offset(faderRect.center.dx, faderRect.center.dy));
      await g.moveTo(Offset(faderRect.center.dx, faderRect.top + 5));
      await g.up();
      await tester.pump();

      // Exactly one start and one end bracket the (many) change events.
      expect(events.first, 'start');
      expect(events.last, 'end');
      expect(events.where((e) => e == 'start'), hasLength(1));
      expect(events.where((e) => e == 'end'), hasLength(1));
      expect(events.where((e) => e == 'change'), isNotEmpty);
    });

    testWidgets('a click-to-set brackets its single change with start/end', (
      tester,
    ) async {
      final events = <String>[];
      await tester.pumpWidget(
        host(
          volume: 1.0,
          onVolumeChanged: (v) => events.add('change'),
          onVolumeChangeStart: () => events.add('start'),
          onVolumeChangeEnd: () => events.add('end'),
        ),
      );

      final faderRect = tester.getRect(
        find.byKey(ChannelStrip.faderHitAreaKey),
      );
      await tester.tapAt(Offset(faderRect.center.dx, faderRect.bottom - 5));
      await tester.pump();

      expect(events, ['start', 'change', 'end']);
    });

    testWidgets('mute button calls onMuteToggle', (tester) async {
      var muteTaps = 0;
      await tester.pumpWidget(host(onMuteToggle: () => muteTaps++));

      await tester.tap(find.text('M'));
      await tester.pump();

      expect(muteTaps, 1);
    });

    testWidgets('solo button calls onSoloToggle', (tester) async {
      var soloTaps = 0;
      await tester.pumpWidget(host(onSoloToggle: () => soloTaps++));

      await tester.tap(find.text('S'));
      await tester.pump();

      expect(soloTaps, 1);
    });

    testWidgets('no remove control when onRemove is null', (tester) async {
      await tester.pumpWidget(host(name: 'pad'));

      expect(find.byKey(ChannelStrip.removeButtonKey), findsNothing);
    });

    testWidgets('the remove control calls onRemove', (tester) async {
      var removes = 0;
      await tester.pumpWidget(host(name: 'pad', onRemove: () => removes++));

      expect(find.byKey(ChannelStrip.removeButtonKey), findsOneWidget);
      await tester.tap(find.byKey(ChannelStrip.removeButtonKey));
      await tester.pump();

      expect(removes, 1);
    });

    testWidgets('a plain header name is not editable without onRename', (
      tester,
    ) async {
      await tester.pumpWidget(host(name: 'pad'));

      // Tapping the label does nothing — no text field appears.
      await tester.tap(find.text('pad'));
      await tester.pump();
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('inline-editing the header name commits through onRename', (
      tester,
    ) async {
      String? renamedTo;
      await tester.pumpWidget(
        host(name: 'pad', onRename: (n) => renamedTo = n),
      );

      // Tap the name to enter edit mode, type a new name, commit with Enter.
      await tester.tap(find.text('pad'));
      await tester.pump();
      expect(find.byType(TextField), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'lead synth');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(renamedTo, 'lead synth');
    });

    // A strip constrained to less than its natural height — the case that
    // bites when a surface is docked in a small pane (issue #287).
    Widget shortHost({
      required double height,
      double volume = 0.5,
      ValueChanged<double>? onVolumeChanged,
    }) {
      return MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              height: height,
              child: ChannelStrip(
                name: 'pad',
                volume: volume,
                peak: const AlwaysStoppedAnimation(0),
                muted: false,
                soloed: false,
                voiceColor: PhiColors.voice1,
                voiceGlow: PhiColors.voice1Soft,
                onVolumeChanged: onVolumeChanged ?? (_) {},
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('shrinks the fader to fit rather than overflowing a short pane', (
      tester,
    ) async {
      await tester.pumpWidget(shortHost(height: 160));

      // No `RenderFlex overflowed` was thrown laying the strip out shorter than
      // its natural height.
      expect(tester.takeException(), isNull);

      // The fader gave up height to fit — shorter than its full design size but
      // still present.
      final faderHeight = tester
          .getSize(find.byKey(ChannelStrip.faderHitAreaKey))
          .height;
      expect(faderHeight, lessThan(160));
      expect(faderHeight, greaterThan(0));

      // Every control still renders — the strip degraded by shrinking, not by
      // clipping its controls away.
      expect(find.text('pad'), findsOneWidget);
      expect(find.text('M'), findsOneWidget);
      expect(find.text('S'), findsOneWidget);
    });

    testWidgets('survives a pane too short even for the fader thumb', (
      tester,
    ) async {
      // An extreme squeeze — shorter than the 12px thumb. The strip may report
      // a (soft, painted) overflow at this size, but must not throw the hard
      // `ArgumentError` an inverted `clamp` range would while placing the thumb.
      await tester.pumpWidget(shortHost(height: 60));

      expect(tester.takeException(), isNot(isA<ArgumentError>()));
      // It still laid the fader out (at a non-negative height).
      final faderHeight = tester
          .getSize(find.byKey(ChannelStrip.faderHitAreaKey))
          .height;
      expect(faderHeight, greaterThanOrEqualTo(0));
    });

    testWidgets('a shrunk fader still maps a bottom tap to a small volume', (
      tester,
    ) async {
      double? captured;
      await tester.pumpWidget(
        shortHost(
          height: 160,
          volume: 1.0,
          onVolumeChanged: (v) => captured = v,
        ),
      );

      final faderRect = tester.getRect(
        find.byKey(ChannelStrip.faderHitAreaKey),
      );
      await tester.tapAt(Offset(faderRect.center.dx, faderRect.bottom - 3));
      await tester.pump();

      // The y→value mapping tracks the actual (shrunk) fader height, so a tap
      // near the bottom is still a near-zero volume.
      expect(captured, isNotNull);
      expect(captured!, lessThan(0.15));
    });
  });
}
