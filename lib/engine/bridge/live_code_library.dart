/// Puts the `phi` library into the engine's Python interpreter.
abstract interface class LiveCodeLibrary {
  /// The audio session has just started, so its interpreter is new and empty:
  /// load the library into it. Whatever is evaluated after this call runs with
  /// the library there.
  void load();
}
