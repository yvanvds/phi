import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_spacing.dart';
import '../../../design/widgets/button/phi_mini_button.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/midi_rack_chain.dart';
import '../../../domain/tracks/devices/midi_rack_device.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import 'device_tools.dart';
import 'rack_chain_view.dart';

/// The chains of a MIDI rack, stacked, and a button that adds one.
class MidiRackView extends StatelessWidget {
  const MidiRackView({
    required this.controller,
    required this.track,
    required this.rack,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final MidiRackDevice rack;
  final DeviceTools tools;

  static const Key addChainKey = Key('MidiRackView.addChain');

  void _addChain() => controller.changeDevice(track, rack.name, (device) {
    final rack = device as MidiRackDevice;
    return rack.withChains([...rack.chains, MidiRackChain()]);
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (final (i, chain) in rack.chains.indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: PhiSpacing.s1),
          child: RackChainView(
            controller: controller,
            track: track,
            rack: rack.name,
            index: i,
            chain: chain,
            tools: tools,
          ),
        ),
      PhiMiniButton(
        key: addChainKey,
        label: '+ chain',
        width: 60,
        tooltip: 'Add a chain that gets the same notes',
        onPressed: _addChain,
      ),
    ],
  );
}
