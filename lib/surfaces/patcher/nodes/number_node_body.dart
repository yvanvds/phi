import 'package:flutter/widgets.dart';

import '../../../design/widgets/patcher/patch_number_box.dart';
import '../../../domain/patcher/patch_node.dart';
import '../../../engine/state/patcher_controller.dart';
import 'gui_value_link.dart';
import 'number_entry_field.dart';

/// Body for the `.i` (int) and `.f` (float) number nodes — an editable readout
/// that pushes its value into the object's hot inlet via
/// [PatcherController.setControlValue] (`sendFloat`) on submit, then displays
/// the value the native side reports back through `guiValue` (design
/// `docs/design/patcher.md` §7).
///
/// The display is the engine's `guiValue`, re-read after each push, so a number
/// box shows the authoritative value rather than a Dart-side echo — the same
/// value a cable into its inlet would set. A [GuiValueLink] keeps it that way
/// between pushes too: a value arriving over a cable re-renders the box on its
/// own (issue #357), which is the whole point of a number box downstream of
/// anything.
///
/// Typing (issue #353) and the drag scrub (issue #359) are the
/// [NumberEntryField]'s, which a `~number` in output mode shares (issue #578).
///
/// Since issue #381 the node **is** the readout: no `NUMBER · F` header, no
/// frame, no padding around it — a [PatchNumberBox] fills the node's rectangle,
/// and its cut top-right corner is what tells a number box from a message box
/// now that no caption does. The whole box scrubs, padding included.
class NumberNodeBody extends StatefulWidget {
  const NumberNodeBody({
    required this.node,
    required this.controller,
    this.integer = false,
    super.key,
  });

  final PatchNode node;
  final PatcherController controller;

  /// `.i` rounds to a whole number; `.f` keeps the fractional value.
  final bool integer;

  @override
  State<NumberNodeBody> createState() => _NumberNodeBodyState();
}

class _NumberNodeBodyState extends State<NumberNodeBody> {
  late final GuiValueLink _gui;

  @override
  void initState() {
    super.initState();
    // The engine reported a new value: rebuild, and the field follows it
    // unless it is being typed into or scrubbed.
    _gui = GuiValueLink(
      node: widget.node,
      controller: widget.controller,
      onInbound: (_) => setState(() {}),
    );
  }

  @override
  void didUpdateWidget(NumberNodeBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    _gui.rebind(widget.node);
  }

  @override
  void dispose() {
    _gui.dispose();
    super.dispose();
  }

  /// How the live `guiValue` reads in the field, `0` before any value has been
  /// set. An unparseable value passes through untouched rather than being
  /// turned into a number it isn't.
  String _text() {
    final gui = _gui.value;
    final d = double.tryParse(gui);
    if (d == null) return gui.isEmpty ? '0' : gui;
    return widget.integer
        ? '${d.round()}'
        : (d == d.roundToDouble() ? '${d.toInt()}' : '$d');
  }

  /// The engine's current value for this object, as a number.
  double _value() => double.tryParse(_gui.value) ?? 0;

  void _send(double value) =>
      widget.controller.setControlValue(widget.node.id, inlet: 0, value: value);

  @override
  Widget build(BuildContext context) {
    return NumberEntryField(
      text: _text,
      value: _value,
      onValue: _send,
      integer: widget.integer,
      frame: (field) => PatchNumberBox(child: field),
    );
  }
}
