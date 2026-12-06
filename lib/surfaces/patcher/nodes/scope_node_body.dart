import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_scope_screen.dart';
import '../../../domain/patcher/display/patch_scope_trace.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';

/// Body for the `~scope` node — a live [PatchScopeScreen] (issue #571),
/// redrawn when the scope finishes a new trace: the poll compares trace
/// numbers, so a scope between traces costs no repaint. Display only.
class ScopeNodeBody extends StatelessWidget {
  const ScopeNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchScopeTrace>(
      node: node,
      controller: controller,
      builder: (context, trace, _) => PatchScopeScreen(
        trace: trace ?? PatchScopeTrace.empty,
        voice: node.voice,
      ),
    );
  }
}
