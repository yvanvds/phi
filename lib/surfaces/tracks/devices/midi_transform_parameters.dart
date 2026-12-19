import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/midi/midi_transform.dart';
import '../../../domain/midi/transforms/unbound_custom_transform.dart';
import '../../../domain/tracks/devices/midi_device_kind.dart';
import '../../../domain/tracks/devices/midi_transform_device.dart';
import '../../midi/transform_param_editor.dart';

/// The parameters of a MIDI effect. It follows changes from elsewhere, such as an
/// undo, but leaves the fields alone while the changes are its own.
///
/// A live-coded transform has none: its card says whether its script has run.
class MidiTransformParameters extends StatefulWidget {
  const MidiTransformParameters({
    required this.device,
    required this.onChanged,
    this.customTransforms,
    super.key,
  });

  final MidiTransformDevice device;
  final ValueChanged<MidiTransform> onChanged;
  final CustomTransformRegistry? customTransforms;

  @override
  State<MidiTransformParameters> createState() =>
      _MidiTransformParametersState();
}

class _MidiTransformParametersState extends State<MidiTransformParameters> {
  /// The device as the fields show it.
  late MidiTransformDevice _shown = widget.device;

  /// Goes up to start the editor over.
  int _generation = 0;

  @override
  void didUpdateWidget(MidiTransformParameters oldWidget) {
    super.didUpdateWidget(oldWidget);
    final device = widget.device;
    if (_shown.copyWith(name: device.name, active: device.active) != device) {
      _generation++;
    }
    _shown = device;
  }

  void _onChanged(MidiTransform transform) {
    _shown = _shown.withTransform(transform);
    widget.onChanged(transform);
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.device;
    if (device.kind == MidiDeviceKind.custom) {
      final ready =
          device.resolve(widget.customTransforms) is! UnboundCustomTransform;
      return _note(
        ready
            ? 'Defined in live code.'
            : 'Does nothing yet: run the script that defines it.',
      );
    }
    if (!TransformParamEditor.canEdit(device.transform)) {
      return _note('No parameters.');
    }
    return TransformParamEditor(
      key: ValueKey(_generation),
      transform: device.transform,
      onChanged: _onChanged,
    );
  }

  Widget _note(String text) => Text(
    text,
    style: PhiType.monoS().copyWith(fontSize: 11, color: PhiColors.fg2),
  );
}
