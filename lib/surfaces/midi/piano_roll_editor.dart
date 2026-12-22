import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../design/gestures/phi_drag_devices.dart';
import '../../design/listenable/stepped_listenable.dart';
import '../../design/listenable/visible_listenable_builder.dart';
import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_radii.dart';
import '../../design/tokens/phi_type.dart';
import '../../domain/midi/midi_note.dart';
import '../../domain/midi/midi_pitch.dart';
import '../../domain/midi/note_editor.dart';
import 'piano_roll_caret.dart';
import 'piano_roll_geometry.dart';
import 'piano_roll_painter.dart';
import 'piano_roll_scrollbar.dart';
import 'piano_roll_view.dart';
import 'pitch_window.dart';
import 'roll_axis.dart';

/// The interactive piano roll: hit-tests, drags and keyboard edits on top of
/// [PianoRollPainter]. Gestures author the **source** clip through [editor];
/// the transformed [ghostNotes] paint dim behind so the chain's result stays
/// visible while you edit (issue #28).
///
/// A drag previews locally (the painter follows the pointer) and commits a
/// single [NoteEditor] command on release, so each gesture is one undo step.
///
/// It opens on the pitches of the clip's notes. The others are a scroll away.
class PianoRollEditor extends StatefulWidget {
  const PianoRollEditor({
    required this.editor,
    required this.ghostNotes,
    required this.showGhost,
    required this.bars,
    required this.beatsPerBar,
    this.playhead,
    this.view,
    this.onViewChanged,
    this.onAuditionNote,
    super.key,
  });

  final NoteEditor editor;
  final List<MidiNote> ghostNotes;
  final bool showGhost;
  final int bars;
  final int beatsPerBar;

  /// Called to **preview** a note through its routed voice (design §7, issue
  /// #211): fired when the performer clicks a note (selecting or adding one) or
  /// steps one in with the caret. The surface plays a momentary audition of the
  /// note's `voice`; `null` (bare tests / no MIDI subsystem) makes editing
  /// silent.
  final void Function(MidiNote note)? onAuditionNote;

  /// The engine player's beat position (issue #29). When `null` the roll
  /// paints no playhead; otherwise it animates as the player advances.
  final ValueListenable<double>? playhead;

  /// Session-local zoom and scroll position (issue #189). `null` fits the whole clip
  /// in the width, and the pitches of its notes in the height. The wheel, the
  /// scrollbars, a middle-drag and the zoom keys emit a new view through
  /// [onViewChanged]; the parent owns it so the velocity lane shares the same
  /// horizontal scale.
  final PianoRollView? view;

  /// Called with a fresh [PianoRollView] on every zoom or scroll gesture. `null` makes
  /// the roll fixed, without scrollbars — used by tests.
  final ValueChanged<PianoRollView>? onViewChanged;

  /// How much of the width the vertical scrollbar takes at the right. The velocity
  /// lane leaves it free too, so that the time axes stay aligned.
  static const double scrollbarWidth = PianoRollScrollbar.defaultThickness;

  @override
  State<PianoRollEditor> createState() => _PianoRollEditorState();
}

enum _DragMode { none, move, resizeRight, moveStart, marquee }

class _PianoRollEditorState extends State<PianoRollEditor> {
  final FocusNode _focus = FocusNode(debugLabel: 'piano-roll');

  /// The painted area, without the scrollbar beside it.
  Size _size = Size.zero;

  /// The view as of the last gesture. The parent hands it back in the next frame, and
  /// there can be more gestures before that.
  late PianoRollView? _view = widget.view;

  /// The pitches in the height until [_view] has a pitch axis. Fixed when the clip
  /// opens, so that the notes don't move under the pointer. It only grows, when notes
  /// come in that would not be visible: recorded ones, for example.
  late PitchWindow _pitches = PitchWindow.of(_editor.clip.notes);

  _DragMode _mode = _DragMode.none;

  /// Where the drag started, in beats and lanes: the roll can scroll during a drag.
  double _grabBeat = 0;
  double _grabLane = 0;
  Offset _pointer = Offset.zero;
  bool _marqueeAdditive = false;
  Rect? _marquee;

  /// The step-entry caret (issue #191), or `null` when none is summoned. The
  /// arrow keys move it by one grid step; `Enter` drops a grid-length note at its
  /// lane/beat and advances it; `Escape` dismisses it. Pure view state — a note is
  /// authored through [NoteEditor] like any other edit, so it undoes normally.
  PianoRollCaret? _caret;

