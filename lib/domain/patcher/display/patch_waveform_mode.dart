/// What a mouse gesture on a `~waveform` does (its `setmode`, issue #571).
enum PatchWaveformMode {
  /// Nothing: display only.
  none,

  /// The selection runs from the click to the mouse.
  select,

  /// The selection edge nearer the click follows the mouse.
  loop,

  /// Dragging scrolls and zooms the display.
  move,

  /// Dragging draws into the buffer's samples.
  draw,
}
