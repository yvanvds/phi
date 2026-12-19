/// What a port carries: audio-rate data, control-rate data, or a delay line.
///
/// Audio-rate ports correspond to YSE's `~`-prefixed object inlets/outlets
/// (DSP buffers). Control-rate ports carry typed messages (ints, floats,
/// strings, lists) at much lower rates. Cables can only connect ports of
/// the same kind — the patcher controller rejects mismatched connections.
enum PatchPortKind {
  /// DSP signal — drawn as a solid voiced cable.
  audio,

  /// Control messages — drawn as a dashed voiced cable.
  control,

  /// A `~tapin`'s hold on its delay line (issue #666) — drawn as a neutral
  /// double cable. It carries no samples, goes only into a `~tapout`'s left
  /// inlet, and a signal loop through it is legal feedback. Only an *outlet*
  /// is of this kind: the inlet it goes into takes a signal too, and is
  /// [audio].
  link,
}
