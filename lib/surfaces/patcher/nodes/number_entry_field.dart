import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_type.dart';

/// The editable readout a number body is built on: type a number and press
/// **Enter**, or **drag** it up and down — the `.i` / `.f` number box
/// (`NumberNodeBody`) and a `~number` in output mode (`SignalNumberNodeBody`,
/// issue #578) take a number the same way, so they share this.
///
/// The field holds no value of its own. [text] and [value] read the engine's
/// value now, and [onValue] sends a new one; after a send the field reads
/// again, so it shows what the object made of it (a clamp, a rounding) rather
/// than a Dart-side echo. When the body around it rebuilds — the GUI poll
/// brought a new value — the field follows, unless someone is typing in it or
/// scrubbing it: dropping the poll's value into a half-typed edit, or pulling
/// the number out from under the pointer, is the one thing a refresh must
/// never do (issue #357).
///
/// Editing follows Max (issue #353): clicking the readout takes focus and
/// selects the whole value, so typing replaces it; **Enter** commits and sends;
/// moving focus away commits whatever was typed; **Escape** throws the edit
/// away and snaps back to the engine's value. The canvas leaves both the press
/// and the keys alone while this field holds focus, so Backspace edits text
/// here instead of deleting the selected nodes.
///
/// **Dragging** the readout up and down scrubs the value, Max-style (issue
/// #359) — the fast way to find a number, where typing is the exact one. Held
/// **Shift** scrubs finer. The two live side by side because the scrub is read
/// from a raw [Listener] rather than a recogniser: a press that never travels
/// past [_NumberEntryFieldState._scrubSlop] is left entirely to the field
/// underneath, so it still takes the caret and selects its value, while one
/// that does travel has already lost the field's own tap and belongs to the
/// scrub. Putting a drag recogniser here instead would have had to out-race the
/// [TextField]'s, which sits deeper and would win — the same arena problem
/// issue #352 took off the canvas.
///
/// [frame] draws around the field *inside* the scrub's [Listener], so a body
/// whose whole box is the readout (`.f`) scrubs from its padding too.
class NumberEntryField extends StatefulWidget {
  const NumberEntryField({
    required this.text,
    required this.value,
    required this.onValue,
    this.integer = false,
    this.frame,
    super.key,
  });

  /// The engine's value now, as the field prints it.
  final String Function() text;

  /// The engine's value now, as a number — where a scrub starts from.
  final double Function() value;

  /// Send [value] to the object. An [integer] field hands over whole numbers.
  final ValueChanged<double> onValue;

  /// Round to whole numbers, and scrub in whole steps (tenths when fine).
  final bool integer;

  /// Draws around the field, inside the scrub's hit area.
  final Widget Function(Widget field)? frame;

  @override
  State<NumberEntryField> createState() => _NumberEntryFieldState();
}

class _NumberEntryFieldState extends State<NumberEntryField> {
  late final TextEditingController _text;
  final FocusNode _focus = FocusNode(debugLabel: 'number-entry-field');

  /// Whether the user has typed since the last commit. Focus-loss commits only
  /// a dirty field, so merely clicking through a number box never re-sends its
  /// own value back into the graph.
  bool _dirty = false;

  // ─── scrub state (issue #359) ──────────────────────────────────────────

  /// How far the pointer must travel vertically before a press becomes a scrub
  /// rather than a click. Wide enough that a click with a shaky hand still
  /// lands the caret, tight enough that the scrub feels immediate.
  static const double _scrubSlop = 4;

  /// Value units per pixel of drag. A float box sweeps whole units and refines
  /// to hundredths; an int box steps one per pixel and, held fine, one per ten.
  static const double _coarseStep = 1;
  static const double _fineFloatStep = 0.01;
  static const double _fineIntStep = 0.1;

  /// Whether a press is in flight over the readout at all (armed on down,
  /// dropped on up/cancel) — the gate that keeps stray moves from scrubbing.
  bool _scrubArmed = false;

  /// True from the moment the press clears [_scrubSlop] until it is released:
  /// the window in which the value belongs to the pointer and not to the
  /// engine, mirroring the fader's `_held`.
  bool _scrubbing = false;