  // Live deltas for a move/resize drag (in semitones / beats).
  int _dPitch = 0;
  double _dBeats = 0;

  NoteEditor get _editor => widget.editor;

  @override
  void didUpdateWidget(PianoRollEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final notes = _editor.clip.notes;
    _pitches = identical(oldWidget.editor, _editor)
        ? _pitches.including(notes)
        : PitchWindow.of(notes);
    _view = widget.view;
    if (_mode != _DragMode.none && _view != oldWidget.view) _trackDrag();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  PianoRollGeometry get _geo => PianoRollGeometry(
    size: _size,
    bars: widget.bars,
    beatsPerBar: widget.beatsPerBar,
    pitches: _pitches,
    view: _view,
  );

  double get _grid => _editor.gridDivision;

  /// Snap [beats] to the grid, or pass it through untouched when snapping is
  /// off (`gridDivision <= 0`, the picker's "off").
  double _snap(double beats) =>
      _grid > 0 ? (beats / _grid).round() * _grid : beats;

  /// Step for a fresh note's duration and an arrow-key nudge — the grid, or a
  /// sensible default when snapping is off so both still do something useful.
  double get _step => _grid > 0 ? _grid : _defaultStep;
  static const double _defaultStep = 0.25;

  bool get _shift => HardwareKeyboard.instance.isShiftPressed;
  bool get _ctrl => HardwareKeyboard.instance.isControlPressed;

  // ── Zoom and scroll (issues #189, #198, #723) ─────────────────────────────

  static const double _wheelZoomIn = 1.15;
  static const double _wheelZoomOut = 1 / 1.15;
  static const double _keyZoomIn = 1.2;
  static const double _keyZoomOut = 1 / 1.2;

  /// Changes only the axes that are given. The other one keeps fitting the roll if it
  /// does so now.
  void _changeView({RollAxis? beats, RollAxis? lanes}) {
    final onChanged = widget.onViewChanged;
    if (onChanged == null || _size.isEmpty) return;
    final view = _view ?? const PianoRollView();
    final next = view.copyWith(beats: beats, lanes: lanes);
    if (next == view) return;
    _view = next;
    onChanged(next);
  }

  void _zoomHorizontal(double factor, double anchorX) {
    final geo = _geo;
    _changeView(
      beats: geo.beatAxis.zoomed(
        factor: factor,
        anchor: anchorX,
        viewport: _size.width,
        extent: geo.beatSpan,
        maxScale: PianoRollView.maxPixelsPerBeat,
      ),
    );
  }

  void _zoomVertical(double factor, double anchorY) => _changeView(
    lanes: _geo.laneAxis.zoomed(
      factor: factor,
      anchor: anchorY,
      viewport: _size.height,
      extent: PianoRollGeometry.laneCount,
      maxScale: PianoRollView.maxLaneHeight,
    ),
  );

  RollAxis _beatsScrolledTo(double beat) {
    final geo = _geo;
    return geo.beatAxis.scrolledTo(
      beat,
      viewport: _size.width,
      extent: geo.beatSpan,
    );
  }

  RollAxis _lanesScrolledTo(double lane) => _geo.laneAxis.scrolledTo(
    lane,
    viewport: _size.height,
    extent: PianoRollGeometry.laneCount,
  );

  /// Scrolls to [pitch] when it is not in view.
  void _showPitch(double pitch) {
    final lane = PianoRollGeometry.laneOfPitch(pitch);
    final axis = _geo.laneAxis;
    final next = axis.showing(
      lane - 0.5,
      lane + 0.5,
      viewport: _size.height,
      extent: PianoRollGeometry.laneCount,
    );
    if (next != axis) _changeView(lanes: next);
  }

  /// Two fingers on a touchpad, over the notes or a scrollbar.
  void _onTouchpadScroll(PointerPanZoomUpdateEvent event) =>
      _panBy(event.localPanDelta);

  /// Moves the content by [delta] pixels: a middle-drag, or two fingers on a touchpad.
  /// The time axis only moves once it is zoomed; before that all of it is in view.
  void _panBy(Offset delta) {
    if (_size.isEmpty) return;
    final geo = _geo;
    _changeView(
      beats: geo.beatsPannedBy(delta.dx),
      lanes: delta.dy == 0 ? null : _lanesScrolledTo(geo.laneForY(-delta.dy)),
    );
  }

  /// Middle-mouse drag pans the roll (issue #198) — a conflict-free companion to
  /// the scrollbars that leaves the left button free for editing. Tracked on the
  /// enclosing [Listener] so it works anywhere over the roll, not just the thin
  /// scrollbar strips.
  bool _middlePanning = false;

  void _onPointerDown(PointerDownEvent event) {
    if (event.buttons == kMiddleMouseButton) _middlePanning = true;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_middlePanning && event.buttons == kMiddleMouseButton) {
      _panBy(event.delta);
    }
  }

