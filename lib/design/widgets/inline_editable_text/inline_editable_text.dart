import 'package:material_ui/material_ui.dart';

import '../../tokens/phi_colors.dart';

/// Text that becomes a TextField when tapped. Commits on Enter or on blur.
/// Used for inline scene-name editing in the top toolbar.
class InlineEditableText extends StatefulWidget {
  const InlineEditableText({
    required this.value,
    required this.onChanged,
    this.style,
    this.maxWidth = 240,
    this.overflow,
    this.editable = true,
    this.startsEditing = false,
    this.onEditingDone,
    this.onSubmitted,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;
  final TextStyle? style;
  final double maxWidth;

  /// How the *display* (not-editing) text handles running out of room. When
  /// non-null the label is kept to a single line and clipped/ellipsised
  /// accordingly — used where the label sits in a tight, bounded slot (a mix
  /// strip header). Defaults to null: the label wraps freely, as the toolbar
  /// scene name does.
  final TextOverflow? overflow;

  /// Whether a tap starts editing. An edit that is going on is not cut short.
  final bool editable;

  /// Whether it is being edited from the start, for a rename from a menu.
  final bool startsEditing;

  /// Called when an edit ends, after [onChanged].
  final VoidCallback? onEditingDone;

  /// Called after [onEditingDone] when Enter ended the edit, not a blur.
  final VoidCallback? onSubmitted;

  @override
  State<InlineEditableText> createState() => _InlineEditableTextState();
}

class _InlineEditableTextState extends State<InlineEditableText> {
  bool _editing = false;
  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.value);
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChange);
    if (widget.startsEditing) {
      _editing = true;
      _focusAll();
    }
  }

  @override
  void didUpdateWidget(InlineEditableText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing && oldWidget.value != widget.value) {
      _controller.text = widget.value;
    }
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus && _editing) {
      _commit();
    }
  }

  void _commit() {
    if (!_editing) return;
    setState(() => _editing = false);
    if (_controller.text != widget.value) {
      widget.onChanged(_controller.text);
    }
    widget.onEditingDone?.call();
  }

  void _submit() {
    if (!_editing) return;
    _commit();
    widget.onSubmitted?.call();
  }

  void _startEditing() {
    setState(() => _editing = true);
    _controller.text = widget.value;
    _focusAll();
  }

  void _focusAll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = widget.style;
    if (_editing) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: IntrinsicWidth(
          child: TextField(
            controller: _controller,
            focusNode: _focusNode,
            style: style,
            cursorColor: PhiColors.voice1,
            cursorWidth: 1,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(
              isDense: true,
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
      );
    }
    final text = Text(
      widget.value,
      style: style,
      overflow: widget.overflow,
      maxLines: widget.overflow == null ? null : 1,
      softWrap: widget.overflow == null,
    );
    if (!widget.editable) return text;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: GestureDetector(onTap: _startEditing, child: text),
    );
  }
}
