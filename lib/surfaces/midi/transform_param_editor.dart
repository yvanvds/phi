import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_type.dart';
import '../../domain/midi/midi_transform.dart';
import '../../domain/midi/transform_param.dart';
import 'param_editors/typed_param_editors.dart';

/// Edits the parameters of any [transform] (issues #71, #95): its dedicated
/// editor ([buildTypedParamEditor]), or else one text field per
/// [TransformParam], in the transform's declared order.
///
/// Edits apply **live**: the moment a field's text parses as its param's type it
/// is clamped to the declared bounds and passed to [onChanged]. Text that
/// doesn't parse (empty, a lone `-`) is simply not applied.
class TransformParamEditor extends StatelessWidget {
  const TransformParamEditor({
    required this.transform,
    required this.onChanged,
    super.key,
  });

  /// The transform to start from. A later change from outside is not followed:
  /// give the editor another key for that.
  final MidiTransform transform;

  /// Receives the edited transform on every valid edit.
  final ValueChanged<MidiTransform> onChanged;

  /// Whether [transform] has anything to edit.
  static bool canEdit(MidiTransform transform) =>
      transform.params.isNotEmpty ||
      buildTypedParamEditor(transform, (_) {}) != null;

  @override
  Widget build(BuildContext context) =>
      buildTypedParamEditor(transform, onChanged) ??
      _ScalarEditor(transform: transform, onChanged: onChanged);
}

/// One text field per scalar parameter.
class _ScalarEditor extends StatefulWidget {
  const _ScalarEditor({required this.transform, required this.onChanged});

  final MidiTransform transform;
  final ValueChanged<MidiTransform> onChanged;

  @override
  State<_ScalarEditor> createState() => _ScalarEditorState();
}

class _ScalarEditorState extends State<_ScalarEditor> {
  late MidiTransform _current = widget.transform;
  late final List<TextEditingController> _controllers = [
    for (final p in _current.params)
      TextEditingController(text: _initialText(p)),
  ];

  static String _initialText(TransformParam p) => switch (p) {
    IntParam() => '${p.value}',
    DoubleParam() => _formatDouble(p.value),
  };

  /// `2.0` renders as `2` — the field is for musicians, not printf.
  static String _formatDouble(double v) =>
      v == v.roundToDouble() ? '${v.toInt()}' : '$v';

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  /// Parses [text] against the *declared* param [p] (bounds, int vs double)
  /// and, when valid, reports the new transform. The name is read from [p] but
  /// the value written through [_current], which tracks the edits already
  /// applied this session.
  void _apply(TransformParam p, String text) {
    final num? value = switch (p) {
      IntParam() => _clamp(int.tryParse(text), p.min, p.max),
      DoubleParam() => _clamp(double.tryParse(text), p.min, p.max),
    };
    if (value == null) return;
    _current = _current.withParam(p.name, value);
    widget.onChanged(_current);
  }

  static num? _clamp(num? v, num? min, num? max) {
    if (v == null) return null;
    return v.clamp(min ?? v, max ?? v);
  }

  @override
  Widget build(BuildContext context) {
    final params = _current.params;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < params.length; i++)
          _ParamRow(
            param: params[i],
            controller: _controllers[i],
            onChanged: (text) => _apply(params[i], text),
          ),
      ],
    );
  }
}

/// One labelled field: param name on the left, its value field on the right.
class _ParamRow extends StatelessWidget {
  const _ParamRow({
    required this.param,
    required this.controller,
    required this.onChanged,
  });

  final TransformParam param;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              param.name,
              style: PhiType.monoS().copyWith(
                fontSize: 11,
                color: PhiColors.fg1,
              ),
            ),
          ),
          SizedBox(
            width: 90,
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              style: PhiType.monoS().copyWith(
                fontSize: 11,
                color: PhiColors.fg0,
              ),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}
