/// What dropping a dragged slot does (design `docs/design/tracks.md` §5).
enum SlotGesture {
  /// The slot itself goes there.
  move,

  /// An independent copy: a new clip.
  copy,

  /// A new slot on the same clip.
  ghost,
}
