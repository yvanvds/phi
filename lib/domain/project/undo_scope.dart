import 'package:flutter/foundation.dart';

import 'commands/batch_command.dart';
import 'project_command.dart';
import 'registry_command.dart';

/// Whether the most recent [UndoScope] mutation applied a command forward
/// ([applied] — a `run` or `redo`) or applied its inverse ([reverted] — an
/// `undo`). A listener that mirrors per-command UI state (the MIDI editor
/// reselecting the notes an edit just touched) reads it after a notification.
enum UndoEvent { applied, reverted }

/// A single surface's undo/redo stack — the concrete "stack" behind
/// *undo follows focus* (design `docs/design/project-registry.md` §6).
///
/// Holds [ProjectCommand]s: [run] applies a fresh command and clears the redo
/// stack; [undo] applies the top command's inverse and moves it to the redo
/// stack; [redo] re-applies it.
///
/// **Journaling.** A scope with a [recordCommand] passes on everything that
/// happens to the project through it: the command on [run], [record] and
/// [redo], its inverse on [undo]. The journal stays one linear history although
/// undo is scoped per surface, and a surface never records a command of its
/// scope itself. Such a scope only takes [RegistryCommand]s, since only those
/// have an inverse to record. The clip editor and the patcher go without: after
/// an undo they publish their whole payload again.
///
/// **Gesture coalescing (a convention).** Continuous interactions — fader
/// drags, note drags — mutate transient widget state freely and call [run]
/// exactly once, on gesture end. The piano roll is the prototype: a drag
/// previews locally and commits a single command on release, so undo works in
/// human-sized steps and the journal never bloats. Typing in a field has no
/// clear end, so there every keystroke is a command and [amend] makes them one
/// step.
///
/// A [ChangeNotifier]: it notifies on every [run]/[undo]/[redo]/[clear] so the
/// owning surface can repaint and the [UndoScopes] router (or a menu) can
/// re-enable items. After a notification [lastCommand] and [lastEvent] describe
/// what just happened.
class UndoScope extends ChangeNotifier {
  UndoScope({required this.id, String? label, this.recordCommand})
    : label = label ?? id;

  /// Stable key the [UndoScopes] router registers and focuses this scope by —
  /// the owning surface's identity (the MIDI surface is `'midi'`, #119).
  final String id;

  /// Human-readable name for a menu or status line ("MIDI editor").
  final String label;

  /// Receives each command after it took effect, before the listeners hear of
  /// it — wired to `ProjectController.recordCommand`.
  final void Function(ProjectCommand command)? recordCommand;

  final List<ProjectCommand> _undo = [];
  final List<ProjectCommand> _redo = [];
  ProjectCommand? _lastCommand;
  UndoEvent? _lastEvent;

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// The command touched by the most recent mutation, or `null` after [clear].
  ProjectCommand? get lastCommand => _lastCommand;

  /// Whether the most recent mutation applied or reverted [lastCommand], or
  /// `null` after [clear].
  UndoEvent? get lastEvent => _lastEvent;

  /// Applies [command], pushing it onto the undo stack and dropping any
  /// redoable history — a fresh edit forks the timeline.
  void run(ProjectCommand command) {
    _checkRecordable(command);
    command.apply();
    _undo.add(command);
    _redo.clear();
    recordCommand?.call(command);
    _emit(command, UndoEvent.applied);
  }

  /// Pushes [command], whose effect is **already** in place, onto the undo
  /// stack, and drops any redoable history like [run]. For an edit that can
  /// only be known to succeed by doing it: the patcher wires a cable first and
  /// journals it only if the engine kept it (issue #484), so a refused drop
  /// leaves no empty step behind.
  void record(ProjectCommand command) {
    _checkRecordable(command);
    _undo.add(command);
    _redo.clear();
    recordCommand?.call(command);
    _emit(command, UndoEvent.applied);
  }

  /// Applies [command] as part of the step on top of the undo stack, so one
  /// [undo] reverts both. It is recorded like a [run]. Throws a [StateError]
  /// when the top is not a [RegistryCommand].
  void amend(RegistryCommand command) {
    final top = _undo.lastOrNull;
    if (top is! RegistryCommand) {
      throw StateError('There is no step to amend.');
    }
    command.apply();
    final merged = BatchCommand(top.label, [
      if (top is BatchCommand) ...top.parts else top,
      command,
    ]);
    _undo.last = merged;
    _redo.clear();
    recordCommand?.call(command);
    _emit(merged, UndoEvent.applied);
  }

  /// Reverts the top command (applying its inverse) and moves it to the redo
  /// stack. A no-op — with no notification — when [canUndo] is false.
  void undo() {
    if (_undo.isEmpty) return;
    final command = _undo.removeLast();
    if (command is RegistryCommand) {
      final inverse = command.revert();
      _redo.add(command);
      recordCommand?.call(inverse);
    } else {
      command.revert();
      _redo.add(command);
    }
    _emit(command, UndoEvent.reverted);
  }

  /// Re-applies the last undone command. A no-op — with no notification — when
  /// [canRedo] is false.
  void redo() {
    if (_redo.isEmpty) return;
    final command = _redo.removeLast();
    command.apply();
    _undo.add(command);
    recordCommand?.call(command);
    _emit(command, UndoEvent.applied);
  }

  /// Drops all history. Used when the underlying state is rebuilt out from
  /// under the stack (e.g. a clip replaced by a file import) so the captured
  /// commands — which index into state that no longer exists — can't be
  /// replayed.
  void clear() {
    _undo.clear();
    _redo.clear();
    _lastCommand = null;
    _lastEvent = null;
    notifyListeners();
  }

  void _checkRecordable(ProjectCommand command) {
    if (recordCommand == null || command is RegistryCommand) return;
    throw ArgumentError.value(
      command,
      'command',
      'has no inverse to record; a scope with recordCommand needs a '
          'RegistryCommand',
    );
  }

  void _emit(ProjectCommand command, UndoEvent event) {
    _lastCommand = command;
    _lastEvent = event;
    notifyListeners();
  }
}
