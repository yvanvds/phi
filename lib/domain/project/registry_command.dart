import 'project_command.dart';

/// A [ProjectCommand] on the registry. Unlike the other commands it can be
/// undone in the journal too, because [revert] returns the inverse as a command
/// of its own (`docs/design/project-registry.md` §6).
abstract interface class RegistryCommand implements ProjectCommand {
  /// Undoes [apply], and returns the command that did so, already applied.
  ///
  /// What to put back can depend on what else changed since [apply], so the
  /// inverse only exists once the undo has happened. It holds everything it
  /// needs, so it replays from the journal onto a project that was saved after
  /// this command. An `UndoScope` with a `recordCommand` records it.
  ///
  /// Its [entitiesTouched] are empty when there was nothing to undo.
  @override
  RegistryCommand revert();
}
