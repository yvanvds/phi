/// Something that does work on every frame while it is busy, driven by the
/// ticker of a `PlaybackStage`.
abstract interface class FrameClient {
  /// Whether [onFrame] has anything to do now. When this turns true, call
  /// `PlaybackStage.updateTicker`.
  bool get needsFrames;

  void onFrame();
}
