import 'package:material_ui/material_ui.dart';

import '../../../domain/fx/fx_kind.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/effect_device.dart';
import '../../../domain/tracks/devices/instrument_device.dart';
import '../../../domain/tracks/devices/midi_rack_device.dart';
import '../../../domain/tracks/devices/midi_transform_device.dart';
import '../../../domain/tracks/devices/track_device.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../../racks/editors/editor_number_row.dart';
import '../../racks/editors/editor_section.dart';
import '../../racks/editors/fx_editor.dart';
import '../../racks/editors/synth_editor.dart';
import 'device_tools.dart';
import 'midi_rack_view.dart';
import 'midi_transform_parameters.dart';
import 'patch_effect_parameters.dart';

/// The parameters of [device], in the editor of its kind.
///
/// An instrument's and an effect's fill the height they get and scroll. Those of
/// a MIDI effect are as tall as they need.
class DeviceParameters extends StatelessWidget {
  const DeviceParameters({
    required this.controller,
    required this.track,
    required this.device,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final TrackDevice device;
  final DeviceTools tools;

  /// Changes the device, if it is still a [T]: a file picker can answer long
  /// after another instrument took its place.
  void _change<T extends TrackDevice>(T Function(T device) change) =>
      controller.changeDevice(
        track,
        device.name,
        (current) => current is T && current.kindName == device.kindName
            ? change(current)
            : current,
        gesture: _fieldInUse,
      );

  /// The text field being typed in, if any: all that is typed in one go is one
  /// undo step.
  static Object? get _fieldInUse {
    final focus = FocusManager.instance.primaryFocus;
    final context = focus?.context;
    if (context == null || !context.mounted) return null;
    return context.findAncestorWidgetOfExactType<EditableText>() == null
        ? null
        : focus;
  }

  @override
  Widget build(BuildContext context) => switch (device) {
    InstrumentDevice(:final synth?) => SynthEditor(
      definition: synth,
      onChanged: (synth) =>
          _change<InstrumentDevice>((device) => device.withSynth(synth)),
      assetSource: tools.assetSource,
      bankReader: tools.bankReader,
    ),
    InstrumentDevice(:final channel?) => ListView(
      children: [
        EditorSection(
          title: 'midi output',
          children: [
            EditorNumberRow(
              label: 'channel',
              value: channel,
              min: 1,
              max: 16,
              onCommit: (channel) => _change<InstrumentDevice>(
                (device) => device.withChannel(channel),
              ),
            ),
          ],
        ),
      ],
    ),
    final EffectDevice effect when effect.kind == FxKind.patcherInsert =>
      PatchEffectParameters(
        controller: controller,
        track: track,
        device: effect,
        onChanged: (effect) => _change<EffectDevice>((_) => effect),
        onOpen: tools.openPatch,
      ),
    EffectDevice(:final fx) => FxEditor(
      definition: fx,
      onChanged: (fx) => _change<EffectDevice>((device) => device.withFx(fx)),
      showBypass: false,
    ),
    final MidiTransformDevice midi => MidiTransformParameters(
      device: midi,
      customTransforms: tools.customTransforms,
      onChanged: (transform) => _change<MidiTransformDevice>(
        (device) => device.withTransform(transform),
      ),
    ),
    final MidiRackDevice rack => MidiRackView(
      controller: controller,
      track: track,
      rack: rack,
      tools: tools,
    ),
    _ => const SizedBox.shrink(),
  };
}
