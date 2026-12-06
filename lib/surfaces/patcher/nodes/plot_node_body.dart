import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_plot_graph.dart';
import '../../../domain/patcher/display/patch_plot_frame.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';

/// Body for the `~plot` node — a live [PatchPlotGraph] of every subplot
/// (issue #571), redrawn when the object publishes a new frame (new data or
/// new axes): the poll compares frame numbers. Display only.
class PlotNodeBody extends StatelessWidget {
  const PlotNodeBody({required this.node, required this.controller, super.key});

  final PatchNode node;
  final PatcherController controller;

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchPlotFrame>(
      node: node,
      controller: controller,
      builder: (context, frame, _) => PatchPlotGraph(
        frame: frame ?? PatchPlotFrame.empty,
        voice: node.voice,
      ),
    );
  }
}
