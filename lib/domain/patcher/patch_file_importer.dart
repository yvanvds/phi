/// Puts a file from anywhere on disk where a patch finds it by name: in the
/// patch's file folder (issue #654).
///
/// A patch names its files relative to one folder (`PatchFilePath`), so a file
/// dropped on an object from the desktop has to be in that folder before the
/// patch can name it, now and when the patch is opened again. The same
/// Real/Fake split as the project's asset importer: [FilePatchFileImporter]
/// copies through `dart:io`; a fake records the imports for tests.
abstract interface class PatchFileImporter {
  /// The name the patch can use for the file at [sourcePath]: relative to the
  /// folder and `/`-separated, with no white space in it.
  ///
  /// A file already in the folder is named by its path from there; any other
  /// is copied in first, reusing a copy with the same bytes. Throws a
  /// `FileSystemException` when the file cannot be read or copied.
  Future<String> import(String sourcePath);
}
