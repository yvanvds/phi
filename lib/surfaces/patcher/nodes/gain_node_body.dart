import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../design/gestures/phi_drag_devices.dart';
import '../../../design/widgets/fader/slider_semantics.dart';
import '../../../design/widgets/patcher/patch_gain_fader.dart';
import '../../../domain/patcher/gain_fader_args.dart';
import '../../../domain/patcher/gain_fader_state.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'gui_value_link.dart';

/// Body for the `~gain` node — the mixer fader libYSE keeps and leaves to the
/// host to draw (issue #598), as a live [PatchGainFader].
///
/// The object's GUI value is `<position> <size>` ([GainFaderState]), read as
/// one whole string so the two cells always agree. The fader shows the
/// position as a fraction of its `size` steps, with a unity mark where the
/// creation arguments' taper ([GainFaderArgs]) puts unity gain — position 128
/// of 158 by default.
///
/// **Dragging** works as Max's `gain~` does under the mouse: the position
/// under the pointer, a whole step, goes to the left inlet as a number
/// ([PatcherController.setControlInt]); the object ramps its gain to it and
/// sends it from its right outlet. Only a change of step is sent. Like the
/// `.slider`, the fader follows positions arriving over cables through a
/// [GuiValueLink], except while the pointer has hold of it, and re-reads the
/// object once on release.
///
/// A screen reader hears the position and moves it in steps (issue #753).
///
/// The left inlet and outlet still carry the signal: the body only draws the
/// fader, and the node's ports come from the engine.
class GainNodeBody extends StatefulWidget {
  const GainNodeBody({required this.node, required this.controller, super.key});

  final PatchNode node;
  final PatcherController controller;

  @override
  State<GainNodeBody> createState() => _GainNodeBodyState();
}

class _GainNodeBodyState extends State<GainNodeBody> {
  late final GuiValueLink _gui;
  late GainFaderState _state;

  /// True from the press until the release — the window in which the fader
  /// belongs to the pointer and not to the engine.
  bool _held = false;

  @override
  void initState() {
    super.initState();
    _gui = GuiValueLink(
      node: widget.node,
      controller: widget.controller,
      onInbound: _follow,
    );
    _state = _parse(_gui.value);
  }

  @override
  void didUpdateWidget(GainNodeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gui.rebind(widget.node);
  }

  @override
  void dispose() {
    _gui.dispose();
    super.dispose();
  }

  GainFaderArgs get _args =>
      GainFaderArgs.parse(widget.controller.argsOf(widget.node.id));

  GainFaderState _parse(String raw) =>
      GainFaderState.parse(raw, fallbackSize: _args.size);

  /// The engine reported a new value: move the fader to it, unless the user is
  /// the one moving it.
  void _follow(String raw) {
    if (_held) return;
    final next = _parse(raw);
    if (next == _state) return;
    setState(() => _state = next);
  }

  void _drag(double y, double height) {
    final to = _state.positionAt(PatchGainFader.fractionAt(y, height));
    final first = !_held;
    _held = true;
    if (!first && to == _state.position) return;
    setState(() => _state = GainFaderState(position: to, size: _state.size));
    widget.controller.setControlInt(widget.node.id, inlet: 0, value: to);
  }

  /// Hand the fader back to the engine and re-read it once.
  void _release() {
    if (!_held) return;
    setState(() {
      _held = false;
      _state = _parse(_gui.value);
    });
  }

  /// The position one step of a screen reader away: 5 % of the throw, and at least
  /// one position.
  double _stepped(int direction) {
    final by = math.max(1, (_state.top / 20).round());
    return (_state.position + direction * by).clamp(0, _state.top).toDouble();
  }

  void _step(double position) {
    widget.controller.setControlInt(
      widget.node.id,
      inlet: 0,
      value: position.round(),
    );
    setState(() => _state = _parse(_gui.value));
  }

  /// Not from a `LayoutBuilder`: that lays out again on every value, which marks the
  /// semantics around it (issue #753).
  double get _height => context.size?.height ?? 0;

  @override
  Widget build(BuildContext context) {
    final unity = _args.unityAt(_state.size);
    return SliderSemantics(
      label: 'gain',
      value: _state.position.toDouble(),
      stepped: _stepped,
      format: (position) => '${position.round()} of ${_state.top}',
      onStep: _step,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        supportedDevices: PhiDragDevices.editing,
        onVerticalDragDown: (d) => _drag(d.localPosition.dy, _height),
        onVerticalDragUpdate: (d) => _drag(d.localPosition.dy, _height),
        onVerticalDragEnd: (_) => _release(),
        onVerticalDragCancel: _release,
        child: PatchGainFader(
          position: _state.fraction,
          unity: unity == null
              ? null
              : GainFaderState.fractionOf(unity, _state.size),
          voice: widget.node.voice,
        ),
      ),
    );
  }
}
