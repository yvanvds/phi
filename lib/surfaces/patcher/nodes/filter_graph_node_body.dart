import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_filter_band_bar.dart';
import '../../../design/widgets/patcher/patch_filter_graph.dart';
import '../../../domain/patcher/filter_editor/filter_band_mode.dart';
import '../../../domain/patcher/filter_editor/filter_graph_edit.dart';
import '../../../domain/patcher/filter_editor/filter_graph_gesture.dart';
import '../../../domain/patcher/filter_editor/filter_graph_state.dart';
import '../../../domain/patcher/filter_editor/filter_graph_view.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'gui_value_link.dart';

/// Body for the `~filtergraph` node — a live [PatchFilterGraph], the response
/// of its bands with a handle per band, over a [PatchFilterBandBar] that
/// steps through the bands and picks the edited band's type (issue #485).
///
/// The bands are the GUI value read **whole** ([FilterGraphState]): the
/// engine's consistent snapshot. The object's state is not settable, so every
/// edit is one of its own messages on inlet 0, as a patch would send it:
///
/// - a press on a handle makes that band the edited one (`setfilter <i>`);
/// - a drag moves it — across for the frequency, up and down for the gain of
///   a band that reads one — and an Alt-drag, or the wheel over a handle, sets
///   the Q ([FilterGraphGesture]). Each step sends `setparams <i> <f> <g> <q>`
///   and a `bang`, so the object sends the band's settings and then the
///   coefficients, as a drag on Max's `filtergraph~` does;
/// - the strip's arrows send `setfilter`, and its picker the mode's word
///   (`lowpass`, `peaknotch`, ...), which sends the coefficients.
///
/// The response curve is worked out from the coefficients at the engine's
/// sample rate. Like every run-mode performance value the edits are not
/// journaled; the object saves its bands with the patch. While the pointer is
/// down, inbound values are ignored; each write re-reads the bands, and
/// release re-reads them once more.
class FilterGraphNodeBody extends StatefulWidget {
  const FilterGraphNodeBody({
    required this.node,
    required this.controller,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  @override
  State<FilterGraphNodeBody> createState() => _FilterGraphNodeBodyState();
}

class _FilterGraphNodeBodyState extends State<FilterGraphNodeBody> {
  late final GuiValueLink _gui;
  FilterGraphState? _state;
  FilterGraphGesture? _gesture;
  int? _selected;

  @override
  void initState() {
    super.initState();
    _gui = GuiValueLink(
      node: widget.node,
      controller: widget.controller,
      onInbound: _follow,
    );
    _state = FilterGraphState.parse(_gui.value);
  }

  @override
  void didUpdateWidget(FilterGraphNodeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gui.rebind(widget.node);
  }

  @override
  void dispose() {
    _gui.dispose();
    super.dispose();
  }

  /// Take the engine's bands — unless a read came back empty (the object was
  /// busy), which keeps the last ones.
  void _read() {
    final state = FilterGraphState.parse(_gui.value);
    if (state != null) _state = state;
  }

  void _follow(String raw) {
    if (_gesture != null) return;
    final state = FilterGraphState.parse(raw);
    if (state == null || state == _state) return;
    setState(() => _state = state);
  }

  void _message(String message) => widget.controller.sendControlMessage(
    widget.node.id,
    inlet: 0,
    message: message,
  );

  /// Make [band] the edited one, if it is not.
  void _edit(int band) {
    if (band != _state?.edited) _message('setfilter $band');
  }

  void _apply(FilterGraphEdit edit) {
    _message(edit.message);
    widget.controller.setControlBang(widget.node.id, inlet: 0);
    _read();
  }

  FilterGraphView _view(Size size) => FilterGraphView(
    width: size.width,
    height: size.height,
    sampleRate: widget.controller.sampleRate,
  );

  void _down(PointerDownEvent event, Size size) {
    final state = _state;
    if (event.buttons != kPrimaryButton || state == null) return;
    final gesture = FilterGraphGesture(view: _view(size), bands: state.bands);
    final band = gesture.down(
      event.localPosition.dx,
      event.localPosition.dy,
      alt: HardwareKeyboard.instance.isAltPressed,
    );
    if (band == null) return;
    _gesture = gesture;
    setState(() {
      _edit(band);
      _selected = band;
      _read();
    });
  }

  void _move(PointerMoveEvent event) {
    final edit = _gesture?.moveTo(
      event.localPosition.dx,
      event.localPosition.dy,
    );
    if (edit == null) return;
    setState(() => _apply(edit));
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

  /// The wheel over a handle sets that band's Q; anywhere else it is the
  /// canvas's (zoom).
  void _scroll(PointerSignalEvent event, Size size) {
    final state = _state;
    if (event is! PointerScrollEvent || state == null || _gesture != null) {
      return;
    }
    final band = _view(size)
        .hit(state.bands, event.localPosition.dx, event.localPosition.dy);
    if (band == null || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (e) {
      final current = _state;
      if (!mounted || current == null || band >= current.bands.length) return;
      final edit = FilterGraphGesture.wheel(
        current.bands,
        band,
        (e as PointerScrollEvent).scrollDelta.dy,
      );
      if (edit == null) return;
      setState(() {
        _edit(band);
        _apply(edit);
      });
    });
  }

  void _step(int by) {
    final state = _state;
    if (state == null) return;
    final band = state.edited + by;
    if (band < 0 || band >= state.bands.length) return;
    setState(() {
      _edit(band);
      _read();
    });
  }

  void _mode(FilterBandMode mode) {
    setState(() {
      _message(mode.name);
      _read();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final edited = state == null ? 0 : state.edited;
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
                onPointerSignal: (e) => _scroll(e, size),
                child: PatchFilterGraph(
                  state: state,
                  sampleRate: widget.controller.sampleRate,
                  voice: widget.node.voice,
                  selected: _selected,
                ),
              );
            },
          ),
        ),
        PatchFilterBandBar(
          band: edited,
          bands: state?.bands.length ?? 1,
          mode: state?.bands[edited].mode,
          onStep: _step,
          onMode: _mode,
        ),
      ],
    );
  }
}
