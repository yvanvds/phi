import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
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
/// It covers what the engine shows **without** audio: every object before its
/// first frame, and what a message changes at once. What a signal makes a
/// display show is engine-only (the real test renders it); the fake takes it
/// from the test.
void displayReadContract(PatcherGateway Function() makeGateway) {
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
