import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/patcher/patch_message_box.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/surfaces/patcher/nodes/message_node_body.dart';
import 'package:phi/surfaces/patcher/patcher_node_types.dart';
import 'package:yse/yse.dart';

import '../../engine/test_doubles/fake_patcher_gateway.dart';

/// A message box opens at its default width and grows to hold a longer
/// message on one line (issue #567). Since libYSE 3.2 a box sends every word
/// it holds, so the tutorials type lists and commands straight into message
/// boxes (`note 60 100`, `delete chord`) — text that a fixed-width box cut off
/// with an ellipsis.
void main() {
  late FakePatcherGateway gateway;
  late PatcherController controller;

  setUp(() {
    registerBuiltInPatcherNodes();
    gateway = FakePatcherGateway();
    controller = PatcherController(gateway);
  });

  tearDown(() => controller.dispose());

  final registered = NodeTypeRegistry.instance;

  PatchNode addMessage(String args) {
    final d = registered.find(Obj.gMessage)!;
    return controller.addNode(
      desc: NodeDescriptor(
        type: d.type,
        defaultSize: d.defaultSize,
        sizeForArgs: d.sizeForArgs,
        defaultArgs: args,
        inputs: d.inputs,
        outputs: d.outputs,
        buildBody: d.buildBody,
        readsGuiValue: d.readsGuiValue,
      ),
      position: Offset.zero,
    );
  }

  double defaultWidth() => registered.find(Obj.gMessage)!.defaultSize!.width;

  // Lays the message body out at [size] ([node]'s own by default) and returns
  // its text's paragraph, to see whether the message fits.
  Future<RenderParagraph> pumpAtSize(
    WidgetTester tester,
    PatchNode node, {
    Size? size,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox.fromSize(
              size: size ?? node.size,
              child: MessageNodeBody(node: node, controller: controller),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    return tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.byType(PatchMessageBox),
        matching: find.byType(Text),
      ),
    );
  }

  test('an empty or short message keeps the default width', () {
    expect(addMessage('').size.width, defaultWidth());
    expect(addMessage('440').size.width, defaultWidth());
    expect(addMessage('1 2 3').size.width, defaultWidth());
  });

  test('a long message widens the box, capped like an object box', () {
    final long = addMessage('delete chord');
    expect(long.size.width, greaterThan(defaultWidth()));
    final huge = addMessage(List.filled(80, 'word').join(' '));
    expect(huge.size.width, greaterThan(long.size.width));
    expect(huge.size.width, lessThanOrEqualTo(240));
    expect(huge.size.height, long.size.height, reason: 'still one line');
  });

  test('retyping a message re-measures the box, shrinking as well', () {
    final node = addMessage('440');
    controller.applyParams(node.id, 'note 60 100 and more words');
    final grown = controller.graph.nodeById(node.id)!.size.width;
    expect(grown, greaterThan(defaultWidth()));
    controller.applyParams(node.id, 'stop');
    expect(controller.graph.nodeById(node.id)!.size.width, defaultWidth());
  });

  test('a reloaded patch measures its message boxes from their text', () {
    addMessage('delete chord and then some');
    final dump = gateway.dumpJson(controller.instanceId);
    final other = gateway.createInstance();
    gateway.parseJson(other, dump);
    final back = PatcherController.bound(gateway, instanceId: other)
      ..rebuildFromInstance();
    addTearDown(back.dispose);
    expect(back.graph.nodes.single.size.width, greaterThan(defaultWidth()));
  });

  for (final text in ['note 60 100', 'delete chord', 'mode slice']) {
    testWidgets('"$text" shows in full in its box', (tester) async {
      final node = addMessage(text);
      final paragraph = await pumpAtSize(tester, node);
      expect(find.text(text), findsOneWidget);
      expect(paragraph.didExceedMaxLines, isFalse, reason: 'no ellipsis');
    });
  }

  testWidgets('without the growth, a long message would be cut', (
    tester,
  ) async {
    // The control for the test above: at the old fixed width the same
    // message ellipsises, so the growth is what lets it be read.
    final node = addMessage('delete chord and then some');
    final paragraph = await pumpAtSize(
      tester,
      node,
      size: Size(defaultWidth(), node.size.height),
    );
    expect(paragraph.didExceedMaxLines, isTrue);
  });
}
