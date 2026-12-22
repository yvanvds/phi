import 'package:material_ui/material_ui.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/track.dart';
import '../../../engine/state/tracks/track_strip.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../browser/new_device_drop.dart';
import '../browser/new_device_drop_target.dart';
import '../min_size_viewport.dart';
import 'device_section_view.dart';
import 'device_tools.dart';

/// The device line of a track (design `docs/design/tracks.md` §4, §7): MIDI
/// effects, instrument and audio effects from left to right. A return or a group
/// only has audio effects.
///
/// It scrolls sideways. A new device let go beside the others becomes the last one
/// of its section. Give it a key per [strip].
class DeviceLineView extends StatefulWidget {
  const DeviceLineView({
    required this.controller,
    required this.strip,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final TrackStrip strip;
  final DeviceTools tools;

  @override
  State<DeviceLineView> createState() => _DeviceLineViewState();
}

class _DeviceLineViewState extends State<DeviceLineView> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MinSizeViewport(
    minSize: const Size(0, 150),
    child: ListenableBuilder(
      listenable: Listenable.merge([widget.strip, widget.tools.changes]),
      builder: (context, _) {
        final payload = widget.strip.payload;
        final scrollable = Scrollbar(
          controller: _scroll,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: PhiSpacing.s2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final section in DeviceSection.values)
                  if (payload is Track || section == DeviceSection.effects)
                    DeviceSectionView(
                      controller: widget.controller,
                      track: widget.strip.address,
                      section: section,
                      devices: [
                        for (final device in payload.devices)
                          if (device.section == section) device,
                      ],
                      tools: widget.tools,
                    ),
              ],
            ),
          ),
        );
        return NewDeviceDropTarget(
          onDrop: (context, drag, position) => NewDeviceDrop.add(
            context,
            widget.controller,
            drag,
            widget.strip.address,
          ),
          canDrop: (drag) => NewDeviceDrop.canAdd(
            widget.controller,
            drag,
            widget.strip.address,
          ),
          child: scrollable,
        );
      },
    ),
  );
}
