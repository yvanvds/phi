import '../project/entity_address.dart';
import '../project/undo_scope.dart';
import 'edit/clip_edit_command.dart';
import 'midi_clip.dart';
import 'note_editor.dart';

/// Authoring controller for a single live [MidiClip], with an undo stack of its
/// own.
///
/// Since issue #119 the undo/redo stack is a shared [UndoScope] — the MIDI
/// surface's scope in the *undo-follows-focus* router (design §6). The editor
/// listens to that scope, so an undo triggered directly (`undo()`) or routed
/// through the shell's Ctrl+Z both land here: on every scope change it updates
/// the selection (redo reselects what the command touched; undo clears it) and
/// repaints. Expose the scope via [undoScope] for the shell to register.
class ClipEditor extends NoteEditor {
  ClipEditor(
    this.clip, {
    super.gridDivision,
    super.autoExtend,
    super.minPitch,
    super.maxPitch,
    String undoScopeId = 'midi',
    EntityAddress? clipAddress,
  }) : address = clipAddress,
       _scope = UndoScope(id: undoScopeId, label: 'MIDI editor') {
    _scope.addListener(_onScopeChanged);
  }

  @override
  final MidiClip clip;

  @override
  final EntityAddress? address;

  final UndoScope _scope;

  /// This editor's undo/redo stack, exposed so the shell can register it as the
  /// MIDI surface's scope in the undo-follows-focus router (#119).
  UndoScope get undoScope => _scope;

  bool get canUndo => _scope.canUndo;
  bool get canRedo => _scope.canRedo;

  /// Drops the undo/redo history and clears the selection, then notifies.
  ///
  /// Called after the underlying [clip] is rewritten out from under the editor
  /// (e.g. a file import via [MidiClip.replaceWith]): the old commands index
  /// into note positions that no longer exist, so they can't be replayed. The
  /// scope's notification clears the selection and repaints.
  void reset() => _scope.clear();

  void undo() => _scope.undo();

  void redo() => _scope.redo();

  @override
  void run(ClipEditCommand command) => _scope.run(command);

  /// Mirrors the scope's state into the selection and repaints. A forward
  /// apply (`run`/`redo`) reselects the notes the command touched; an undo or a
  /// [reset] clears the selection.
  void _onScopeChanged() {
    final command = _scope.lastCommand;
    notesChanged(
      _scope.lastEvent == UndoEvent.applied && command is ClipEditCommand
          ? command.affectedIndices
          : const {},
    );
  }

  @override
  void dispose() {
    _scope.removeListener(_onScopeChanged);
    _scope.dispose();
    super.dispose();
  }
}
