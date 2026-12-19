/// The boundary of the track's own time domain a launch waits for (design
/// `docs/design/tracks.md` §6). Saved by [name].
enum LaunchQuantisation {
  /// The domain's next bar. The default.
  bar,

  /// The domain's next beat.
  beat,

  /// No boundary: launch at once.
  none,
}
