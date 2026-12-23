import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/tokens/phi_colors.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/design/widgets/fader/phi_fader.dart';
import 'package:phi/design/widgets/fader/phi_level_bar.dart';
import 'package:phi/domain/midi/graph/graph_eval_context.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_transform_chain.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/shell_layout/layout_node.dart';
import 'package:phi/domain/shell_layout/split_axis.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/midi_graph_controller.dart';
import 'package:phi/engine/state/state_machine_controller.dart';
import 'package:phi/shell/layout/split_tree_view.dart';
import 'package:phi/surfaces/midi/graph/transform_graph_canvas.dart';
import 'package:phi/surfaces/midi/graph/transform_graph_node_view.dart';
import 'package:phi/surfaces/mix/mix_surface.dart';
import 'package:phi/surfaces/racks/editors/editor_slider_row.dart';
import 'package:phi/surfaces/state/state_canvas.dart';
import 'package:phi/surfaces/tracks/tracks_detail_area.dart';

import '../design/test_support/touchpad_scroll.dart';
import '../engine/test_doubles/fake_yse_gateway.dart';

/// Two fingers on a touchpad scroll (issue #733). They never change a value,
/// move a node or resize a pane, and what is around the control scrolls.
void main() {
  late ScrollController around;

  setUp(() => around = ScrollController());
  tearDown(() => around.dispose());

  /// [control] at the top of something that scrolls vertically.
  Future<void> pumpInScroller(WidgetTester tester, Widget control) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              controller: around,
              children: [
                Center(child: control),
                const SizedBox(height: 2000),
              ],
            ),
          ),
        ),
      );

  Future<void> scrollOver(WidgetTester tester, Finder control, Offset pan) =>
      touchpadScroll(tester, tester.getCenter(control), pan);

  group('a scroll over a control changes nothing and scrolls the list', () {
    testWidgets('PhiFader', (tester) async {
      final events = <Object>[];
      await pumpInScroller(
        tester,
        PhiFader(
          value: 0.5,
          onChanged: events.add,
          onChangeEnd: () => events.add('end'),
        ),
      );
      await scrollOver(tester, find.byType(PhiFader), const Offset(0, -150));
      expect(events, isEmpty);
      expect(around.offset, greaterThan(50));
    });

    testWidgets('PhiLevelBar', (tester) async {
      final events = <Object>[];
      await pumpInScroller(
        tester,
        SizedBox(
          width: 80,
          child: PhiLevelBar(
            label: 'send',
            level: 0.5,
            onChanged: events.add,
            onChangeEnd: () => events.add('end'),
          ),
        ),
      );
      await scrollOver(tester, find.byType(PhiLevelBar), const Offset(0, -150));
      expect(events, isEmpty);
      expect(around.offset, greaterThan(50));
    });

    testWidgets('ChannelStrip', (tester) async {
      final events = <Object>[];
      await pumpInScroller(
        tester,
        ChannelStrip(
          name: 'drum',
          volume: 0.5,
          peak: const AlwaysStoppedAnimation(0),
          muted: false,
          soloed: false,
          voiceColor: PhiColors.voice1,
          voiceGlow: PhiColors.voice1Soft,
          onVolumeChangeStart: () => events.add('start'),
          onVolumeChanged: events.add,
          onVolumeChangeEnd: () => events.add('end'),
        ),
      );
      await scrollOver(
        tester,
        find.byKey(ChannelStrip.faderHitAreaKey),
        const Offset(0, -150),
      );
      expect(events, isEmpty);
      expect(around.offset, greaterThan(50));
    });

    testWidgets('EditorSliderRow', (tester) async {
      final events = <Object>[];
      await pumpInScroller(
        tester,
        EditorSliderRow(
          label: 'cutoff',
          value: 0.5,
          min: 0,
          max: 1,
          onChanged: events.add,
          onCommit: events.add,
        ),
      );
      final row = find.byType(EditorSliderRow);
      await scrollOver(tester, row, const Offset(-150, 0));
      expect(events, isEmpty);
      await scrollOver(tester, row, const Offset(-60, -150));
      expect(events, isEmpty);
      expect(around.offset, greaterThan(50));
    });
  });

  testWidgets('a scroll over a send leaves its level alone', (tester) async {
    final gateway = FakeYseGateway();
    final engine = PhiEngine(gateway)..start();
    final kick = engine.addChannel(name: 'kick');
    final verb = engine.addReturn(name: 'verb');
    engine.setChannelSend(kick, 0, returnBus: verb, level: 0.8);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MixSurface(engine: engine)),
      ),
    );
    await scrollOver(
      tester,
      find.byKey(MixSurface.sendLevelKey('kick', 0)),
      const Offset(0, 80),
    );
    expect(engine.channelSends(kick).single.level, 0.8);
    await tester.pumpWidget(const SizedBox());
    await engine.dispose();
    await gateway.dispose();
  });

  testWidgets('a scroll or pinch over a state moves the canvas', (
    tester,
  ) async {
    final controller = StateMachineController();
    addTearDown(controller.dispose);
    final session = SessionState();
    addTearDown(session.dispose);
    final verse = controller.addState(
      name: 'verse',
      position: const Offset(400, 160),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StateCanvas(controller: controller, session: session),
        ),
      ),
    );
    await scrollOver(tester, find.text('verse'), const Offset(-120, 60));
    expect(controller.nodeAt(verse)!.position, const Offset(400, 160));
    final shift = controller.transform.value.getTranslation();
    expect(shift.x, lessThan(-50));
    expect(shift.y, greaterThan(20));

    await touchpadScroll(
      tester,
      tester.getCenter(find.text('verse')),
      Offset.zero,
      scale: 2,
    );
    expect(controller.nodeAt(verse)!.position, const Offset(400, 160));
    expect(controller.transform.value.getMaxScaleOnAxis(), greaterThan(1.5));
  });

  testWidgets('a scroll or pinch over a transform moves the canvas', (
    tester,
  ) async {
    final chain = MidiTransformChain(
      source: MidiClip(bars: 1, notes: const []),
      transforms: const [TransposeTransform(semitones: 5, label: '+5')],
    );
    addTearDown(chain.dispose);
    final controller = MidiGraphController.seededFrom(chain);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransformGraphCanvas(
            controller: controller,
            evalContext: const GraphEvalContext(),
          ),
        ),
      ),
    );
    final node = controller.graph.nodes.single.id;
    final before = graphNodeRect(controller, node);
    await scrollOver(tester, find.text('+5'), const Offset(-120, 60));
    expect(graphNodeRect(controller, node), before);
    final shift = controller.transform.value.getTranslation();
    expect(shift.x, lessThan(-50));
    expect(shift.y, greaterThan(20));

    await touchpadScroll(
      tester,
      tester.getCenter(find.text('+5')),
      Offset.zero,
      scale: 2,
    );
    expect(graphNodeRect(controller, node), before);
    expect(controller.transform.value.getMaxScaleOnAxis(), greaterThan(1.5));
  });

  for (final axis in SplitAxis.values) {
    testWidgets('a scroll over a ${axis.name} splitter resizes nothing', (
      tester,
    ) async {
      final resizes = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: SplitTreeView(
            root: LayoutSplit(
              id: 's1',
              axis: axis,
              children: const [
                LayoutPane(id: 'p1', tabs: ['mix'], active: 'mix'),
                LayoutPane(id: 'p2', tabs: ['midi'], active: 'midi'),
              ],
              fractions: const [0.5, 0.5],
            ),
            buildPane: (_) => const SizedBox.expand(),
            onResize: (_, _, delta) => resizes.add(delta),
          ),
        ),
      );
      await scrollOver(
        tester,
        find.byKey(SplitTreeView.splitterKey('s1', 0)),
        const Offset(120, 120),
      );
      expect(resizes, isEmpty);
    });
  }

  testWidgets('a scroll over the edge of the detail area resizes nothing', (
    tester,
  ) async {
    final resizes = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: TracksDetailArea(
            open: true,
            height: 200,
            onToggle: () {},
            onResize: resizes.add,
            header: const SizedBox(),
            child: const SizedBox(),
          ),
        ),
      ),
    );
    await scrollOver(
      tester,
      find.byKey(TracksDetailArea.resizeKey),
      const Offset(0, -120),
    );
    expect(resizes, isEmpty);
  });
}
