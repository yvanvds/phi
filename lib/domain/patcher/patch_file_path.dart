import 'package:path/path.dart' as p;

import '../project/store/project_serializer.dart';

/// Where a file a patch names lives (issue #566).
///
/// A patch is data that may come from anywhere, so the file names in it —
/// `write cues.txt` on a `.coll`, `read lines.txt` on a `.textfile`, a
/// `~buffer`'s sound file — are never passed to the file system as they are.
/// Each one is mapped into a single folder: the open project's
/// [ProjectSerializer.filesDir] folder ([folderIn]) for a project patch, a
/// scratch folder for a tutorial. [resolve] does the mapping and refuses a name
/// that would leave that folder.
///
/// Pure path logic, no I/O: the bridge's resolver calls it for every request.
abstract final class PatchFilePath {
  /// The folder a project's patches read and write in: `files/` inside the
  /// project's `.phi` folder [projectDirectory].
  static String folderIn(String projectDirectory) =>
      p.join(projectDirectory, ProjectSerializer.filesDir);

  /// The path in [folder] that the patch file [name] stands for, or `null` when
  /// [name] is refused.
  ///
  /// [name] must be relative and stay inside [folder]: an empty name, an
  /// absolute one (`/tmp/x`, `\x`, `C:\x`, `C:x`, `\\server\share\x`) and one
  /// with a `..` segment are refused. Both `/` and `\` separate folders, on
  /// every platform, so a patch saved on one system finds its files on
  /// another: `takes/one.txt` and `takes\one.txt` are the same file. `.`
  /// segments and repeated separators are dropped.
  static String? resolve(String folder, String name) {
    final segments = name.replaceAll(r'\', '/').split('/');
    if (segments.first.isEmpty) return null; // empty, or rooted at a separator
    if (_drive.hasMatch(segments.first)) return null;
    if (segments.contains('..')) return null;
    final parts = [
      for (final s in segments)
        if (s.isNotEmpty && s != '.') s,
    ];
    if (parts.isEmpty) return null;
    return p.joinAll([folder, ...parts]);
  }

  /// A Windows drive prefix (`C:`), with or without a path after it.
  static final RegExp _drive = RegExp(r'^[A-Za-z]:');
}
