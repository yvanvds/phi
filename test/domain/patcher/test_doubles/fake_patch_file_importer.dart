import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:phi/domain/patcher/patch_file_importer.dart';

/// A [PatchFileImporter] that touches no disk (issue #654): it records every
/// import and names a file by its last part, as a copy to the top of [folder]
/// would, unless [names] says otherwise. A path in [failing] throws, as a file
/// that cannot be read does.
class FakePatchFileImporter implements PatchFileImporter {
  FakePatchFileImporter(this.folder);

  /// The patch file folder the importer was made for.
  final String folder;

  /// Every path imported, in order.
  final List<String> imported = [];

  /// The name to answer for a path, in place of its last part.
  final Map<String, String> names = {};

  /// The paths whose import throws.
  final Set<String> failing = {};

  @override
  Future<String> import(String sourcePath) async {
    imported.add(sourcePath);
    if (failing.contains(sourcePath)) {
      throw FileSystemException('cannot read', sourcePath);
    }
    return names[sourcePath] ?? p.basename(sourcePath);
  }
}
