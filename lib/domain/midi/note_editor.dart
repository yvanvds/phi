import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../project/entity_address.dart';
import 'edit/add_note_command.dart';
import 'edit/add_notes_command.dart';
import 'edit/clip_edit_command.dart';
import 'edit/composite_clip_command.dart';
import 'edit/delete_notes_command.dart';
import 'edit/edit_notes_command.dart';
import 'edit/set_length_command.dart';
import 'midi_clip.dart';
import 'midi_note.dart';
import 'midi_pitch.dart';
import 'note_clipboard.dart';

/// Edits the notes and length of one [clip]: what the piano roll and the velocity
/// lane work on, wherever the clip lives.
///
/// Holds the [selection], a set of note **indices** into [MidiClip.notes], and
/// turns every gesture into one [ClipEditCommand]. A subclass decides in [run]
/// what happens with it and which undo stack it goes on: a `ClipEditor` has its
/// own, a `RegistryClipEditor` uses that of its surface.
///
/// Notifies (and bumps [revision]) on every edit *and* every selection change
/// so the piano roll repaints both the notes and the highlight. The editor
/// enforces domain invariants — pitch stays a MIDI pitch, start never goes
/// negative, duration never drops below one grid step — while the widget layer
/// owns pixel↔beat snapping.
abstract class NoteEditor extends ChangeNotifier {
  NoteEditor({
    this.gridDivision = defaultGridDivision,
    this.autoExtend = true,
    NoteClipboard? clipboard,
  }) : clipboard = clipboard ?? NoteClipboard();

  /// The clip being edited. The same instance for as long as the editor lives.
  MidiClip get clip;

  /// Where [clip] is in the project, or `null`.
  EntityAddress? get address;

  /// Where [copySelection] puts notes and [paste] takes them from. Share it to paste
  /// into another clip.
  final NoteClipboard clipboard;

  /// Carries out [command], which is on [clip], as one undo step.
  @protected
  void run(ClipEditCommand command);

  static const double defaultGridDivision = 0.25;

  /// Snap resolution in beats, driven by the header snap picker (issue #189).
  /// 0.25 = sixteenth-note grid (the painter's finest line). **0 disables
  /// snapping** — add / drag / resize / nudge run free. Duration still floors at
  /// [durationFloor] so a note is never zero-length even with snapping off.
  double gridDivision;

  /// Whether entering or dragging a note past the clip's declared end grows
  /// [MidiClip.bars] to fit (issue #190, design §5 / decision 2). **On by
  /// default.** The grow is journaled together with the note edit (a
  /// [CompositeClipCommand]), so one undo restores both the note and the old
  /// length. A header toggle drives this; it is view state, not persisted.
  bool autoExtend;

  /// The safety floor a note's duration is held to when snapping is off — a
  /// 1/64 note, small enough never to get in the way, large enough never to
  /// vanish.
  static const double minDuration = 0.0625;

  Set<int> _selection = const {};
  int _revision = 0;

  /// Monotonic repaint key — bumps on any edit or selection change.
  int get revision => _revision;

  Set<int> get selection => Set.unmodifiable(_selection);
  bool isSelected(int index) => _selection.contains(index);

  // ── Selection ────────────────────────────────────────────────────────────

  void clearSelection() => _setSelection(const {});

  void selectOnly(int index) => _setSelection({index});

  void toggle(int index) {
    final next = Set<int>.of(_selection);
    next.contains(index) ? next.remove(index) : next.add(index);
    _setSelection(next);
  }

  /// Replaces the selection wholesale — used by marquee select and
  /// shift-extend (the caller unions with the prior set as needed).
  void setSelection(Set<int> indices) => _setSelection(Set<int>.of(indices));

  void _setSelection(Set<int> next) {
    if (setEquals(_selection, next)) return;
    _selection = next;
    _bump();
  }

  // ── Edits ────────────────────────────────────────────────────────────────

  /// The floor a note's duration is held to: the snap step when snapping is on,
  /// else [minDuration] so a note is never zero-length.
  double get durationFloor => gridDivision > 0 ? gridDivision : minDuration;

