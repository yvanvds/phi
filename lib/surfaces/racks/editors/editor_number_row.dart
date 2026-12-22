import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_type.dart';

/// A labelled number field — the discrete counterpart to [EditorSliderRow] for
/// whole-number params (voice count, patch index, sample key ranges, FM operator
/// values). With `double` as [T] it takes decimals.
///
/// A discrete edit, so it commits **immediately** on each parse-valid change
/// (there is no gesture to coalesce): the moment the text parses as a [T] it is
/// clamped to `[min, max]` and, if it moved, handed to [onCommit] as one
/// journaled edit. Non-numeric or empty text is simply not applied. The row owns
/// its [TextEditingController] and re-seeds it when [value] changes underneath it
/// (an undo, a kind switch).
class EditorNumberRow<T extends num> extends StatefulWidget {
  const EditorNumberRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onCommit,
    super.key,
  });

  final String label;
  final T value;
  final T min;
  final T max;
  final ValueChanged<T> onCommit;

  @override
  State<EditorNumberRow<T>> createState() => _EditorNumberRowState<T>();
}

class _EditorNumberRowState<T extends num> extends State<EditorNumberRow<T>> {
  late final TextEditingController _controller = TextEditingController(
    text: _format(widget.value),
  );

  /// `2.0` reads as `2`.
  static String _format(num value) =>
      value == value.roundToDouble() ? '${value.toInt()}' : '$value';

  static T? _parse<T extends num>(String text) {
    final value = T == int ? int.tryParse(text) : double.tryParse(text);
    return value != null && value.isFinite ? value as T : null;
  }

  @override
  void didUpdateWidget(EditorNumberRow<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Re-seed when the committed value changed from outside this field (undo,
    // selection swap) and the field isn't mid-edit of that same value.
    if (widget.value != oldWidget.value &&
        _parse<T>(_controller.text) != widget.value) {
      _controller.text = _format(widget.value);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    final parsed = _parse<T>(text);
    if (parsed == null) return;
    final clamped = parsed.clamp(widget.min, widget.max) as T;
    if (clamped == widget.value) return;
    widget.onCommit(clamped);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              widget.label,
              overflow: TextOverflow.ellipsis,
              style: PhiType.monoS().copyWith(color: PhiColors.fg1),
            ),
          ),
          SizedBox(
            width: 72,
            child: TextField(
              controller: _controller,
              onChanged: _onChanged,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.allow(
                  T == int ? RegExp('[0-9-]') : RegExp('[0-9.-]'),
                ),
              ],
              textAlign: TextAlign.right,
              style: PhiType.monoS().copyWith(color: PhiColors.fg0),
              decoration: const InputDecoration(isDense: true),
            ),
          ),
        ],
      ),
    );
  }
}
