import 'dart:io';

import 'package:path/path.dart' as p;

import 'patch_file_importer.dart';
import 'patch_file_path.dart';

/// The production [PatchFileImporter]: puts a file from anywhere on disk in
/// the patch's file [folder] through `dart:io` (issue #654; `dart:io` is fine
/// in this non-Flutter layer, as for the project's asset importer).
///
/// [import] answers the name the patch can use for the file, relative to
/// [folder] and `/`-separated, as [PatchFilePath.resolve] takes it back:
///
/// - a file already inside [folder] keeps its place, and is named by its path
///   from there (`takes/one.wav`);
/// - any other file is copied to the top of [folder] first, under its own
///   name, or the next free `stem-N.ext` when a different file has that name.
///   A file there with the same bytes is used as it is.
///
/// A name goes into a message, which a space would split, so a file whose name
/// has white space in it is always copied, under its name with each run of
/// white space made an `_`.
class FilePatchFileImporter implements PatchFileImporter {
  /// Binds the importer to the patch file [folder].
  FilePatchFileImporter(this.folder);

  /// The folder the patch's files live in.
  final String folder;

  @override
  Future<String> import(String sourcePath) async {
    final root = p.normalize(p.absolute(folder));
    final source = p.normalize(p.absolute(sourcePath));
    if (p.isWithin(root, source)) {
      final name = p.split(p.relative(source, from: root)).join('/');
      if (!_white.hasMatch(name) &&
          PatchFilePath.resolve(root, name) != null &&
          await File(source).exists()) {
        return name;
      }
    }
    return _copy(source, root);
  }

  Future<String> _copy(String source, String root) async {
    final file = File(source);
    final length = await file.length(); // throws when it cannot be read
    await Directory(root).create(recursive: true);
    final base = p.basename(source).replaceAll(_white, '_');
    final stem = p.basenameWithoutExtension(base);
    final ext = p.extension(base);
    var name = base;
    for (var attempt = 1; ; attempt++) {
      final target = File(p.join(root, name));
      if (!await target.exists()) {
        await file.copy(target.path);
        return name;
      }
      if (await _same(file, length, target)) return name;
      name = '$stem-$attempt$ext';
    }
  }

  static Future<bool> _same(File a, int length, File b) async {
    if (await b.length() != length) return false;
    if (p.equals(a.absolute.path, b.absolute.path)) return true;
    final x = await a.readAsBytes();
    final y = await b.readAsBytes();
    for (var i = 0; i < x.length; i++) {
      if (x[i] != y[i]) return false;
    }
    return true;
  }

  static final RegExp _white = RegExp(r'\s+');
}
