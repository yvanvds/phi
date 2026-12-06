/// What one of the engine's **display objects** (`~meter`, `~scope`,
/// `~spectroscope`, ...) shows at one moment, decoded from its GUI value in one
/// engine read (issue #571, yse 0.3.0's typed readers).
///
/// FFI-free: the bridge copies yse's value classes into these, so the
/// controller, the bodies and the fakes never see `package:yse`.
///
/// The GUI poll keeps the last state it read for each display node and wakes
/// the node only when [showsSameAs] says the new one differs — for a trace or a
/// frame that is a frame-number compare, so an analyser between frames costs no
/// repaint.
abstract class PatchDisplayState {
  const PatchDisplayState();

  /// Whether [other] shows what this one does, so a body drawn from [other]
  /// need not repaint for this one. A display that counts its frames answers
  /// from the count alone.
  bool showsSameAs(PatchDisplayState other);
}
