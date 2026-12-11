import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_waveform_display.dart';
import '../../../domain/patcher/display/patch_waveform_mode.dart';
import '../../../domain/patcher/display/patch_waveform_view.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'display_state_builder.dart';

/// Body for the `~waveform` node — a live [PatchWaveformDisplay] of the
/// buffer it names (issue #571).
///
/// **In run mode** the mouse is the object's: a press, each drag step and the
/// release go to it as `mouse <x> <y> <state>` — x from 0 to 1 across the
/// display, y from 1 at its top to -1 at its bottom, state 1, 2 and 0 — and
/// the object does what its `setmode` says (select, move a selection edge,
/// scroll and zoom, or draw into the samples) and sends the result from its
/// outlets. The object maps y to an amplitude through its own `vzoom` and
/// `voffset` (and holds a drawn one to the view with `clipdraw`), so the
/// body sends the pointer's place, never an amplitude (issue #647). The body
/// draws what the object then reports, so its own gestures and a selection
/// set over a cable show the same way. A view in mode 0 takes no mouse.
class WaveformNodeBody extends StatefulWidget {
  const WaveformNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  @override
  State<WaveformNodeBody> createState() => _WaveformNodeBodyState();
}

class _WaveformNodeBodyState extends State<WaveformNodeBody> {
  /// Whether a gesture the object took is under way — a move or a release
  /// with no press before it (a press in mode 0) sends nothing.
  bool _pressed = false;

  void _mouse(Offset at, Size size, int state, VoidCallback reread) {
    if (size.isEmpty) return;
    final x = at.dx / size.width;
    final y = PatchWaveformView.mouseY(at.dy / size.height);
    widget.controller.sendControlMessage(
      widget.node.id,
      inlet: 0,
      message: 'mouse ${_num(x)} ${_num(y)} $state',
    );
    reread();
  }

  static String _num(double v) => v.toStringAsFixed(5);

  @override
  Widget build(BuildContext context) {
    return DisplayStateBuilder<PatchWaveformView>(
      node: widget.node,
      controller: widget.controller,
      builder: (context, view, reread) => LayoutBuilder(
        builder: (context, constraints) {
          final size = constraints.biggest;
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) {
              if (e.buttons != kPrimaryButton || view == null) return;
              if (view.mode == PatchWaveformMode.none) return;
              _pressed = true;
              _mouse(e.localPosition, size, 1, reread);
            },
            onPointerMove: (e) {
              if (!_pressed || view == null) return;
              _mouse(e.localPosition, size, 2, reread);
            },
            onPointerUp: (e) {
              if (!_pressed || view == null) return;
              _pressed = false;
              _mouse(e.localPosition, size, 0, reread);
            },
            onPointerCancel: (_) => _pressed = false,
            child: view == null
                ? const SizedBox.expand()
                : PatchWaveformDisplay(view: view, voice: widget.node.voice),
          );
        },
      ),
    );
  }
}