  /// Adds a note (clamped + floored to domain bounds) and selects it. When the
  /// note runs past the clip's declared end and [autoExtend] is on, the clip
  /// grows to fit — journaled with the add so one undo restores both.
  void addNote(MidiNote note) {
    final clamped = note.copyWith(
      pitch: _boundPitch(note.pitch),
      start: note.start < 0 ? 0 : note.start,
      duration: _floorDuration(note.duration),
    );
    _runNoteEdit(
      AddNoteCommand(clip, clamped, clipAddress: address),
      endBeat: clamped.start + clamped.duration,
    );
  }

  /// Set the clip's declared length — its [MidiClip.bars] and beats-per-bar — as
  /// one undoable step (issue #190). Both are floored to `1`; a no-op change
  /// pushes nothing onto the undo stack. Callers own any "notes fall outside"
  /// warning before shrinking; this applies the length unconditionally.
  void setLength({int? bars, int? beatsPerBar}) {
    final nextBars = math.max(1, bars ?? clip.bars);
    final nextBeatsPerBar = math.max(1, beatsPerBar ?? clip.beatsPerBar);
    if (nextBars == clip.bars && nextBeatsPerBar == clip.beatsPerBar) return;
    run(
      SetLengthCommand(
        clip,
        bars: nextBars,
        beatsPerBar: nextBeatsPerBar,
        clipAddress: address,
      ),
    );
  }

  void deleteSelection() {
    if (_selection.isEmpty) return;
    run(DeleteNotesCommand(clip, _selection, clipAddress: address));
  }

  /// Copies the selected notes to the [clipboard]. Without a selection it keeps what
  /// it had.
  void copySelection() {
    if (_selection.isEmpty) return;
    final indices = _selection.toList()..sort();
    clipboard.notes = [for (final i in indices) clip.notes[i]];
  }

  void cutSelection() {
    copySelection();
    deleteSelection();
  }

  /// Adds the notes on the [clipboard] and selects them, as one undo step. Returns
  /// the beat where a next paste would follow on, or `null` when there is nothing to
  /// paste.
  ///
  /// The first note comes at beat [at]. Without [at] the notes go where they were
  /// copied, or after that when this clip has them there already. The step from one
  /// paste to the next is a whole number of grid steps, so they stay as they were on
  /// the grid.
  double? paste({double? at}) {
    final notes = clipboard.notes;
    if (notes.isEmpty) return null;
    final start = notes.map((n) => n.start).reduce(math.min);
    final end = notes.map((n) => n.start + n.duration).reduce(math.max);
    final span = _roundUpToGrid(end - start);

    List<MidiNote> shifted(double beats) => [
      for (final n in notes) n.copyWith(start: math.max(0, n.start + beats)),
    ];
    var offset = at == null ? 0.0 : at - start;
    var pasted = shifted(offset);
    if (at == null) {
      final present = clip.notes.toSet();
      for (var step = 1; present.containsAll(pasted); step++) {
        offset = step * span;
        pasted = shifted(offset);
      }
    }
    _runNoteEdit(
      AddNotesCommand(clip, pasted, clipAddress: address),
      endBeat: end + offset,
    );
    return start + offset + span;
  }

  /// Moves the selection by whole semitones and/or beats, each note as in [moved].
  /// A pure no-op (everything clamped away) pushes nothing onto the undo stack.
  void moveSelection({int dPitch = 0, double dBeats = 0}) {
    if (dPitch == 0 && dBeats == 0) return;
    _edit((n) => moved(n, dPitch: dPitch, dBeats: dBeats));
  }

  /// [note] after a move. Its pitch stays within MIDI's, its start floors at 0.
  static MidiNote moved(MidiNote note, {int dPitch = 0, double dBeats = 0}) =>
      note.copyWith(
        pitch: _boundPitch(note.pitch + dPitch),
        start: math.max(0, note.start + dBeats),
      );

