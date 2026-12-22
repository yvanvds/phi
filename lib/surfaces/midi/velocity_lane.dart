import 'package:flutter/widgets.dart';

import '../../design/gestures/phi_drag_devices.dart';
import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../domain/midi/midi_note.dart';
import '../../domain/midi/note_editor.dart';
import 'piano_roll_geometry.dart';
import 'piano_roll_view.dart';
import 'velocity_lane_painter.dart';

/// Interactive velocity strip under the roll. Click a column to set that
/// note's velocity from the pointer height; drag horizontally to paint across
/// several notes. The whole drag commits as one undoable edit. Two fingers on a
/// touchpad scroll the roll in time and leave the velocities alone.
class VelocityLane extends StatefulWidget {
  const VelocityLane({
    required this.editor,
    required this.notes,
    required this.bars,
    required this.beatsPerBar,
    this.view,
    this.onViewChanged,
    this.height = 72,
    super.key,
  });

  final NoteEditor editor;
  final List<MidiNote> notes;
  final int bars;
  final int beatsPerBar;

  /// The roll's session-local pan/zoom (issue #189) so a column sits under its
  /// note at any horizontal zoom — the lane shares the roll's one geometry.
  /// `null` fits the whole clip to the width, as before.
  final PianoRollView? view;

  /// Called with the view to show after a horizontal scroll over the lane.
  final ValueChanged<PianoRollView>? onViewChanged;

  final double height;

  @override
  State<VelocityLane> createState() => _VelocityLaneState();
}

class _VelocityLaneState extends State<VelocityLane> {
  /// Live velocities during a drag, keyed by note index. Committed on pan end.
  final Map<int, double> _preview = {};
  Size _size = Size.zero;

  /// The view as it is now. Several scroll steps can come in before the parent
  /// rebuilds with the last one.
  PianoRollView? _view;

  @override
  void initState() {
    super.initState();
    _view = widget.view;
  }

  @override
  void didUpdateWidget(VelocityLane oldWidget) {
    super.didUpdateWidget(oldWidget);
    _view = widget.view;
  }

  PianoRollGeometry get _geo => PianoRollGeometry(
    size: _size,
    bars: widget.bars,
    beatsPerBar: widget.beatsPerBar,
    view: _view,
  );

  static const double _hitTolPx = 8;

  double _velAt(double localY) =>
      (1 - localY / _size.height).clamp(0.0, 1.0).toDouble();

  int? _noteAt(double localX) {
    if (_size.isEmpty) return null;
    final geo = _geo;
    int? best;
    var bestDx = _hitTolPx;
    for (var i = 0; i < widget.notes.length; i++) {
      final dx = (geo.xForBeat(widget.notes[i].start) - localX).abs();
      if (dx <= bestDx) {
        best = i;
        bestDx = dx;
      }
    }
    return best;
  }

  void _scrollBy(double dx) {
    final onChanged = widget.onViewChanged;
    if (onChanged == null || _size.isEmpty) return;
    final beats = _geo.beatsPannedBy(dx);
    if (beats == null) return;
    final next = _view!.copyWith(beats: beats);
    if (next == _view) return;
    _view = next;
    onChanged(next);
  }

  void _paint(Offset local) {
    final i = _noteAt(local.dx);
    if (i == null) return;
    setState(() => _preview[i] = _velAt(local.dy));
  }

  void _commit() {
    if (_preview.isNotEmpty) {
      widget.editor.setVelocities(Map<int, double>.of(_preview));
    }
    setState(_preview.clear);
  }

  @override
  Widget build(BuildContext context) {
    final display = [
      for (var i = 0; i < widget.notes.length; i++)
        _preview.containsKey(i)
            ? widget.notes[i].copyWith(velocity: _preview[i])
            : widget.notes[i],
    ];
    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: PhiColors.bg0,
        border: Border.all(color: PhiColors.line1),
        borderRadius: PhiRadii.all2,
      ),
      clipBehavior: Clip.antiAlias,
      // Within the border, so that the lane is as wide as the roll above it.
      child: LayoutBuilder(
        builder: (context, constraints) {
          _size = constraints.biggest;
          return Listener(
            onPointerPanZoomUpdate: (event) =>
                _scrollBy(event.localPanDelta.dx),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              supportedDevices: PhiDragDevices.editing,
              onTapDown: (d) {
                final i = _noteAt(d.localPosition.dx);
                if (i != null) {
                  widget.editor.setVelocities({i: _velAt(d.localPosition.dy)});
                }
              },
              onPanStart: (d) => _paint(d.localPosition),
              onPanUpdate: (d) => _paint(d.localPosition),
              onPanEnd: (_) => _commit(),
              child: CustomPaint(
                size: Size.infinite,
                painter: VelocityLanePainter(
                  notes: display,
                  selection: widget.editor.selection,
                  bars: widget.bars,
                  beatsPerBar: widget.beatsPerBar,
                  revision: widget.editor.revision,
                  view: widget.view,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
