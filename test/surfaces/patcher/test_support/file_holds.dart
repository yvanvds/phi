import 'dart:io';

/// Whether [file] exists and its contents satisfy [done] — the condition to
/// wait on after a patch writes a file (`write cues.txt` on a `.coll`).
///
/// The engine runs a write as a job on its file thread: it creates the file,
/// truncating it, and only then writes the bytes. So a file that exists may
/// still be empty, and a test that reads it as soon as it appears races that
/// job (#610: an empty `cues.txt` on Windows). Nothing in the patch reports a
/// finished write either (Max has no outlet for it, and neither has libYSE), so
/// wait until the contents are there. A read the OS refuses while the engine
/// still has the file open counts as not yet.
bool fileHolds(File file, bool Function(String text) done) {
  try {
    return file.existsSync() && done(file.readAsStringSync());
  } on FileSystemException {
    return false;
  }
}
