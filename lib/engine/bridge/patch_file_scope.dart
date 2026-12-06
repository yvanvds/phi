/// Which folder a patcher instance's files live in (issue #566): the folder a
/// relative name such as `write cues.txt` on a `.coll` resolves into.
///
/// Chosen per instance at `PatcherGateway.createInstance`.
enum PatchFileScope {
  /// A project patch: the open project's `files/` folder
  /// (`PatcherGateway.fileFolder`). With no saved project open the engine's
  /// own rules apply: a relative name resolves against the working directory,
  /// and a write must stay inside it.
  project,

  /// A tutorial: a scratch folder Phi keeps outside every project, so a
  /// read-only tutorial that writes a file never touches the open project.
  scratch,
}
