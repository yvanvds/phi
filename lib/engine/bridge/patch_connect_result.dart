/// What became of a cable: the engine's answer to [PatcherGateway.connect],
/// and the patcher's own prediction of it while a cable is being dragged
/// (`PatcherController.checkConnect`, issue #666).
///
/// Mirrors yse's `PatcherConnectResult`, with the reasons no host can act on
/// folded into [failed], and [incompatible] added: the engine wires a message
/// outlet to any inlet, and Phi refuses a pair the inlet would ignore.
enum PatchConnectResult {
  /// The cable is drawn.
  ok,

  /// The same cable is already there.
  duplicate,

  /// The inlet does not take what the outlet sends. Phi's own rule, never the
  /// engine's answer.
  incompatible,

  /// A `~tapin`'s link into anything but a `~tapout`'s left inlet.
  linkTarget,

  /// The `~tapout` already reads another `~tapin`: it has one delay line.
  linkOccupied,

  /// The signal cable would close a loop that no delay line breaks.
  signalLoop,

  /// The cable would cross a `~poly`'s boundary.
  polyBoundary,

  /// The signal cable would cross a `~pfft`'s boundary.
  pfftBoundary,

  /// There is no such inlet or outlet, or no object behind that pin of a
  /// subpatch.
  invalidPin,

  /// The engine could not make the cable for any other reason; its log says
  /// which.
  failed;

  /// Whether the engine holds the cable: it was just made, or it was already
  /// there.
  bool get isWired => this == ok || this == duplicate;
}
