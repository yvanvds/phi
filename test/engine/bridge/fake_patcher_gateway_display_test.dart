import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';
import 'package:yse/yse.dart';

import '../test_doubles/fake_patcher_gateway.dart';
import 'display_read_contract.dart';

/// [FakePatcherGateway]'s display-object reads (issue #571): the contract the
/// real engine passes, plus what the fake adds for tests — a state set in
/// place of audio, and the engine's pins.
void main() {
  displayReadContract(FakePatcherGateway.new);

  late FakePatcherGateway gateway;
  late int inst;

  setUp(() {
    gateway = FakePatcherGateway();
    inst = gateway.createInstance();
  });

  test('a state set in place of audio is what the next read answers', () {
    final meter = gateway.createObject(inst, Obj.dMeter);
    const loud = PatchMeterReading(level: 0.5, heldPeak: 0.7, clip: true);
    gateway.setDisplayState(inst, meter, loud);
    expect(gateway.readMeter(inst, meter), loud);

    final scope = gateway.createObject(inst, Obj.dScope);
    final trace = PatchScopeTrace(
      xy: false,
      traceNumber: 4,
      first: Float32List.fromList([-1, 0]),
      second: Float32List.fromList([1, 0.5]),
    );
    gateway.setDisplayState(inst, scope, trace);
    expect(gateway.readScope(inst, scope), same(trace));
  });

  test('a meter clear drops the held peak and the clip', () {
    final meter = gateway.createObject(inst, Obj.dMeter);
    gateway
      ..setDisplayState(
        inst,
        meter,
        const PatchMeterReading(level: 0.2, heldPeak: 0.9, clip: true),
      )
      ..sendMessage(inst, meter, 0, 'clear');
    expect(
      gateway.readMeter(inst, meter),
      const PatchMeterReading(level: 0.2, heldPeak: 0.2, clip: false),
    );
  });

  test('the pins are the engine\'s, following the arguments', () {
    final grid = gateway.createObject(inst, Obj.dGridmeter, args: '4');
    expect(gateway.inspect(inst, grid).inputKinds, [
      for (var i = 0; i < 4; i++) PatchPortKind.audio,
    ]);
    final number = gateway.createObject(inst, Obj.dNumber);
    expect(gateway.inspect(inst, number).outputKinds, [
      PatchPortKind.audio,
      PatchPortKind.control,
    ]);
    final view = gateway.createObject(inst, Obj.dWaveform);
    expect(gateway.inspect(inst, view).inputs, 5);
    expect(gateway.inspect(inst, view).outputs, 6);
    gateway.setParams(inst, grid, '2');
    expect(gateway.inspect(inst, grid).inputs, 2);
    expect(gateway.readGridMeter(inst, grid)!.cells, 2);
  });
}
