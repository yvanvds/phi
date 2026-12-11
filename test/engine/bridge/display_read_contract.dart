import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
import 'package:phi/domain/patcher/display/patch_plot_subplot.dart';
import 'package:phi/domain/patcher/display/patch_signal_number_reading.dart';
import 'package:phi/domain/patcher/display/patch_waveform_mode.dart';
import 'package:phi/domain/patcher/display/patch_waveform_view.dart';
import 'package:phi/engine/bridge/patcher_gateway.dart';
import 'package:yse/yse.dart';

/// The display-object reads (issue #571), run against **both** gateways:
/// `real_patcher_gateway_display_engine_test.dart` drives it through the real
/// engine and `fake_patcher_gateway_display_test.dart` through
/// `FakePatcherGateway`, so the fake the controller and widget tests lean on
/// cannot drift from libYSE.
///
/// It covers what the engine shows **without** a signal: every object before
/// its first frame, what a message changes at once, and what a `~plot`'s
/// values and `define…` messages show (#643). The engine takes those on its
/// next audio block, so [render] runs blocks of the instance on the real
/// engine; the fake shows them at once and needs none. What a signal makes a
/// display show is engine-only (the real test renders it); the fake takes it
/// from the test.
void displayReadContract(
  PatcherGateway Function() makeGateway, {
  Future<void> Function(PatcherGateway gateway, int inst)? render,
}) {
  late PatcherGateway gateway;
  late int inst;

  setUp(() {
    gateway = makeGateway();
    inst = gateway.createInstance();
  });

  tearDown(() => gateway.disposeAll());

  group('before the first frame', () {
    test('a ~meter reads silence, as amplitudes', () {
      final meter = gateway.createObject(inst, Obj.dMeter);
      expect(gateway.readMeter(inst, meter), PatchMeterReading.silentMeter);
    });

    test('a ~levelmeter reads -200 dB', () {
      final meter = gateway.createObject(inst, Obj.dLevelmeter);
      expect(
        gateway.readLevelMeter(inst, meter),
        PatchMeterReading.silentLevelMeter,
      );
    });

    test('a ~gridmeter has a dark, unmuted cell per inlet', () {
      final grid = gateway.createObject(inst, Obj.dGridmeter, args: '3');
      final g = gateway.readGridMeter(inst, grid)!;
      expect(g.cells, 3);
      expect(g.levels, everyElement(0));
      expect(g.muted, [false, false, false]);
      expect(gateway.inspect(inst, grid).inputs, 3);
    });

    test('a ~number monitors 0, both modes allowed', () {
      final number = gateway.createObject(inst, Obj.dNumber);
      expect(
        gateway.readSignalNumber(inst, number),
        const PatchSignalNumberReading(
          value: 0,
          monitoring: true,
          canOutput: true,
          canMonitor: true,
        ),
      );
    });

    test('a ~scope and a ~spectroscope have no trace or frame yet', () {
      final scope = gateway.createObject(inst, Obj.dScope, args: '2 8');
      final spectrum = gateway.createObject(
        inst,
        Obj.dSpectroscope,
        args: '20 0 16',
      );
      final t = gateway.readScope(inst, scope)!;
      expect(t.isEmpty, isTrue);
      expect(t.points, 0);
      expect(t.xy, isFalse);
      final f = gateway.readSpectrum(inst, spectrum)!;
      expect(f.isEmpty, isTrue);
      expect(f.bins, isEmpty);
    });

    test('a ~plot holds zeros on the default axes, a subplot per inlet', () {
      final plot = gateway.createObject(inst, Obj.dPlot, args: '16 2');
      final f = gateway.readPlot(inst, plot)!;
      expect(f.points, 16);
      expect(f.frameNumber, greaterThan(0));
      expect(f.subplots, hasLength(2));
      for (final s in f.subplots) {
        expect(s.domain, const PatchPlotAxis(start: 0, end: 1, log: false));
        expect(s.range, const PatchPlotAxis(start: -1, end: 1, log: false));
        expect(s.decibels, isFalse);
        expect(s.values, hasLength(16));
        expect(s.values, everyElement(0));
      }
      expect(gateway.inspect(inst, plot).inputs, 2);
    });

    test('a ~waveform of nothing shows no buffer and no columns', () {
      final view = gateway.createObject(inst, Obj.dWaveform);
      final w = gateway.readWaveform(inst, view)!;
      expect(w.hasBuffer, isFalse);
      expect(w.minima, isEmpty);
      expect(w.mode, PatchWaveformMode.select);
      expect(w.channel, 1);
      expect(w.showsLine, isFalse);
    });

    test('a ~waveform of a buffer shows all of it, in columns', () {
      gateway.createObject(inst, Obj.dBuffer, args: 'drums 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'drums');
      final w = gateway.readWaveform(inst, view)!;
      expect(w.hasBuffer, isTrue);
      expect(w.bufferLengthMs, closeTo(100, 1e-6));
      expect(w.displayLength, 0, reason: 'the whole buffer');
      expect(w.shownLengthMs, closeTo(100, 1e-6));
      expect(w.verticalZoom, 1);
      expect(w.minima, hasLength(PatchWaveformView.columns));
      expect(w.maxima, everyElement(0), reason: 'a new buffer is silent');
    });
  });

  group('messages change it at once', () {
    test('a ~number in output mode shows the number it outputs', () {
      final number = gateway.createObject(inst, Obj.dNumber);
      gateway.sendFloat(inst, number, 0, 0.25);
      expect(
        gateway.readSignalNumber(inst, number)!.value,
        0,
        reason: 'monitoring',
      );
      gateway.sendMessage(inst, number, 0, 'mode 1');
      final n = gateway.readSignalNumber(inst, number)!;
      expect(n.monitoring, isFalse);
      expect(n.value, 0.25);
      gateway.sendMessage(inst, number, 0, 'set 3');
      expect(gateway.readSignalNumber(inst, number)!.value, 3);
    });

    test('a ~number allowed one mode has it, whatever it was made with', () {
      final number = gateway.createObject(inst, Obj.dNumber, args: '0 100 2 1');
      final n = gateway.readSignalNumber(inst, number)!;
      expect(n.monitoring, isFalse);
      expect(n.canOutput, isTrue);
      expect(n.canMonitor, isFalse);
    });

    test('a ~gridmeter mutes, solos and unmutes its cells', () {
      final grid = gateway.createObject(inst, Obj.dGridmeter, args: '3');
      gateway.sendMessage(inst, grid, 0, 'mute 2 1');
      expect(gateway.readGridMeter(inst, grid)!.muted, [false, true, false]);
      gateway.sendMessage(inst, grid, 0, 'solo 3');
      expect(gateway.readGridMeter(inst, grid)!.muted, [true, true, false]);
      gateway.sendMessage(inst, grid, 0, 'muteall 0');
      expect(gateway.readGridMeter(inst, grid)!.muted, [false, false, false]);
    });

    test('a ~waveform selection from its inlets moves the change number', () {
      gateway.createObject(inst, Obj.dBuffer, args: 'drums 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'drums');
      final before = gateway.readWaveform(inst, view)!;
      gateway
        ..sendFloat(inst, view, 2, 10)
        ..sendFloat(inst, view, 3, 50);
      final after = gateway.readWaveform(inst, view)!;
      expect(after.selectionStart, closeTo(10, 1e-3));
      expect(after.selectionEnd, closeTo(50, 1e-3));
      expect(after.changeNumber, greaterThan(before.changeNumber));
      expect(after.showsSameAs(before), isFalse);
      expect(
        gateway.readWaveform(inst, view)!.showsSameAs(after),
        isTrue,
        reason: 'an idle view reads the same',
      );
    });

    test('a ~waveform selects by mouse, x across the display', () {
      gateway.createObject(inst, Obj.dBuffer, args: 'drums 100');
      final view = gateway.createObject(inst, Obj.dWaveform, args: 'drums');
      gateway
        ..sendMessage(inst, view, 0, 'mouse 0.2 0 1')
        ..sendMessage(inst, view, 0, 'mouse 0.6 0 2')
        ..sendMessage(inst, view, 0, 'mouse 0.6 0 0');
      final w = gateway.readWaveform(inst, view)!;
      expect(w.selectionStart, closeTo(20, 1e-3));
      expect(w.selectionEnd, closeTo(60, 1e-3));
    });
  });

  group('a ~plot after a block', () {
    Future<void> block() async => render?.call(gateway, inst);

    const amplitudes = [1.0, 0.5, 0.0, -2.0];
    // libYSE's AmpToDb: 20 * log10(|a|), and -999 for silence.
    const decibels = [0.0, -6.0206, PatchPlotSubplot.silenceDb, 6.0206];
    Matcher closeToAll(List<double> want) =>
        equals(want.map((v) => closeTo(v, 1e-3)).toList());

    test('a list sets a subplot\'s values, a number its first', () async {
      final plot = gateway.createObject(inst, Obj.dPlot, args: '4 2');
      gateway.sendMessage(inst, plot, 1, '1 0.5 0 -2');
      await block();
      expect(gateway.readPlot(inst, plot)!.subplots[1].values, amplitudes);
      expect(gateway.readPlot(inst, plot)!.subplots[0].values, everyElement(0));
      gateway.sendFloat(inst, plot, 1, 0.25);
      await block();
      expect(gateway.readPlot(inst, plot)!.subplots[1].values, [
        0.25,
        0.5,
        0,
        -2,
      ]);
    });

    test('the define messages set one subplot\'s axes', () async {
      final plot = gateway.createObject(inst, Obj.dPlot, args: '4 2');
      gateway
        ..sendMessage(inst, plot, 1, 'definedomain 20 20000 log')
        ..sendMessage(inst, plot, 1, 'definerange -60 0')
        ..sendMessage(inst, plot, 1, 'definexorigin 1000')
        ..sendMessage(inst, plot, 1, 'defineyorigin -6');
      await block();
      var s = gateway.readPlot(inst, plot)!.subplots[1];
      expect(s.domain, const PatchPlotAxis(start: 20, end: 20000, log: true));
      expect(s.range, const PatchPlotAxis(start: -60, end: 0, log: false));
      expect(s.xOrigin, 1000);
      expect(s.yOrigin, -6);
      expect(
        gateway.readPlot(inst, plot)!.subplots[0].range,
        const PatchPlotAxis(start: -1, end: 1, log: false),
        reason: 'the other subplot keeps its own',
      );
      // One number keeps the other end; a malformed origin is ignored.
      gateway
        ..sendMessage(inst, plot, 1, 'definerange -20')
        ..sendMessage(inst, plot, 1, 'definexorigin x');
      await block();
      s = gateway.readPlot(inst, plot)!.subplots[1];
      expect(s.range, const PatchPlotAxis(start: -20, end: 0, log: false));
      expect(s.xOrigin, 1000);
    });

    test('definefilter atodb: the engine sends the values in decibels, '
        'silence at -999, and Phi shows them as sent', () async {
      final plot = gateway.createObject(inst, Obj.dPlot, args: '4 2');
      gateway
        ..sendMessage(inst, plot, 0, '1 0.5 0 -2')
        ..sendMessage(inst, plot, 1, '1 0.5 0 -2')
        ..sendMessage(inst, plot, 1, 'definefilter atodb')
        ..sendMessage(inst, plot, 1, 'definerange -60 0');
      await block();
      var f = gateway.readPlot(inst, plot)!;
      final db = f.subplots[1];
      expect(db.decibels, isTrue);
      expect(db.values, closeToAll(decibels));
      expect(db.values[2], -999, reason: "libYSE's DB_FLOOR, silence");
      expect(db.range, const PatchPlotAxis(start: -60, end: 0, log: false));
      // Shown as sent, not converted a second time; silence off the bottom.
      expect(db.shown(0), closeTo(0, 1e-3));
      expect(db.shown(1), closeTo(-6.0206, 1e-3));
      expect(db.shown(2), double.negativeInfinity);
      expect(db.shown(3), closeTo(6.0206, 1e-3));
      expect(db.range.position(db.shown(0)), closeTo(1, 1e-4), reason: 'top');
      expect(db.range.position(db.shown(1)), closeTo(0.9, 1e-3));
      expect(f.subplots[0].decibels, isFalse, reason: 'its own filter');
      expect(f.subplots[0].values, amplitudes);

      // An unknown filter is ignored; none sends the values as they came.
      gateway.sendMessage(inst, plot, 1, 'definefilter loud');
      await block();
      f = gateway.readPlot(inst, plot)!;
      expect(f.subplots[1].decibels, isTrue);
      expect(f.subplots[1].values, closeToAll(decibels));
      gateway.sendMessage(inst, plot, 1, 'definefilter none');
      await block();
      f = gateway.readPlot(inst, plot)!;
      expect(f.subplots[1].decibels, isFalse);
      expect(f.subplots[1].values, amplitudes, reason: 'kept as they came');
      expect(f.subplots[1].shown(2), 0);
    });
  });

  test('a read answers null for another type or an unknown handle', () {
    final meter = gateway.createObject(inst, Obj.dMeter);
    final slider = gateway.createObject(inst, Obj.gSlider);
    expect(gateway.readLevelMeter(inst, meter), isNull);
    expect(gateway.readScope(inst, meter), isNull);
    expect(gateway.readPlot(inst, slider), isNull);
    expect(gateway.readWaveform(inst, slider), isNull);
    expect(gateway.readMeter(inst, 9999), isNull);
    expect(gateway.readMeter(inst, meter), isNotNull, reason: 'still works');
  });
}