  void _onPointerUp(PointerUpEvent event) => _middlePanning = false;

  /// The wheel scrolls through the pitches. Ctrl+wheel zooms: horizontal by default
  /// (anchored on the pointer's beat), vertical with Shift held.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || widget.onViewChanged == null) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0 || _size.isEmpty) return;
    final VoidCallback act;
    if (_ctrl) {
      final zoomIn = dy < 0; // wheel-up (negative delta) magnifies
      final factor = zoomIn ? _wheelZoomIn : _wheelZoomOut;
      act = _shift
          ? () => _zoomVertical(factor, event.localPosition.dy)
          : () => _zoomHorizontal(factor, event.localPosition.dx);
    } else {
      // In a low roll, one notch must not skip pitches.
      final limit = _size.height / 3;
      final next = _lanesScrolledTo(_geo.laneForY(dy.clamp(-limit, limit)));
      // At the end, let what is around the roll scroll.
      if (next == _geo.laneAxis) return;
      act = () => _changeView(lanes: next);
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) => act());
  }

  // ── Tap: select or add ────────────────────────────────────────────────────

  void _onTapUp(TapUpDetails d) {
    _focus.requestFocus();
    final hit = _geo.hitTest(_editor.clip.notes, d.localPosition);
    if (hit != null) {
      _shift ? _editor.toggle(hit.index) : _editor.selectOnly(hit.index);
      // Preview the clicked note through its routed voice (design §7).
      widget.onAuditionNote?.call(_editor.clip.notes[hit.index]);
      return;
    }
    // Empty cell → add a note snapped to the grid at the clicked lane.
    final added = MidiNote(
      pitch: _geo.pitchForY(d.localPosition.dy).toDouble(),
      start: _snap(_geo.beatForX(d.localPosition.dx))
          .clamp(0.0, double.infinity),
      duration: _step,
      velocity: 0.7,
    );
    _editor.addNote(added);
    widget.onAuditionNote?.call(added);
  }

  // ── Drag: move / resize / marquee ─────────────────────────────────────────

  void _onPanStart(DragStartDetails d) {
    _focus.requestFocus();
    final geo = _geo;
    _pointer = d.localPosition;
    _grabBeat = geo.beatForX(_pointer.dx);
    _grabLane = geo.laneForY(_pointer.dy);
    _dPitch = 0;
    _dBeats = 0;
    final hit = geo.hitTest(_editor.clip.notes, d.localPosition);
    if (hit == null) {
      _mode = _DragMode.marquee;
      _marqueeAdditive = _shift;
      setState(
        () => _marquee = Rect.fromPoints(d.localPosition, d.localPosition),
      );
      return;
    }
    if (!_editor.isSelected(hit.index)) {
      _shift
          ? _editor.setSelection({..._editor.selection, hit.index})
          : _editor.selectOnly(hit.index);
    }
    _mode = switch (hit.edge) {
      NoteEdge.body => _DragMode.move,
      NoteEdge.left => _DragMode.moveStart,
      NoteEdge.right => _DragMode.resizeRight,
    };
  }

  void _onPanUpdate(DragUpdateDetails d) {
    _pointer = d.localPosition;
    setState(_trackDrag);
  }

  /// Works out what the drag does with the pointer where it is now, in the view as it
  /// is now.
  void _trackDrag() {
    final geo = _geo;
    if (_mode == _DragMode.marquee) {
      final start = Offset(geo.xForBeat(_grabBeat), geo.yForLane(_grabLane));
      _marquee = Rect.fromPoints(start, _pointer);
      return;
    }
    _dBeats = _snap(geo.beatForX(_pointer.dx) - _grabBeat);
    _dPitch = _mode == _DragMode.move
        ? geo.pitchForY(_pointer.dy) - PianoRollGeometry.pitchOfLane(_grabLane)
        : 0;
  }

  void _onPanEnd(DragEndDetails d) {
    if (_mode == _DragMode.marquee) {
      _applyMarquee();
    } else {
      switch (_mode) {
        case _DragMode.move:
          _editor.moveSelection(dPitch: _dPitch, dBeats: _dBeats);
        case _DragMode.moveStart:
          _editor.moveSelection(dBeats: _dBeats);
        case _DragMode.resizeRight:
          _editor.resizeSelection(_dBeats);
        case _DragMode.none:
        case _DragMode.marquee:
          break;
      }
    }
    setState(() {
      _mode = _DragMode.none;
      _marquee = null;
      _dPitch = 0;
      _dBeats = 0;
    });
  }

  void _applyMarquee() {
    final rect = _marquee;
    if (rect == null) return;
    final hits = <int>{};
    final notes = _editor.clip.notes;
    for (var i = 0; i < notes.length; i++) {
      if (_geo.hitRect(notes[i]).overlaps(rect)) hits.add(i);
    }
    _editor.setSelection(
      _marqueeAdditive ? {..._editor.selection, ...hits} : hits,
    );
  }

  // ── Keyboard ──────────────────────────────────────────────────────────────

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (_ctrl) {
      // Ctrl+= / Ctrl+- zoom horizontally around the roll's centre (issue #189).
      // Ctrl+C / X / V are the note clipboard (issue #724).
      // Everything else (Ctrl+Z/Y) bubbles: the shell routes undo/redo to the
      // focused surface's stack (undo follows focus, #119).
      switch (key) {
        case LogicalKeyboardKey.equal:
        case LogicalKeyboardKey.add:
        case LogicalKeyboardKey.numpadAdd:
          _zoomHorizontal(_keyZoomIn, _size.width / 2);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.minus:
        case LogicalKeyboardKey.numpadSubtract:
          _zoomHorizontal(_keyZoomOut, _size.width / 2);
          return KeyEventResult.handled;
        case LogicalKeyboardKey.keyC when !_shift:
          _editor.copySelection();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.keyX when !_shift:
          _editor.cutSelection();
          return KeyEventResult.handled;
        case LogicalKeyboardKey.keyV when !_shift:
          // Holding the key down must not fill the clip.
          if (event is KeyDownEvent) _paste();
          return KeyEventResult.handled;
        default:
          return KeyEventResult.ignored;
      }
    }
    switch (key) {
      case LogicalKeyboardKey.arrowUp:
        _arrow(dPitch: 1);
      case LogicalKeyboardKey.arrowDown:
        _arrow(dPitch: -1);
      case LogicalKeyboardKey.arrowLeft:
        _arrow(dBeats: -_step);
      case LogicalKeyboardKey.arrowRight:
        _arrow(dBeats: _step);
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
        _dropAtCaret();
      case LogicalKeyboardKey.delete:
      case LogicalKeyboardKey.backspace:
        _editor.deleteSelection();
      case LogicalKeyboardKey.escape:
        if (_caret != null) {
          setState(() => _caret = null);
        } else {
          _editor.clearSelection();
        }
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  /// Pastes at the beat of the caret, which then moves past the notes: the next paste
  /// follows on. The notes keep their pitches.
  void _paste() {
    final caret = _caret;
    final next = _editor.paste(at: caret?.beat);
    if (next == null) return;
    if (caret != null) setState(() => _caret = caret.copyWith(beat: next));
    _showSelectedNotes();
  }

  /// Scrolls to the selected notes, along the axes that were zoomed or scrolled. The
  /// others show all notes. When they don't fit, their start and highest pitch are in
  /// view.
  void _showSelectedNotes() {
    final clip = _editor.clip;
    final notes = [for (final i in _editor.selection) clip.notes[i]];
    if (notes.isEmpty || _size.isEmpty) return;
    RollAxis show(
      RollAxis axis,
      Iterable<double> from,
      Iterable<double> to,
      double viewport,
      num extent,
    ) {
      final first = from.reduce(math.min);
      final last = math.min(to.reduce(math.max), first + viewport / axis.scale);
      return axis.showing(first, last, viewport: viewport, extent: extent);
    }

    final geo = _geo;
    final lanes = notes.map((n) => PianoRollGeometry.laneOfPitch(n.pitch));
    _changeView(
      beats: _view?.beats == null
          ? null
          : show(
              geo.beatAxis,
              notes.map((n) => n.start),
              notes.map((n) => n.start + n.duration),
              _size.width,
              // The paste can have made the clip longer than the widget knows.
              math.max(geo.beatSpan, clip.totalBeats),
            ),
      lanes: _view?.lanes == null
          ? null
          : show(
              geo.laneAxis,
              lanes.map((lane) => lane - 0.5),
              lanes.map((lane) => lane + 0.5),
              _size.height,
              PianoRollGeometry.laneCount,
            ),
    );
  }

  // ── Step entry: the caret (issue #191) ────────────────────────────────────

  /// The lane a freshly-summoned caret sits on — the middle of the pitches in view, so
  /// the first step-entry note lands somewhere on-screen.
  int get _homePitch => _geo.pitchForY(_size.height / 2);

  /// A caret at the resting origin — beat 0, middle lane.
  PianoRollCaret get _home => PianoRollCaret(beat: 0, pitch: _homePitch);

  /// An arrow key. The caret wins when it is up (step entry); otherwise a
  /// selection is nudged as before (#189/#190); with neither, the arrow summons
  /// the caret and moves it, so an empty roll enters step mode on the first press.
  void _arrow({int dPitch = 0, double dBeats = 0}) {
    if (_caret != null) {
      _moveCaret(dPitch: dPitch, dBeats: dBeats);
    } else if (_editor.selection.isNotEmpty) {
      _editor.moveSelection(dPitch: dPitch, dBeats: dBeats);
      if (dPitch != 0) _showSelection(up: dPitch > 0);
    } else {
      setState(() => _caret = _home);
      _moveCaret(dPitch: dPitch, dBeats: dBeats);
    }
  }

  /// Scrolls to the selected note that is furthest [up], or down.
  void _showSelection({required bool up}) {
    final notes = _editor.clip.notes;
    final pitches = [for (final i in _editor.selection) notes[i].pitch];
    if (pitches.isEmpty) return;
    _showPitch(pitches.reduce(up ? math.max : math.min));
  }

  /// Move the caret by one grid step, clamped to the clip origin and the MIDI
  /// pitches. The roll scrolls along.
  void _moveCaret({int dPitch = 0, double dBeats = 0}) {
    final c = _caret;
    if (c == null) return;
    final next = c.copyWith(
      beat: (c.beat + dBeats).clamp(0.0, double.infinity),
      pitch: (c.pitch + dPitch).clamp(0, MidiPitch.max),
    );
    setState(() => _caret = next);
    _showPitch(next.pitch.toDouble());
  }

  /// Drop a grid-length note at the caret (summoning one at the origin first when
  /// none is up), then advance the caret by the grid so a run of `Enter`s lays
  /// notes end to end. The add goes through [NoteEditor], so it undoes normally.
  void _dropAtCaret() {
    final c = _caret ?? _home;
    final added = MidiNote(
      pitch: c.pitch.toDouble(),
      start: c.beat,
      duration: _step,
      velocity: 0.7,
    );
    _editor.addNote(added);
    // Preview the stepped-in note through its routed voice (design §7).
    widget.onAuditionNote?.call(added);
    setState(() => _caret = c.copyWith(beat: c.beat + _step));
    _showPitch(added.pitch);
  }

  /// Source notes with the in-flight drag delta applied to the selection, so
  /// the roll tracks the pointer before the edit is committed.
  List<MidiNote> _displayNotes() {
    final notes = _editor.clip.notes;
    if (_mode == _DragMode.none || (_dPitch == 0 && _dBeats == 0)) {
      return notes;
    }
    final sel = _editor.selection;
    return [
      for (var i = 0; i < notes.length; i++)
        if (sel.contains(i)) _previewNote(notes[i]) else notes[i],
    ];
  }

  MidiNote _previewNote(MidiNote n) {
    switch (_mode) {
      case _DragMode.move:
      case _DragMode.moveStart:
        return NoteEditor.moved(n, dPitch: _dPitch, dBeats: _dBeats);
      case _DragMode.resizeRight:
        final dur = n.duration + _dBeats;
        return n.copyWith(duration: dur < _grid ? _grid : dur);
      case _DragMode.none:
      case _DragMode.marquee:
        return n;
    }
  }

  /// The painted roll. When a [PianoRollEditor.playhead] is supplied, the
  /// `CustomPaint` is wrapped in a [VisibleListenableBuilder] so a moving playhead
  /// repaints only the painter (not the gesture layer or the surrounding
  /// chrome), and only when it is on another pixel. `_displayNotes()` is read
  /// inside the builder so an in-flight drag still tracks the pointer while the
  /// playhead animates.
  Widget _buildRoll(BuildContext context) {
    final playhead = widget.playhead;
    if (playhead == null) return _painter(0);
    final geo = _geo;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return VisibleListenableBuilder(
      listenable: SteppedListenable(playhead, () {
        final beat = playhead.value;
        // At 0 there is no line.
        if (beat <= 0) return null;
        // Outside the roll it is the same wherever it is.
        final x = geo.xForBeat(beat).clamp(-1, geo.size.width + 1);
        return (x * pixelRatio).round();
      }),
      builder: (context) => _painter(playhead.value),
    );
  }

  /// The scrollbars (issue #198). Not every pitch is in view, so the vertical one is
  /// there from the start, beside the notes: it would cover the ends of the last ones.
  /// The horizontal one floats over the lowest lane while the time axis is zoomed.
  /// Dragging a thumb changes the same view as the middle-drag and the zoom.
  List<Widget> _scrollbars() {
    if (widget.onViewChanged == null || _size.isEmpty) return const [];
    const t = PianoRollScrollbar.defaultThickness;
    final geo = _geo;
    final beats = geo.beatAxis;
    final lanes = geo.laneAxis;
    return [
      if (_view?.beats != null)
        Positioned(
          left: 0,
          right: PianoRollEditor.scrollbarWidth,
          bottom: 0,
          height: t,
          child: Listener(
            onPointerPanZoomUpdate: _onTouchpadScroll,
            child: PianoRollScrollbar(
              axis: Axis.horizontal,
              contentExtent: geo.beatSpan.toDouble(),
              viewportExtent: _size.width / beats.scale,
              offset: beats.scroll,
              onScrollTo: (beat) => _changeView(beats: _beatsScrolledTo(beat)),
            ),
          ),
        ),
      Positioned(
        top: 0,
        right: 0,
        bottom: 0,
        width: PianoRollEditor.scrollbarWidth,
        child: Listener(
          onPointerPanZoomUpdate: _onTouchpadScroll,
          child: PianoRollScrollbar(
            axis: Axis.vertical,
            contentExtent: PianoRollGeometry.laneCount.toDouble(),
            viewportExtent: _size.height / lanes.scale,
            offset: lanes.scroll,
            onScrollTo: (lane) => _changeView(lanes: _lanesScrolledTo(lane)),
          ),
        ),
      ),
    ];
  }

  Widget _painter(double playhead) => CustomPaint(
    size: Size.infinite,
    painter: PianoRollPainter(
      sourceNotes: _displayNotes(),
      ghostNotes: widget.ghostNotes,
      selection: _editor.selection,
      bars: widget.bars,
      beatsPerBar: widget.beatsPerBar,
      revision: _editor.revision,
      marquee: _marquee,
      showGhost: widget.showGhost,
      pitches: _pitches,
      playhead: playhead,
      view: _view,
      caret: _caret,
      caretLength: _step,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Container(
        decoration: BoxDecoration(
          color: PhiColors.bg0,
          border: Border.all(color: PhiColors.line1),
          borderRadius: PhiRadii.all2,
        ),
        clipBehavior: Clip.antiAlias,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final right = widget.onViewChanged == null
                ? 0.0
                : PianoRollEditor.scrollbarWidth;
            _size = Size(
              math.max(0, constraints.maxWidth - right),
              constraints.maxHeight,
            );
            final visible = _geo.visiblePitches;
            return Stack(
              children: [
                Positioned.fill(
                  right: right,
                  child: Listener(
                    onPointerSignal: _onPointerSignal,
                    onPointerDown: _onPointerDown,
                    onPointerMove: _onPointerMove,
                    onPointerUp: _onPointerUp,
                    onPointerCancel: (_) => _middlePanning = false,
                    onPointerPanZoomUpdate: _onTouchpadScroll,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      supportedDevices: PhiDragDevices.editing,
                      // Where the button went down, not where the drag was
                      // recognised: that can be a few thin lanes further.
                      dragStartBehavior: DragStartBehavior.down,
                      onTapUp: _onTapUp,
                      onPanStart: _onPanStart,
                      onPanUpdate: _onPanUpdate,
                      onPanEnd: _onPanEnd,
                      child: ClipRect(child: _buildRoll(context)),
                    ),
                  ),
                ),
                Positioned(
                  left: 10,
                  top: 8,
                  child: IgnorePointer(
                    child: Text(
                      'p${visible.low}–${visible.high} · ${widget.bars} bars'
                          .toUpperCase(),
                      style: PhiType.caption().copyWith(color: PhiColors.fg3),
                    ),
                  ),
                ),
                ..._scrollbars(),
              ],
            );
          },
        ),
      ),
    );
  }
}
