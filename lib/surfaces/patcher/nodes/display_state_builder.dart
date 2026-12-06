import 'package:flutter/widgets.dart';

import '../../../domain/patcher/display/patch_display_state.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'gui_value_link.dart';

/// Builds a display object's body from what its object shows (issue #571).
///
/// Every display body (`~meter`, `~scope`, `~spectroscope`, ...) draws one
/// [PatchDisplayState] and redraws when the GUI poll reads a new one, so the
/// wiring lives here once: a [GuiValueLink] for the wake-up, and
/// [PatcherController.displayStateOf] — the poll's own read, never a second
/// one — for the state. [T] is the state the node's display read answers;
/// [builder] gets null when it answers none (an object being replaced).
///
/// [builder]'s third argument re-reads at once: a body that has just written
/// to its object (a meter's `clear`, a waveform's mouse) calls it so the
/// change shows without waiting for the next poll.
class DisplayStateBuilder<T extends PatchDisplayState> extends StatefulWidget {
  const DisplayStateBuilder({
    required this.node,
    required this.controller,
    required this.builder,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  /// Draws [state], the object's display state of type [T] or null.
  final Widget Function(BuildContext context, T? state, VoidCallback reread)
  builder;

  @override
  State<DisplayStateBuilder<T>> createState() => _DisplayStateBuilderState<T>();
}

class _DisplayStateBuilderState<T extends PatchDisplayState>
    extends State<DisplayStateBuilder<T>> {
  late final GuiValueLink _gui;
  T? _state;

  @override
  void initState() {
    super.initState();
    _gui = GuiValueLink(
      node: widget.node,
      controller: widget.controller,
      onInbound: (_) => setState(_read),
    );
    _read();
  }

  @override
  void didUpdateWidget(DisplayStateBuilder<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gui.rebind(widget.node);
  }

  @override
  void dispose() {
    _gui.dispose();
    super.dispose();
  }

  void _read() {
    final state = widget.controller.displayStateOf(widget.node.id);
    _state = state is T ? state : null;
  }

  void _reread() {
    if (mounted) setState(_read);
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _state, _reread);
}
