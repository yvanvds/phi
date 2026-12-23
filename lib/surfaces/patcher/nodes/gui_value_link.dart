import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';

/// Keeps one live GUI body in step with the engine's display value for its
/// object (issue #357).
///
/// A body that shows a `guiValue` also holds its own copy of it — a fader
/// position, a toggle's on/off, the text in a number field — because the value
/// has to react to the user's gesture before the engine has been asked about
/// it. That copy is what goes stale when a *cable* drives the object: the
/// native side moves and nothing on the Dart side hears.
///
/// This is the ear. The body constructs one in `initState` and [dispose]s it;
/// it listens to [PatchNode.guiReadings] and calls `onInbound` with the
/// engine's fresh value each time — the wake-up
/// `PatcherController.refreshGuiValues` raises, and only that. The node itself
/// notifies when it is dragged, re-shaped, or has its params applied; no body
/// re-reads the engine over a move.
///
/// The callback is a *report*, not a command: a body mid-gesture (a thumb under
/// the pointer, a number field being typed into) is free to drop the value it
/// is handed rather than let the poll yank the control out of the user's hand.
class GuiValueLink {
  GuiValueLink({
    required this._node,
    required this._controller,
    required this._onInbound,
  }) {
    _node.guiReadings.addListener(_onReading);
  }

  PatchNode _node;
  final PatcherController _controller;
  final void Function(String value) _onInbound;

  /// The engine's current display value for the bound node — what a body seeds
  /// from and what it snaps back to when an edit is abandoned. It is the read
  /// that woke the body, not a fresh one (issue #514), so a destructive read (a
  /// momentary press) reaches the body intact; a body re-reads after its own
  /// write simply by asking again.
  String get value => _controller.guiValueOf(_node.id);

  /// Follow the body's widget onto a different [node].
  ///
  /// The canvas builds node views positionally, so a deletion can hand a body's
  /// State a *different* node; without this the link would keep listening to
  /// the old one and leak a subscription onto it. Re-binding reports the new
  /// object's value straight away, since it is a wholly new thing to display.
  void rebind(PatchNode node) {
    if (identical(node, _node)) return;
    _node.guiReadings.removeListener(_onReading);
    _node = node;
    _node.guiReadings.addListener(_onReading);
    _onInbound(value);
  }

  void dispose() => _node.guiReadings.removeListener(_onReading);

  void _onReading() => _onInbound(value);
}
