import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_spectrum_graph.dart';
import '../../../domain/patcher/display/patch_spectrum_frame.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';

/// Body for the `~spectroscope` node — a live [PatchSpectrumGraph]
/// (issue #571), redrawn when the analyser finishes a new frame: the poll
/// compares frame numbers. Display only.
class SpectroscopeNodeBody extends StatelessWidget {
  const SpectroscopeNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchSpectrumFrame>(
      node: node,
      controller: controller,
      builder: (context, frame, _) => PatchSpectrumGraph(
        frame: frame ?? PatchSpectrumFrame.empty,
        voice: node.voice,
      ),
    );
  }
}
