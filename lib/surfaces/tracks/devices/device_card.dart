import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_radii.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/button/phi_mini_button.dart';
import '../../../design/widgets/inline_editable_text/inline_editable_text.dart';
import '../../../design/widgets/toggle/phi_toggle.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_catalog.dart';
import '../../../domain/tracks/devices/device_name_problem.dart';
import '../../../domain/tracks/devices/midi_device.dart';
import '../../../domain/tracks/devices/midi_rack_device.dart';
import '../../../domain/tracks/devices/track_device.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../drag_grip.dart';
import 'device_drag.dart';
import 'device_parameters.dart';
import 'device_tools.dart';
import 'preset_saved.dart';

/// One device in the device line: the grip, the on/off switch, the name (click to
/// rename), save as a preset, remove, what kind it is, and its parameters.
///
/// With [fillHeight] it is as tall as its parent and the parameters scroll.
/// Without, it is as tall as it needs.
class DeviceCard extends StatefulWidget {
  const DeviceCard({
    required this.controller,
    required this.track,
    required this.device,
    required this.tools,
    this.fillHeight = true,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final TrackDevice device;
  final DeviceTools tools;
  final bool fillHeight;

  /// On the card of the device called [name].
  static Key keyFor(String name) => Key('DeviceCard.$name');

  static const Key saveKey = Key('DeviceCard.save');
  static const Key removeKey = Key('DeviceCard.remove');

  /// Says that live input skips the device.
  static const String clipOnlyLabel = 'clip only';

  /// The opacity of what does not run: a device that is off, or a closed chain.
  static const double offOpacity = 0.4;

  @override
  State<DeviceCard> createState() => _DeviceCardState();
}

class _DeviceCardState extends State<DeviceCard> {
  /// Why the last new name was refused.
  DeviceNameProblem? _problem;

  TrackDevice get _device => widget.device;

  double get _width => _device is MidiDevice ? 260 : 320;

  void _rename(String name) => setState(
    () => _problem = widget.controller.renameDevice(
      widget.track,
      _device.name,
      name,
    ),
  );

  void _savePreset() {
    final preset = widget.controller.savePreset(widget.track, _device.name);
    if (preset != null) PresetSaved(preset).dispatch(context);
  }

  @override
  Widget build(BuildContext context) {
    final parameters = Opacity(
      opacity: _device.active ? 1 : DeviceCard.offOpacity,
      child: DeviceParameters(
        controller: widget.controller,
        track: widget.track,
        device: _device,
        tools: widget.tools,
      ),
    );
    // A rack is as wide as its longest chain.
    final body = _device is MidiRackDevice
        ? parameters
        : SizedBox(width: _width, child: parameters);
    return Container(
      key: DeviceCard.keyFor(_device.name),
      padding: const EdgeInsets.all(PhiSpacing.s1),
      decoration: BoxDecoration(
        color: PhiColors.bg2,
        border: Border.all(color: PhiColors.line1),
        borderRadius: PhiRadii.all1,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: _width, height: 22, child: _header()),
          SizedBox(width: _width, child: _caption()),
          const SizedBox(height: PhiSpacing.s1),
          if (!widget.fillHeight)
            body
          else if (_device is MidiDevice)
            Expanded(child: SingleChildScrollView(child: body))
          else
            Expanded(child: body),
        ],
      ),
    );
  }

  Widget _header() => Row(
    children: [
      DragGrip<DeviceDrag>(
        data: DeviceDrag(
          track: widget.track,
          name: _device.name,
          section: _device.section,
        ),
        label: _device.name,
      ),
      const SizedBox(width: PhiSpacing.s0),
      PhiToggle(
        value: _device.active,
        onChanged: (active) => widget.controller.setDeviceActive(
          widget.track,
          _device.name,
          active: active,
        ),
      ),
      const SizedBox(width: PhiSpacing.s1),
      Expanded(
        child: InlineEditableText(
          value: _device.name,
          onChanged: _rename,
          overflow: TextOverflow.ellipsis,
          style: PhiType.monoS().copyWith(
            color: _device.active ? PhiColors.fg0 : PhiColors.fg3,
          ),
        ),
      ),
      PhiMiniButton(
        key: DeviceCard.saveKey,
        label: 'save',
        tooltip: 'Save as a preset',
        width: 34,
        onPressed: _savePreset,
      ),
      const SizedBox(width: PhiSpacing.s0),
      PhiMiniButton(
        key: DeviceCard.removeKey,
        label: '×',
        tooltip: 'Remove the device',
        onPressed: () =>
            widget.controller.removeDevice(widget.track, _device.name),
      ),
    ],
  );

  Widget _caption() {
    final device = _device;
    final problem = _problem;
    final style = PhiType.monoS().copyWith(fontSize: 10, color: PhiColors.fg2);
    if (problem != null) {
      return Text(problem.message, style: style.copyWith(color: PhiColors.hot));
    }
    return Row(
      children: [
        Expanded(
          child: Text(
            DeviceCatalog.labelOf(device),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        if (device is MidiDevice && !device.worksOnSingleNotes)
          Tooltip(
            message:
                'Needs the whole clip: notes you play live skip this device.',
            child: Text(
              DeviceCard.clipOnlyLabel,
              style: style.copyWith(color: PhiColors.warm),
            ),
          ),
      ],
    );
  }
}