  /// Pointer y and value the *current* leg of the scrub is measured from.
  /// Re-anchored when the scrub starts and whenever Shift is pressed or
  /// released mid-drag, so changing gear never makes the value jump.
  double _scrubAnchorY = 0;
  double _scrubStart = 0;
  bool _scrubFine = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.text());
    _focus.addListener(_onFocusChange);
  }

  /// The body rebuilt: the engine may have reported a new value. A focused
  /// field is mid-edit and keeps what its owner typed, and one under a scrub
  /// belongs to the pointer; anything else follows, so a cable-driven number
  /// lands on the canvas without a click.
  @override
  void didUpdateWidget(NumberEntryField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_focus.hasFocus || _scrubbing) return;
    if (_text.text == widget.text()) return;
    _showLiveValue();
  }

  @override
  void dispose() {
    // Detach first: disposing a focused node unfocuses it, and the listener
    // would otherwise commit into a half-torn-down widget.
    _focus.removeListener(_onFocusChange);
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ─── scrub (issue #359) ────────────────────────────────────────────────

  /// Arm a possible scrub. Nothing is claimed yet: a press that never travels
  /// is the [TextField]'s to answer, and it will place the caret as ever.
  void _onScrubDown(PointerDownEvent event) {
    _scrubArmed = true;
    _scrubbing = false;
    _scrubAnchorY = event.position.dy;
    _scrubStart = widget.value();
  }

  /// Carry the value with the pointer. Up is more, matching every other
  /// vertical control in the app.
  void _onScrubMove(PointerMoveEvent event) {
    if (!_scrubArmed) return;
    final fine = HardwareKeyboard.instance.isShiftPressed;
    if (!_scrubbing) {
      if ((event.position.dy - _scrubAnchorY).abs() < _scrubSlop) return;
      _scrubbing = true;
      // Drop any half-typed edit *before* releasing the field, so leaving it
      // does not send a value the scrub is about to overwrite anyway.
      _dirty = false;
      _focus.unfocus();
      _reanchor(event.position.dy, fine);
    } else if (fine != _scrubFine) {
      // Changing gear mid-drag re-anchors rather than rescaling the whole
      // distance travelled so far — otherwise pressing Shift would fling the
      // value somewhere nobody asked for.
      _reanchor(event.position.dy, fine);
    }
    final travelled = event.position.dy - _scrubAnchorY;
    // The move that *starts* the scrub has travelled nothing since re-anchoring,
    // and a purely horizontal one never will: neither is a new value, and
    // sending one would fire a redundant `sendFloat` into the graph.
    if (travelled == 0) return;
    final perPixel = fine
        ? (widget.integer ? _fineIntStep : _fineFloatStep)
        : _coarseStep;
    _send(_scrubStart - travelled * perPixel);
  }

  /// Measure the scrub from here. Unlike the canvas's node drag — which
  /// deliberately *carries* its slop distance so the node never lags the
  /// pointer — the scrub re-anchors, because spending the slop as value would
  /// make the number jump the moment it started moving.
  void _reanchor(double y, bool fine) {
    _scrubAnchorY = y;
    _scrubStart = widget.value();
    _scrubFine = fine;
  }

  void _endScrub() {
    _scrubArmed = false;
    if (!_scrubbing) return;
    _scrubbing = false;
    // Re-read once on release, for the same reason the fader does: anything
    // that landed on the object while the pointer held it — a cable, a clamp
    // the object applied — would otherwise sit unreported until the next change.
    _showLiveValue();
  }

  // ─── typing (issue #353) ───────────────────────────────────────────────

  void _onFocusChange() {
    if (_focus.hasFocus) {
      _selectAll();
    } else if (_dirty) {
      _commit(_text.text);
    }
  }

  void _commit(String raw) {
    final d = double.tryParse(raw.trim());
    _dirty = false;
    if (d == null) {
      // Reject unparseable input: snap the field back to the live value.
      _showLiveValue();
      return;
    }
    _send(d);
  }

  /// Send one value and show what the engine makes of it.
  void _send(double raw) {
    widget.onValue(widget.integer ? raw.roundToDouble() : raw);
    _showLiveValue();
  }

  /// Drop the edit and snap back to the engine's value, then hand the keyboard
  /// back so the canvas' own shortcuts work again.
  void _revert() {
    _dirty = false;
    _showLiveValue();
    _focus.unfocus();
  }

  /// Write the engine's value into the field. While the field still holds
  /// focus the value stays selected, so the next keystroke replaces it — the
  /// same state a fresh click leaves it in.
  void _showLiveValue() {
    final text = widget.text();
    _text.value = TextEditingValue(
      text: text,
      selection: _focus.hasFocus
          ? TextSelection(baseOffset: 0, extentOffset: text.length)
          : TextSelection.collapsed(offset: text.length),
    );
  }

  void _selectAll() => _text.selection = TextSelection(
    baseOffset: 0,
    extentOffset: _text.text.length,
  );

  @override
  Widget build(BuildContext context) {
    // Escape lives here rather than on the canvas: the canvas deliberately
    // ignores keys while a descendant holds focus (issue #353), and this
    // binding sits between the field and the canvas so it wins either way.
    final field = CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _revert},
      child: TextField(
        controller: _text,
        focusNode: _focus,
        onChanged: (_) => _dirty = true,
        onSubmitted: _commit,
        // The readout's primary affordance is the drag, and the [TextField]
        // sits deeper than any region a body could wrap it in — so the cursor
        // is set on the field itself or it never shows at all.
        mouseCursor: SystemMouseCursors.resizeUpDown,
        // Drag-to-select-text is given up so drag-to-scrub can exist. The two
        // are the same gesture over the same three characters, and the field's
        // own one wins by construction: selecting on drag reports
        // `SelectionChangedCause.drag`, which asks for the keyboard — so every
        // scrub would end with the box back in edit mode, deaf to the engine
        // until it was clicked away from. A click still focuses and still
        // selects the whole value (issue #353), which is the only selection a
        // three-digit readout needs.
        enableInteractiveSelection: false,
        keyboardType: const TextInputType.numberWithOptions(
          signed: true,
          decimal: true,
        ),
        decoration: const InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
        // Left, the way a Max number box reads — and the way the box's cut
        // right corner requires, since a right-aligned value would run into it.
        style: PhiType.monoS().copyWith(color: PhiColors.fg0),
        textAlign: TextAlign.left,
      ),
    );
    // A raw [Listener], not a recogniser: it observes the pointer instead of
    // competing for it, so the field below keeps every press the scrub does
    // not claim (issue #359).
    return Listener(
      onPointerDown: _onScrubDown,
      onPointerMove: _onScrubMove,
      onPointerUp: (_) => _endScrub(),
      onPointerCancel: (_) => _endScrub(),
      child: widget.frame?.call(field) ?? field,
    );
  }
}