  /// Right-edge resize: changes duration, keeps start. Floors at one grid step
  /// (or [minDuration] when snapping is off).
  void resizeSelection(double dBeats) {
    if (dBeats == 0) return;
    _edit((n) => n.copyWith(duration: _floorDuration(n.duration + dBeats)));
  }

  /// Sets velocity for specific notes (velocity-lane click / paint), one
  /// undoable command for the whole gesture.
  void setVelocities(Map<int, double> velocities) {
    if (velocities.isEmpty) return;
    final before = <int, MidiNote>{};
    final after = <int, MidiNote>{};
    velocities.forEach((i, v) {
      final n = clip.notes[i];
      before[i] = n;
      after[i] = n.copyWith(velocity: v.clamp(0.0, 1.0));
    });
    // A velocity edit never moves a note in time, so it must not auto-extend —
    // otherwise re-touching a note already parked past the end would re-grow the
    // clip after a deliberate shrink.
    _commit(before, after, grow: false);
  }

  // ── Internals ──────────────────────────────────────────────────────────

  /// Applies [transform] to every selected note, building one [EditNotesCommand].
  void _edit(MidiNote Function(MidiNote) transform) {
    if (_selection.isEmpty) return;
    final before = <int, MidiNote>{};
    final after = <int, MidiNote>{};
    for (final i in _selection) {
      final n = clip.notes[i];
      before[i] = n;
      after[i] = transform(n);
    }
    _commit(before, after);
  }

  void _commit(
    Map<int, MidiNote> before,
    Map<int, MidiNote> after, {
    bool grow = true,
  }) {
    if (_mapEquals(before, after)) return;
    final command = EditNotesCommand(
      clip,
      before: before,
      after: after,
      clipAddress: address,
    );
    if (!grow) {
      run(command);
      return;
    }
    final maxEnd = after.values.fold<double>(
      0,
      (m, n) => math.max(m, n.start + n.duration),
    );
    _runNoteEdit(command, endBeat: maxEnd);
  }

  /// Run [command], first bundling in a length grow when [autoExtend] is on and
  /// the edit's furthest note end ([endBeat]) overruns the clip — journaled as
  /// one [CompositeClipCommand] so a single undo restores note and length both.
  void _runNoteEdit(ClipEditCommand command, {required double endBeat}) {
    if (autoExtend) {
      final grownBars = _barsToFit(endBeat);
      if (grownBars > clip.bars) {
        run(
          CompositeClipCommand(clip, [
            SetLengthCommand(
              clip,
              bars: grownBars,
              beatsPerBar: clip.beatsPerBar,
              clipAddress: address,
            ),
            command,
          ], clipAddress: address),
        );
        return;
      }
    }
    run(command);
  }

  /// The bar count needed to contain a note ending at [endBeat] (rounded up to a
  /// whole bar), never below the clip's current [MidiClip.bars].
  int _barsToFit(double endBeat) {
    final beatsPerBar = clip.beatsPerBar;
    if (beatsPerBar <= 0) return clip.bars;
    final needed = (endBeat / beatsPerBar - _epsilon).ceil();
    return needed > clip.bars ? needed : clip.bars;
  }

  /// Slack so a note landing exactly on the clip's end doesn't spuriously grow.
  static const double _epsilon = 1e-9;

  /// Selects the notes at [indices] and notifies: for a subclass, after the notes
  /// changed.
  @protected
  void notesChanged(Set<int> indices) {
    _selection = indices;
    _bump();
  }

  void _bump() {
    _revision++;
    notifyListeners();
  }

  static double _boundPitch(double pitch) =>
      pitch.clamp(0, MidiPitch.max).toDouble();
  double _roundUpToGrid(double beats) => gridDivision > 0
      ? math.max(1, (beats / gridDivision - _epsilon).ceil()) * gridDivision
      : math.max(minDuration, beats);

  double _floorDuration(double v) => v < durationFloor ? durationFloor : v;

  bool _mapEquals(Map<int, MidiNote> a, Map<int, MidiNote> b) {
    for (final k in a.keys) {
      if (a[k] != b[k]) return false;
    }
    return true;
  }
}
