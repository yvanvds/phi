import 'live_code_library.dart';

/// For an engine without Python.
class NoOpLiveCodeLibrary implements LiveCodeLibrary {
  const NoOpLiveCodeLibrary();

  @override
  void load() {}
}
