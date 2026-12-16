import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band_mode.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_edit.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_state.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_edit.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root_kind.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/yse.dart';

/// The filter editors' side of the engine (issue #485), through
/// [RealPatcherGateway] on an offline session: the GUI value of a
/// `~filtergraph` and a `~zplane` reads back as [FilterGraphState] and
/// [ZPlaneState], the messages their bodies send do what the bodies expect,
/// the response the editor draws matches the engine's own `query`, and the
/// state survives a save and reload.
void main() {
  var engineUp = false;
  late RealPatcherGateway gateway;
  late int inst;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    engineUp = true;
  });

  tearDownAll(() {
    if (engineUp) System.instance.close();
  });

  setUp(() {
    gateway = RealPatcherGateway();
    inst = gateway.createInstance();
  });

  tearDown(() => gateway.disposeAll());

  int listen(int from, int outlet, [String type = Obj.gList]) {
    final to = gateway.createObject(inst, type);
    gateway.connect(
      inst,
      fromHandleId: from,
      outlet: outlet,
      toHandleId: to,
      inlet: 0,
    );
    return to;
  }

  List<double> numbersOf(int list) => [
    for (final w in gateway.guiValue(inst, list).trim().split(RegExp(r'\s+')))
      if (w.isNotEmpty) double.parse(w),
  ];

  FilterGraphState graphOf(int handle) =>
      FilterGraphState.parse(gateway.guiValue(inst, handle))!;

  ZPlaneState planeOf(int handle) =>
      ZPlaneState.parse(gateway.guiValue(inst, handle))!;

  test('the gateway reports the session sample rate', () {
    expect(gateway.sampleRate, 48000);
  });

  test('a new ~filtergraph reads as one flat lowpass band, edited', () {
    final graph = gateway.createObject(inst, Obj.dFiltergraph);
    final state = graphOf(graph);
    expect(state.bands, hasLength(1));
    expect(state.edited, 0);
    expect(state.highlighted, -1);
    final band = state.bands.single;
    expect(band.mode, FilterBandMode.lowpass);
    expect(band.frequency, closeTo(1000, 1e-3));
    expect(band.gain, closeTo(1, 1e-6));
    expect(band.q, closeTo(math.sqrt1_2, 1e-4));
    expect(band.readsGain, isFalse);
    expect(gateway.guiValueIsSettable(inst, graph), isFalse);
  });

  test('nfilters, a mode word and setfilter read back', () {
    final graph = gateway.createObject(
      inst,
      Obj.dFiltergraph,
      args: 'nfilters 3',
    );
    expect(graphOf(graph).bands, hasLength(3));
    gateway.sendMessage(inst, graph, 0, 'setfilter 2');
    gateway.sendMessage(inst, graph, 0, 'peaknotch');
    gateway.sendMessage(inst, graph, 0, 'selectfilt 1');
    final state = graphOf(graph);
    expect(state.edited, 2);
    expect(state.highlighted, 1);
    expect(state.bands[2].mode, FilterBandMode.peaknotch);
    expect(state.bands[2].readsGain, isTrue);
  });

  test('a drag step — setparams then bang — sends the band and the '
      'coefficients, and the drawn response is the engine\'s', () {
    final graph = gateway.createObject(inst, Obj.dFiltergraph);
    final coefficients = listen(graph, 0);
    final frequency = listen(graph, 1, Obj.gFloat);
    final gain = listen(graph, 2, Obj.gFloat);
    final q = listen(graph, 3, Obj.gFloat);
    final query = listen(graph, 5);
    gateway.sendMessage(inst, graph, 0, 'peaknotch');
    final before = numbersOf(coefficients);

    const edit = FilterGraphEdit(band: 0, frequency: 2000, gain: 4, q: 2);
    gateway.sendMessage(inst, graph, 0, edit.message);
    expect(numbersOf(coefficients), before, reason: 'setparams is silent');
    gateway.sendBang(inst, graph, 0);

    expect(numbersOf(frequency), [closeTo(2000, 1e-3)]);
    expect(numbersOf(gain), [closeTo(4, 1e-6)]);
    expect(numbersOf(q), [closeTo(2, 1e-6)]);
    final sent = numbersOf(coefficients);
    expect(sent, hasLength(5));
    expect(sent, isNot(before));

    final state = graphOf(graph);
    final band = state.bands.single;
    expect(band.frequency, closeTo(2000, 1e-3));
    for (var i = 0; i < 5; i++) {
      final mine = [
        band.section.a0,
        band.section.a1,
        band.section.a2,
        band.section.b1,
        band.section.b2,
      ][i];
      expect(mine, closeTo(sent[i], 1e-5), reason: 'coefficient $i');
    }
    for (final hz in [100.0, 1000.0, 2000.0, 5000.0, 15000.0]) {
      gateway.sendMessage(inst, graph, 0, 'query $hz');
      expect(
        state.magnitudeAt(hz, gateway.sampleRate),
        closeTo(numbersOf(query).first, 1e-3),
        reason: '$hz Hz',
      );
    }
    expect(state.magnitudeAt(2000, gateway.sampleRate), closeTo(4, 1e-3));
  });

  test('a ~filtergraph keeps its bands through a save and reload', () {
    final graph = gateway.createObject(
      inst,
      Obj.dFiltergraph,
      args: 'nfilters 2',
    );
    gateway
      ..sendMessage(inst, graph, 0, 'setfilter 1')
      ..sendMessage(inst, graph, 0, 'highshelf')
      ..sendMessage(inst, graph, 0, 'setparams 1 3000 2 0.5');
    final saved = graphOf(graph);
    final dump = gateway.dumpJson(inst);

    final copy = gateway.createInstance();
    expect(gateway.parseJson(copy, dump), 0);
    final reloaded = gateway
        .enumerate(copy)
        .objects
        .firstWhere((o) => o.type == Obj.dFiltergraph)
        .handleId;
    final state = FilterGraphState.parse(gateway.guiValue(copy, reloaded))!;
    expect(state, saved);
    expect(state.bands[1].mode, FilterBandMode.highshelf);
  });

  test('a ~zplane reads the sections a cascade gives it, and a moved pole '
      'takes its mirror image along', () {
    final graph = gateway.createObject(inst, Obj.dFiltergraph);
    final plane = gateway.createObject(inst, Obj.dZplane);
    gateway.connect(
      inst,
      fromHandleId: graph,
      outlet: 0,
      toHandleId: plane,
      inlet: 0,
    );
    final coefficients = listen(plane, 0);
    final poles = listen(plane, 2);
    gateway.sendMessage(inst, graph, 0, 'peaknotch 1000 4 2');

    var state = planeOf(plane);
    expect(state.sections, hasLength(1));
    expect(state.constrainPoles, isFalse);
    expect(gateway.guiValueIsSettable(inst, plane), isFalse);
    final p = state.roots.where((r) => r.kind == ZPlaneRootKind.pole).toList();
    expect(p, hasLength(2));
    expect(p[1].imaginary, closeTo(-p[0].imaginary, 1e-6), reason: 'mirrored');
    final angle = math.atan2(p[0].imaginary, p[0].real).abs();
    expect(angle * 48000 / (2 * math.pi), closeTo(1000, 30));

    final before = numbersOf(coefficients);
    gateway.sendMessage(
      inst,
      plane,
      0,
      const ZPlaneEdit(ZPlaneRootKind.pole, 1, 0.5, -0.5).message,
    );
    state = planeOf(plane);
    final moved = state.roots
        .where((r) => r.kind == ZPlaneRootKind.pole)
        .map((r) => (r.real, r.imaginary))
        .toSet();
    expect(moved, {(0.5, 0.5), (0.5, -0.5)});
    expect(numbersOf(poles).toSet(), {0.5, -0.5});
    expect(numbersOf(coefficients), isNot(before), reason: 'sent on');

    gateway.sendMessage(inst, plane, 0, 'pconstrain 1');
    expect(planeOf(plane).constrainPoles, isTrue);
  });

  test('a ~zplane keeps its sections and constraint through a save and '
      'reload', () {
    final plane = gateway.createObject(inst, Obj.dZplane);
    gateway
      ..sendList(inst, plane, 0, '1 -1.2 0.5 -0.9 0.4')
      ..sendMessage(inst, plane, 0, 'pconstrain 1')
      ..sendMessage(inst, plane, 0, 'zero 0 0.2 0.7');
    final saved = planeOf(plane);
    final dump = gateway.dumpJson(inst);

    final copy = gateway.createInstance();
    expect(gateway.parseJson(copy, dump), 0);
    final reloaded = gateway
        .enumerate(copy)
        .objects
        .firstWhere((o) => o.type == Obj.dZplane)
        .handleId;
    final state = ZPlaneState.parse(gateway.guiValue(copy, reloaded))!;
    expect(state.constrainPoles, isTrue);
    for (var i = 0; i < saved.roots.length; i++) {
      expect(state.roots[i].real, closeTo(saved.roots[i].real, 1e-5));
      expect(state.roots[i].imaginary, closeTo(saved.roots[i].imaginary, 1e-5));
    }
  });
}
