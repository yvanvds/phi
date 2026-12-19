import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/patch_waveform_mode.dart';
import 'package:phi/domain/patcher/display/patch_waveform_view.dart';
import 'package:phi/engine/bridge/patcher_gateway.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/dsp.dart' show SampleBuffer;
import 'package:yse/yse.dart';

import '../test_support/wall_clock_wait.dart';
import 'display_read_contract.dart';

/// Mounts [inst] once and renders a few blocks of it offline, so a `~plot`
/// takes the messages it was sent (the engine drains them each block).
Future<void> renderBlocks(PatcherGateway gateway, int inst) async {
  final real = gateway as RealPatcherGateway;
  if (!real.isSourceReady(inst)) {
    real.mountAsSource(inst);
    await waitUntilAsync(
      () => real.isSourceReady(inst),
      step: () => System.instance
        ..renderOffline(1)
        ..update(),
    );
    expect(real.isSourceReady(inst), isTrue);
  }
  for (var i = 0; i < 4; i++) {
    System.instance
      ..update()
      ..renderOffline(1);
  }
}

/// The display-object reads (issue #571) through [RealPatcherGateway] and the
/// real engine, headless: the shared contract (which pins the fake to the
/// same answers), then what only audio makes a display show.
void main() {
  var engineUp = false;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    engineUp = true;
  });

  tearDownAll(() {
    if (engineUp) System.instance.close();
  });

  displayReadContract(RealPatcherGateway.new, render: renderBlocks);

  group('with audio', () {
    late RealPatcherGateway gateway;
    late int inst;

    setUp(() {
      gateway = RealPatcherGateway();
      inst = gateway.createInstance();
    });

    tearDown(() => gateway.disposeAll());

    void cable(int from, int to, {int inlet = 0}) => gateway.connect(
      inst,
      fromHandleId: from,
      outlet: 0,
      toHandleId: to,
      inlet: inlet,
    );

    /// Mounts the patch and renders about a second of it, offline.
    Future<void> render() async {
      gateway.mountAsSource(inst);
      await waitUntilAsync(
        () => gateway.isSourceReady(inst),
        step: () => System.instance
          ..renderOffline(1)
          ..update(),
      );
      expect(gateway.isSourceReady(inst), isTrue);
      for (var i = 0; i < 100; i++) {
        System.instance
          ..update()
          ..renderOffline(4);
      }
    }

    test('[~cycle 440] -> [~* 0.5] -> [~meter] reads 0.5', () async {
      final cycle = gateway.createObject(inst, Obj.dCycle, args: '440');
      final gain = gateway.createObject(inst, Obj.dMultiply, args: '0.5');
      final meter = gateway.createObject(inst, Obj.dMeter);
      cable(cycle, gain);
      cable(gain, meter);
      await render();
      final m = gateway.readMeter(inst, meter)!;
      expect(m.level, closeTo(0.5, 0.01));
      expect(m.heldPeak, greaterThanOrEqualTo(m.level));
      expect(m.clip, isFalse);
    });

    test('a ~scope finishes traces, each numbered', () async {
      final phasor = gateway.createObject(inst, Obj.dPhasor, args: '100');
      final scope = gateway.createObject(inst, Obj.dScope, args: '2 64');
      cable(phasor, scope);
      await render();
      final t = gateway.readScope(inst, scope)!;
      expect(t.isEmpty, isFalse);
      expect(t.points, 64);
      expect(t.xy, isFalse);
      for (var i = 0; i < t.points; i++) {
        expect(t.first[i], lessThanOrEqualTo(t.second[i]), reason: 'point $i');
      }
      // The poll's skip: the same trace until a newer one finishes.
      final again = gateway.readScope(inst, scope)!;
      expect(again.showsSameAs(t), again.traceNumber == t.traceNumber);
    });

    test('a ~spectroscope peaks in the bin of its sine', () async {
      final cycle = gateway.createObject(inst, Obj.dCycle, args: '3000');
      final spectrum = gateway.createObject(
        inst,
        Obj.dSpectroscope,
        args: '20 0 1024',
      );
      cable(cycle, spectrum);
      await render();
      final f = gateway.readSpectrum(inst, spectrum)!;
      expect(f.phase, isFalse);
      expect(f.bins, hasLength(513));
      var peak = 0;
      for (var j = 1; j < f.bins.length; j++) {
        if (f.bins[j] > f.bins[peak]) peak = j;
      }
      expect(f.binFrequency(peak), closeTo(3000, f.sampleRate / f.fftSize));
    });

    test(
      'a ~plot shows frames of its signal on the axes it was given',
      () async {
        final cycle = gateway.createObject(inst, Obj.dCycle, args: '750');
        final plot = gateway.createObject(inst, Obj.dPlot, args: '64 1 0 30');
        cable(cycle, plot);
        gateway.sendMessage(inst, plot, 0, 'definerange 0 10 log');
        await render();
        final f = gateway.readPlot(inst, plot)!;
        final s = f.subplots.single;
        expect(s.range.log, isTrue);
        expect(s.range.end, 10);
        expect(s.values.any((v) => v.abs() > 0.9), isTrue);
      },
    );

    test('a ~waveform reads its columns again when the buffer changes', () {
      final tone = SampleBuffer.named('tone')..resize(4800);
      addTearDown(tone.dispose);
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'tone');

      final silent = gateway.readWaveform(inst, view)!;
      expect(silent.maxima, everyElement(0));
      expect(
        identical(gateway.readWaveform(inst, view), silent),
        isTrue,
        reason: 'an unchanged view reuses its columns',
      );

      tone.fillSine();
      final sine = gateway.readWaveform(inst, view)!;
      expect(sine.showsSameAs(silent), isFalse);
      expect(sine.maxima.reduce((a, b) => a > b ? a : b), closeTo(1, 0.01));
      expect(sine.minima.reduce((a, b) => a < b ? a : b), closeTo(-1, 0.01));
    });

    // The contract the node body keeps (issue #647): the mouse's y is the
    // place up the display, 1 at the top and -1 at the bottom, and the object
    // makes it the amplitude `(y - voffset) / vzoom`; `clipdraw 1` holds a
    // drawn amplitude within the ones the view shows, y -1 to 1.
    test('a ~waveform maps the mouse\'s y through vzoom, voffset and '
        'clipdraw', () {
      var n = 0;
      // The extremes a stroke at [y] writes into a fresh buffer, after
      // [settings], and the view that shows it.
      (double, double, PatchWaveformView) stroke(
        List<String> settings,
        double y,
      ) {
        final name = 'contract${n++}';
        gateway.createObject(inst, Obj.dBuffer, args: '$name 100');
        final view = gateway.createObject(inst, Obj.dWaveform, args: name);
        gateway.sendMessage(inst, view, 0, 'mode draw');
        for (final s in settings) {
          gateway.sendMessage(inst, view, 0, s);
        }
        gateway
          ..sendMessage(inst, view, 0, 'mouse 0.4 $y 1')
          ..sendMessage(inst, view, 0, 'mouse 0.6 $y 2')
          ..sendMessage(inst, view, 0, 'mouse 0.6 $y 0');
        final w = gateway.readWaveform(inst, view)!;
        return (
          w.minima.reduce((a, b) => a < b ? a : b),
          w.maxima.reduce((a, b) => a > b ? a : b),
          w,
        );
      }

      // Unzoomed, y is the amplitude.
      expect(stroke([], 0.8).$2, closeTo(0.8, 1e-4));
      // vzoom 0.5 shows twice the range: 10% from the top is 1.6.
      final (_, half, halfView) = stroke(['vzoom 0.5'], 0.8);
      expect(half, closeTo(1.6, 1e-4));
      expect(halfView.verticalZoom, 0.5);
      expect(
        halfView.heightPositionOf(half),
        closeTo(0.1, 1e-4),
        reason: 'drawn where the pointer was',
      );
      expect(stroke(['vzoom 2'], 0.8).$2, closeTo(0.4, 1e-4));
      // voffset moves the zero line: 0.8 is 0.6 above a zero line at 0.2.
      final (_, raised, raisedView) = stroke(['voffset 0.2'], 0.8);
      expect(raised, closeTo(0.6, 1e-4));
      expect(raisedView.verticalOffset, closeTo(0.2, 1e-6));
      expect(stroke(['vzoom 0.5', 'voffset -0.5'], 0.8).$2, closeTo(2.6, 1e-4));
      // Past the view's edge a stroke keeps going without clipdraw...
      expect(stroke(['vzoom 0.5'], 1.5).$2, closeTo(3, 1e-4));
      expect(stroke(['vzoom 0.5'], -1.5).$1, closeTo(-3, 1e-4));
      // ...and with it is held to the amplitudes the view shows.
      expect(stroke(['vzoom 0.5', 'clipdraw 1'], 1.5).$2, closeTo(2, 1e-4));
      expect(stroke(['vzoom 0.5', 'clipdraw 1'], -1.5).$1, closeTo(-2, 1e-4));
      expect(
        stroke(['voffset 0.5', 'clipdraw 1'], -1.5).$1,
        closeTo(-1.5, 1e-4),
        reason: 'the bottom of a view with its zero line raised by 0.5',
      );
      expect(stroke(['vzoom 0.5', 'clipdraw 1'], 0.8).$2, closeTo(1.6, 1e-4));
    });

    // A stroke writes the buffer in place, which its version does not count:
    // only the view's change number moves (issue #629). Unzoomed, the
    // mouse's y is the amplitude drawn.
    test('a ~waveform shows a stroke drawn into it in draw mode', () {
      gateway.createObject(inst, Obj.dBuffer, args: 'drums 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'drums');
      gateway.sendMessage(inst, view, 0, 'mode draw');
      final before = gateway.readWaveform(inst, view)!;
      expect(before.mode, PatchWaveformMode.draw);
      expect(before.maxima, everyElement(0));

      gateway
        ..sendMessage(inst, view, 0, 'mouse 0.5 0.8 1')
        ..sendMessage(inst, view, 0, 'mouse 0.6 0.8 2')
        ..sendMessage(inst, view, 0, 'mouse 0.6 0.8 0');
      final drawn = gateway.readWaveform(inst, view)!;
      expect(drawn.changeNumber, greaterThan(before.changeNumber));
      expect(drawn.bufferVersion, before.bufferVersion, reason: 'in place');
      final peak = drawn.maxima.reduce((a, b) => a > b ? a : b);
      expect(peak, closeTo(0.8, 0.01), reason: 'y is the amplitude drawn');

      expect(
        identical(gateway.readWaveform(inst, view), drawn),
        isTrue,
        reason: 'an idle view in draw mode still reuses its columns',
      );
    });

    test('a ~waveform shows a stroke drawn just before leaving draw mode', () {
      gateway.createObject(inst, Obj.dBuffer, args: 'drums 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'drums');
      gateway.sendMessage(inst, view, 0, 'mode draw');
      gateway.readWaveform(inst, view);
      gateway
        ..sendMessage(inst, view, 0, 'mouse 0.2 -0.9 1')
        ..sendMessage(inst, view, 0, 'mouse 0.3 -0.9 2')
        ..sendMessage(inst, view, 0, 'mouse 0.3 -0.9 0')
        ..sendMessage(inst, view, 0, 'mode select');
      final w = gateway.readWaveform(inst, view)!;
      expect(w.mode, PatchWaveformMode.select);
      expect(w.minima.reduce((a, b) => a < b ? a : b), closeTo(-0.9, 0.01));
    });

    double peakOf(PatchWaveformView w) =>
        w.maxima.reduce((a, b) => a > b ? a : b);

    // Writes in place, which the buffer's version does not count (issue
    // #599).
    test('a ~waveform shows a ~record recording as it is made', () async {
      gateway.createObject(inst, Obj.dBuffer, args: 'live 1000');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'live');
      final tone = gateway.createObject(inst, Obj.dCycle, args: '440');
      final record = gateway.createObject(inst, Obj.dRecord, args: 'live');
      cable(tone, record);
      await render();
      final empty = gateway.readWaveform(inst, view)!;
      expect(empty.maxima, everyElement(0));

      gateway.sendMessage(inst, record, 0, '1');
      void blocks(int n) => System.instance
        ..update()
        ..renderOffline(n);
      blocks(188); // about half a second
      final half = gateway.readWaveform(inst, view)!;
      expect(half.showsSameAs(empty), isFalse);
      expect(half.bufferVersion, empty.bufferVersion, reason: 'in place');
      expect(half.maxima[64], closeTo(1, 0.05));
      expect(half.maxima[192], 0, reason: 'not there yet');

      blocks(200); // past the end
      final whole = gateway.readWaveform(inst, view)!;
      expect(whole.showsSameAs(half), isFalse);
      expect(whole.maxima[192], closeTo(1, 0.05));
      blocks(4);
      expect(
        identical(gateway.readWaveform(inst, view), whole),
        isTrue,
        reason: 'stopped: the columns are reused again',
      );
    });

    test('a ~waveform shows what a ~poke writes', () async {
      gateway.createObject(inst, Obj.dBuffer, args: 'poked 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'poked');
      final value = gateway.createObject(inst, Obj.dSig, args: '0.7');
      final index = gateway.createObject(inst, Obj.dSig, args: '2400');
      final poke = gateway.createObject(inst, Obj.dPoke, args: 'poked');
      cable(value, poke);
      expect(peakOf(gateway.readWaveform(inst, view)!), 0);
      cable(index, poke, inlet: 1);
      await render();
      expect(gateway.readWaveform(inst, view)!.maxima[128], closeTo(0.7, 1e-4));
    });

    test('a ~waveform shows a sample a ~peek sets', () {
      gateway.createObject(inst, Obj.dBuffer, args: 'peeked 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'peeked');
      final peek = gateway.createObject(inst, Obj.dPeek, args: 'peeked');
      expect(peakOf(gateway.readWaveform(inst, view)!), 0);
      gateway.sendList(inst, peek, 0, '2400 0.6');
      expect(gateway.readWaveform(inst, view)!.maxima[128], closeTo(0.6, 1e-4));
    });

    test('a ~waveform on a long buffer spaces its reads while it is written, '
        'and still shows the last write', () {
      var now = Duration.zero;
      final paced = RealPatcherGateway(clock: () => now);
      addTearDown(paced.disposeAll);
      final patch = paced.createInstance();
      // 100 s at 48 kHz: one read every 48 ms.
      final long = SampleBuffer.named('long')..resize(4800000);
      addTearDown(long.dispose);
      final view = paced.createObject(patch, Obj.dWaveform, args: 'long');
      final peek = paced.createObject(patch, Obj.dPeek, args: 'long');
      final empty = paced.readWaveform(patch, view)!;

      paced.sendList(patch, peek, 0, '2400000 0.6');
      now = const Duration(milliseconds: 47);
      expect(identical(paced.readWaveform(patch, view), empty), isTrue);
      // A selection dragged meanwhile shows at once, on the old columns.
      paced
        ..sendMessage(patch, view, 0, 'mouse 0.2 0 1')
        ..sendMessage(patch, view, 0, 'mouse 0.6 0 2');
      final dragged = paced.readWaveform(patch, view)!;
      expect(dragged.showsSameAs(empty), isFalse);
      expect(identical(dragged.maxima, empty.maxima), isTrue);

      now = const Duration(milliseconds: 48);
      final written = paced.readWaveform(patch, view)!;
      expect(written.showsSameAs(dragged), isFalse);
      expect(peakOf(written), closeTo(0.6, 1e-4));

      // A change of the buffer itself does not wait.
      long.fillSine();
      expect(peakOf(paced.readWaveform(patch, view)!), closeTo(1, 0.01));
    });

    test('a ~waveform selection dragged in select mode reuses columns', () {
      gateway.createObject(inst, Obj.dBuffer, args: 'drums 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'drums');
      final before = gateway.readWaveform(inst, view)!;
      gateway
        ..sendMessage(inst, view, 0, 'mouse 0.2 0 1')
        ..sendMessage(inst, view, 0, 'mouse 0.6 0 2');
      final after = gateway.readWaveform(inst, view)!;
      expect(after.changeNumber, greaterThan(before.changeNumber));
      expect(identical(after.maxima, before.maxima), isTrue);
      expect(identical(after.minima, before.minima), isTrue);
    });
  });
}
