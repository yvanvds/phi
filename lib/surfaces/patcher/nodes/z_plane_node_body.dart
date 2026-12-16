import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_z_plane.dart';
import '../../../design/widgets/patcher/patch_z_plane_bar.dart';
import '../../../domain/patcher/filter_editor/z_plane_gesture.dart';
import '../../../domain/patcher/filter_editor/z_plane_root.dart';
import '../../../domain/patcher/filter_editor/z_plane_state.dart';
import '../../../domain/patcher/filter_editor/z_plane_view.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'gui_value_link.dart';

/// Body for the `~zplane` node — a live [PatchZPlane], its sections' poles
/// and zeroes on the z plane, over a [PatchZPlaneBar] with the section count
/// and the check that keeps poles stable (issue #485).
///
/// The sections are the GUI value read **whole** ([ZPlaneState]), the
/// engine's consistent snapshot. The state is not settable, so every edit is
/// one of the object's own messages on inlet 0:
///
/// - a drag on a pole or a zero moves it ([ZPlaneGesture]), each step sent as
///   `pole <i> <re> <im>` or `zero <i> <re> <im>`; the object mirrors the
///   root's partner across the real axis, keeping the coefficients real, and
///   sends the new coefficients, zeroes, poles and gains;
/// - the strip's check sends `pconstrain 1` or `pconstrain 0`.
///
/// The plane reaches out to [ZPlaneView.extentFor] the roots, held still
/// while a drag lasts so the marker stays under the pointer. Like every
/// run-mode performance value the moves are not journaled; the object saves
/// its sections with the patch. While the pointer is down, inbound values are
/// ignored; each move re-reads the sections, and release re-reads them once
/// more.
class ZPlaneNodeBody extends StatefulWidget {
  const ZPlaneNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  @override
  State<ZPlaneNodeBody> createState() => _ZPlaneNodeBodyState();
}

class _ZPlaneNodeBodyState extends State<ZPlaneNodeBody> {
  late final GuiValueLink _gui;
  ZPlaneState? _state;
  ZPlaneGesture? _gesture;
  ZPlaneRoot? _selected;

  /// How far the plane reaches; frozen while a drag lasts.
  double _extent = ZPlaneView.minExtent;

  @override
  void initState() {
    super.initState();
    _gui = GuiValueLink(
      node: widget.node,
      controller: widget.controller,
      onInbound: _follow,
    );
    _read();
  }

  @override
  void didUpdateWidget(ZPlaneNodeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gui.rebind(widget.node);
  }

  @override
  void dispose() {
    _gui.dispose();
    super.dispose();
  }

  /// Take the engine's sections — unless a read came back empty (the object
  /// was busy), which keeps the last ones.
  void _read() {
    final state = ZPlaneState.parse(_gui.value);
    if (state != null) _state = state;
    if (_gesture == null) _extent = ZPlaneView.extentFor(_state);
  }

  void _follow(String raw) {
    if (_gesture != null) return;
    final state = ZPlaneState.parse(raw);
    if (state == null || state == _state) return;
    setState(() {
      _state = state;
      _extent = ZPlaneView.extentFor(state);
    });
  }

  void _message(String message) => widget.controller.sendControlMessage(
    widget.node.id,
    inlet: 0,
    message: message,
  );

  void _down(PointerDownEvent event, Size size) {
    final state = _state;
    if (event.buttons != kPrimaryButton || state == null) return;
    final gesture = ZPlaneGesture(
      view: ZPlaneView(width: size.width, height: size.height, extent: _extent),
      roots: state.roots,
    );
    final root = gesture.down(event.localPosition.dx, event.localPosition.dy);
    if (root == null) return;
    _gesture = gesture;
    setState(() => _selected = root);
  }

  void _move(PointerMoveEvent event) {
    final edit = _gesture?.moveTo(
      event.localPosition.dx,
      event.localPosition.dy,
    );
    if (edit == null) return;
    setState(() {
      _message(edit.message);
      _read();
    });
  }

  void _up() {
    final gesture = _gesture;
    if (gesture == null) return;
    gesture.up();
    _gesture = null;
    setState(() {
      _selected = null;
      _read();
    });
  }

  void _constrain(bool on) {
    setState(() {
      _message('pconstrain ${on ? 1 : 0}');
      _read();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              return Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) => _down(e, size),
                onPointerMove: _move,
                onPointerUp: (_) => _up(),
                onPointerCancel: (_) => _up(),
                child: PatchZPlane(
                  state: state,
                  extent: _extent,
                  voice: widget.node.voice,
                  selected: _selected,
                ),
              );
            },
          ),
        ),
        PatchZPlaneBar(
          sections: state?.sections.length ?? 1,
          constrainPoles: state?.constrainPoles ?? false,
          onConstrain: _constrain,
        ),
      ],
    );
  }
}
