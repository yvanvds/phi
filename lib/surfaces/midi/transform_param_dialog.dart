import 'package:material_ui/material_ui.dart';

import '../../design/tokens/phi_colors.dart';
import '../../design/tokens/phi_type.dart';
import '../../domain/midi/midi_transform.dart';
import '../../domain/midi/midi_transform_chain.dart';
import 'transform_param_editor.dart';

/// The modal around a [TransformParamEditor] for one chip of a [chain].
///
/// Every edit is written back at once with [MidiTransformChain.replaceAt], so
/// the roll ghost and playback follow each keystroke. The only button closes the
/// dialog.
class TransformParamDialog extends StatelessWidget {
  const TransformParamDialog({
    required this.chain,
    required this.index,
    super.key,
  });

  final MidiTransformChain chain;

  /// Position of the edited transform in [chain]. Stable while the dialog is
  /// open: the chain only changes through this same modal UI path.
  final int index;

  void _replace(MidiTransform next) {
    if (index < chain.transforms.length) chain.replaceAt(index, next);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: PhiColors.bg1,
    title: Text(
      'edit parameters',
      style: PhiType.caption().copyWith(color: PhiColors.fg1),
    ),
    content: SizedBox(
      width: 320,
      child: SingleChildScrollView(
        child: TransformParamEditor(
          transform: chain.transforms[index],
          onChanged: _replace,
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('done'),
      ),
    ],
  );
}
