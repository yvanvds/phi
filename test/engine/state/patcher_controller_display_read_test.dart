import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

import '../test_doubles/fake_patcher_gateway.dart';

/// Counts every read form the controller uses on a display object, so a test
/// can hold it to the one-read-form rule (issues #469, #571).
class _ReadSpyGateway extends FakePatcherGateway {
  int wholeReads = 0;
  int cellReads = 0;
  int scopeReads = 0;
  int meterReads = 0;

  @override
  String guiValue(int instanceId, int handleId) {
    wholeReads++;
    return super.guiValue(instanceId, handleId);
  }

  @override
  String guiValueAt(int instanceId, int handleId, int index) {
    cellReads++;
    return super.guiValueAt(instanceId, handleId, index);
  }

  @override
  PatchScopeTrace? readScope(int instanceId, int handleId) {
    scopeReads++;
    return super.readScope(instanceId, handleId);
  }

  @override
  PatchMeterReading? readMeter(int instanceId, int handleId) {
    meterReads++;
    return super.readMeter(instanceId, handleId);
  }
}

/// The controller side of the display objects (issue #571): a
/// [GuiValueRead.display] node is polled through the typed read its
/// descriptor names, wakes only when that read shows something new, and its
/// body draws from [PatcherController.displayStateOf] without a second read.
void main() {
  late _ReadSpyGateway gateway;
  late PatcherController controller;
  late int inst;

  PatchNode add(String type) {
    final d = NodeDescriptor(
      type: type,
      defaultSize: const Size(120, 80),
      defaultArgs: '',
      inputs: const [],
      outputs: const [],
      buildBody: (ctx, node, controller) => const SizedBox.shrink(),
      readsGuiValue: true,
      guiValueRead: GuiValueRead.display,
      displayRead: switch (type) {
        Obj.dScope => (g, i, h) => g.readScope(i, h),
        _ => (g, i, h) => g.readMeter(i, h),
      },
    );
    NodeTypeRegistry.instance.register(d);
    return controller.addNode(desc: d, position: Offset.zero);
  }

  int handle(PatchNode node) =>
      gateway.nodes.entries.firstWhere((e) => e.value.type == node.type).key;

  PatchScopeTrace trace(int number) => PatchScopeTrace(
    xy: false,
    traceNumber: number,
    first: Float32List.fromList([-number / 10]),
    second: Float32List.fromList([number / 10]),
  );

  setUp(() {
    gateway = _ReadSpyGateway();
    controller = PatcherController(gateway);
    inst = controller.instanceId;
    NodeTypeRegistry.instance.clear();
  });

  tearDown(() {
    controller.dispose();
    NodeTypeRegistry.instance.clear();
  });

  test('a display node gates the poll on and is read only by its own read', () {
    expect(controller.hasGuiValueNodes, isFalse);
    final scope = add(Obj.dScope);
    expect(controller.hasGuiValueNodes, isTrue);

    controller.refreshGuiValues();
    expect(gateway.scopeReads, 1);
    expect(gateway.wholeReads, 0, reason: 'never guiValue');
    expect(gateway.cellReads, 0, reason: 'never per cell');
    // guiValueOf is no read form of a display node: it answers empty.
    expect(controller.guiValueOf(scope.id), '');
    expect(gateway.wholeReads, 0);
  });

  test('the poll wakes a display node only for a new trace', () {
    final scope = add(Obj.dScope);
    final h = handle(scope);
    controller.refreshGuiValues(); // the empty trace, first seen
    final start = scope.guiRevision;

    expect(controller.refreshGuiValues(), 0, reason: 'still no trace');
    expect(scope.guiRevision, start);

    gateway.setDisplayState(inst, h, trace(1));
    expect(controller.refreshGuiValues(), 1);
    expect(scope.guiRevision, start + 1);

    // The same trace number is the same trace, whatever object carries it.
    gateway.setDisplayState(inst, h, trace(1));
    expect(controller.refreshGuiValues(), 0);
    expect(scope.guiRevision, start + 1);

    gateway.setDisplayState(inst, h, trace(2));
    expect(controller.refreshGuiValues(), 1);
  });

  test('a woken body draws the read that woke it, without reading again', () {
    final scope = add(Obj.dScope);
    gateway.setDisplayState(inst, handle(scope), trace(3));
    controller.refreshGuiValues();
    final reads = gateway.scopeReads;

    final state = controller.displayStateOf(scope.id);
    expect(state, isA<PatchScopeTrace>());
    expect((state! as PatchScopeTrace).traceNumber, 3);
    expect(gateway.scopeReads, reads, reason: 'answered from the poll');
  });

  test('a write through the controller outdates the state it holds', () {
    final meter = add(Obj.dMeter);
    final h = handle(meter);
    gateway.setDisplayState(
      inst,
      h,
      const PatchMeterReading(level: 0.4, heldPeak: 0.9, clip: true),
    );
    controller.refreshGuiValues();
    final revision = meter.guiRevision;

    controller.sendControlMessage(meter.id, inlet: 0, message: 'clear');
    final reads = gateway.meterReads;
    expect(
      controller.displayStateOf(meter.id),
      const PatchMeterReading(level: 0.4, heldPeak: 0.4, clip: false),
      reason: 'read again after the write',
    );
    expect(gateway.meterReads, reads + 1);

    // A write nobody has read back since wakes the node on the next poll.
    controller.sendControlMessage(meter.id, inlet: 0, message: 'clear');
    expect(controller.refreshGuiValues(), 1);
    expect(meter.guiRevision, revision + 1);
  });

  test('a deleted display node is no longer polled', () {
    final scope = add(Obj.dScope);
    controller.refreshGuiValues();
    controller.deleteNodePrimitive(scope.id);
    final reads = gateway.scopeReads;
    expect(controller.hasGuiValueNodes, isFalse);
    controller.refreshGuiValues();
    expect(gateway.scopeReads, reads);
    expect(controller.displayStateOf(scope.id), isNull);
  });
}
