import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_filter_band_bar.dart';
import 'package:phi/design/widgets/patcher/patch_filter_graph.dart';
import 'package:phi/domain/patcher/filter_editor/filter_band_mode.dart';
import 'package:phi/domain/patcher/filter_editor/filter_graph_view.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/engine/state/gui_value_read.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../../engine/test_doubles/fake_patcher_gateway.dart';

/// Widget tests for the `~filtergraph` editor (issue #485): the body draws
/// the bands it reads whole, follows bands driven from the graph, and turns a
/// handle drag, an Alt-drag, the wheel, the band arrows and the type picker
/// into the object's own messages.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  // A bell at 200 Hz (gain 1, Q 2) and a lowpass at 2 kHz, the lowpass
  // edited; coefficients that pass everything.
  const bell = '5 200 1 2 0 0 1 0 0 0 0 0';
  const low = '1 2000 1 0.707 0 0 1 0 0 0 0 0';
  const twoBands = '2 1 -1 $bell $low';

  PatchNode addNode() {
    final registered = NodeTypeRegistry.instance.find(Obj.dFiltergraph)!;
    return controller.addNode(
      desc: NodeDescriptor(
        type: Obj.dFiltergraph,
        defaultSize: registered.defaultSize,
        defaultArgs: '',
        inputs: registered.inputs,
        outputs: registered.outputs,
        buildBody: registered.buildBody,
        readsGuiValue: registered.readsGuiValue,
        guiValueRead: registered.guiValueRead,
      ),
      position: Offset.zero,
    );
  }

  int handle() => gateway.nodes.entries
      .firstWhere((e) => e.value.type == Obj.dFiltergraph)
      .key;

  /// What reached inlet 0, as messages (`m:`) and bangs (`bang`).
  List<String> sent() => [
    for (final c in gateway.calls)
      if (c.startsWith('sendMessage:${handle()}:0:'))
        c.substring('sendMessage:${handle()}:0:'.length)
      else if (c == 'sendBang:${handle()}:0')
        'bang',
  ];

  void seed(String value) {
    gateway.nodes[handle()]!.guiValue = value;
    controller.refreshGuiValues();
  }

  PatchFilterGraph graph(WidgetTester tester) =>
      tester.widget<PatchFilterGraph>(find.byType(PatchFilterGraph));

  PatchFilterBandBar bar(WidgetTester tester) =>
      tester.widget<PatchFilterBandBar>(find.byType(PatchFilterBandBar));

  Future<void> pumpBody(WidgetTester tester, PatchNode node) async {
    final size = node.size;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: Builder(
                builder: (context) => NodeTypeRegistry.instance
                    .find(node.type)!
                    .buildBody!(context, node, controller),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  FilterGraphView view(WidgetTester tester) {
    final box = tester.getRect(find.byType(PatchFilterGraph));
    return FilterGraphView(
      width: box.width,
      height: box.height,
      sampleRate: gateway.sampleRate,
    );
  }

  /// The screen position of [band]'s handle.
  Offset handleAt(WidgetTester tester, int band) {
    final box = tester.getRect(find.byType(PatchFilterGraph));
    final (x, y) = view(tester).handleOf(graph(tester).state!.bands[band]);
    return box.topLeft + Offset(x, y);
  }

  /// The screen position of [hz] at [db].
  Offset plotAt(WidgetTester tester, double hz, double db) {
    final box = tester.getRect(find.byType(PatchFilterGraph));
    final v = view(tester);
    return box.topLeft + Offset(v.xOf(hz), v.yOfDb(db));
  }

  test('registers as a whole-value GUI body, 280 by 160, eight in, seven '
      'out', () {
    final d = NodeTypeRegistry.instance.find(Obj.dFiltergraph)!;
    expect(d.readsGuiValue, isTrue);
    expect(d.guiValueRead, GuiValueRead.whole);
    expect(d.defaultSize, const Size(280, 160));
    expect(d.inputs, hasLength(8));
    expect(
      [for (final o in d.outputs) o.label],
      ['coefficients', 'frequency', 'gain', 'q', 'bandwidth', 'query', 'band'],
    );
  });

  testWidgets('draws the bands it reads and the edited band in the strip', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);
    expect(graph(tester).state, isNull, reason: 'nothing read yet');

    seed(twoBands);
    await tester.pump();

    expect(graph(tester).state!.bands, hasLength(2));
    expect(graph(tester).sampleRate, 48000);
    expect(bar(tester).band, 1);
    expect(bar(tester).bands, 2);
    expect(bar(tester).mode, FilterBandMode.lowpass);
    expect(find.text('band 2/2'), findsOneWidget);
    expect(find.text('lowpass'), findsOneWidget);
  });

  testWidgets('an empty read (the object was busy) keeps the bands drawn', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed(twoBands);
    await tester.pump();
    seed('');
    await tester.pump();
    expect(graph(tester).state!.bands, hasLength(2));
  });

  testWidgets('a drag on a handle edits that band and sends setparams and a '
      'bang each step', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed(twoBands);
    await tester.pump();
    gateway.calls.clear();

    final drag = await tester.startGesture(handleAt(tester, 0));
    await tester.pump();
    expect(graph(tester).selected, 0);
    await drag.moveTo(plotAt(tester, 2000, 12));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();

    final gain = FilterGraphView.fromDb(12);
    expect(sent(), [
      'setfilter 0',
      'setparams 0 2000 ${gain.toStringAsFixed(6)} 2',
      'bang',
    ]);
    expect(graph(tester).selected, isNull);
  });

  testWidgets('a press off every handle sends nothing', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed(twoBands);
    await tester.pump();
    gateway.calls.clear();

    final drag = await tester.startGesture(plotAt(tester, 600, -12));
    await drag.moveTo(plotAt(tester, 900, 6));
    await drag.up();
    await tester.pump();
    expect(sent(), isEmpty);
  });

  testWidgets('an Alt-drag sets the Q of the edited band without reselecting '
      'it', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed(twoBands);
    await tester.pump();
    gateway.calls.clear();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final at = handleAt(tester, 1);
    final drag = await tester.startGesture(at);
    await drag.moveTo(at - const Offset(0, 30));
    await tester.pump();
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();

    expect(sent(), ['setparams 1 2000 1 1.41', 'bang']);
  });

  testWidgets('the wheel over a handle steps its Q', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed(twoBands);
    await tester.pump();
    gateway.calls.clear();

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(pointer.hover(handleAt(tester, 0)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -20)));
    await tester.pump();
    expect(sent(), ['setfilter 0', 'setparams 0 200 1 2.38', 'bang']);

    gateway.calls.clear();
    await tester.sendEventToBinding(pointer.hover(plotAt(tester, 6000, -20)));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -20)));
    await tester.pump();
    expect(sent(), isEmpty, reason: 'off the handles, the wheel is not ours');
  });

  testWidgets('the strip steps through the bands and picks a type', (
    tester,
  ) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed(twoBands);
    await tester.pump();
    gateway.calls.clear();

    await tester.tap(find.byKey(PatchFilterBandBar.nextKey));
    await tester.pump();
    expect(sent(), isEmpty, reason: 'band 2 is the last');
    await tester.tap(find.byKey(PatchFilterBandBar.previousKey));
    await tester.pump();
    expect(sent(), ['setfilter 0']);

    gateway.calls.clear();
    await tester.tap(find.text('lowpass'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('high shelf').last);
    await tester.pumpAndSettle();
    expect(sent(), ['highshelf']);
  });

  testWidgets('follows bands driven over a cable', (tester) async {
    final node = addNode();
    await pumpBody(tester, node);
    seed(twoBands);
    await tester.pump();

    seed('1 0 2 $bell');
    await tester.pump();
    expect(graph(tester).state!.bands, hasLength(1));
    expect(graph(tester).state!.highlighted, -1);
    expect(bar(tester).mode, FilterBandMode.peaknotch);
    expect(find.text('band 1/1'), findsOneWidget);
  });
}
