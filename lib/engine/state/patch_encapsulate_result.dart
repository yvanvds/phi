/// Whether the selection can move into a new subpatch box, or why not
/// (`PatcherController.checkEncapsulate`, issue #673).
enum PatchEncapsulateResult {
  /// It can.
  ok,

  /// Nothing is selected, or not all of it is in one window.
  noSelection,

  /// An inlet or outlet object is selected: it is a pin of the window it sits
  /// in, and moving it would take that pin off the box around it.
  boundaryObject,

  /// A `~tapin` is selected without its `~tapout`, or the other way round. The
  /// engine takes the link between them only straight into the `~tapout`, so no
  /// pin of the new box could carry it.
  cutsLink,
}
