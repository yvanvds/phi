import 'package:flutter/widgets.dart';

import '../../../design/tokens/phi_colors.dart';
import '../../../design/tokens/phi_radii.dart';
import '../../../design/tokens/phi_spacing.dart';
import '../../../design/tokens/phi_type.dart';
import '../../../design/widgets/button/phi_mini_button.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/devices/midi_rack_chain.dart';
import '../../../domain/tracks/devices/midi_rack_device.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../engine/state/tracks/tracks_controller.dart';
import '../browser/new_device_drop.dart';
import '../browser/new_device_drop_target.dart';
import 'chain_condition_picker.dart';
import 'device_add_button.dart';
import 'device_card.dart';
import 'device_cards.dart';
import 'device_tools.dart';

/// One chain of the MIDI rack called [rack]: its condition, and its devices. It
/// is dimmed while its condition does not hold. A new MIDI effect dropped beside the
/// others becomes the last one.
class RackChainView extends StatelessWidget {
  const RackChainView({
    required this.controller,
    required this.track,
    required this.rack,
    required this.index,
    required this.chain,
    required this.tools,
    super.key,
  });

  final TracksController controller;
  final EntityAddress track;
  final String rack;

  /// The place of [chain] in the rack.
  final int index;

  final MidiRackChain chain;
  final DeviceTools tools;

  /// On chain [index] of the rack called [rack].
  static Key keyFor(String rack, int index) => Key('RackChain.$rack.$index');

  static const Key removeKey = Key('RackChainView.remove');

  /// Puts what [change] makes of this chain in its place; `null` removes it.
  void _change(MidiRackChain? Function(MidiRackChain chain) change) =>
      controller.changeDevice(track, rack, (device) {
        final rack = device as MidiRackDevice;
        return rack.withChains([
          for (final (i, chain) in rack.chains.indexed)
            if (i == index) ?change(chain) else chain,
        ]);
      });

  @override
  Widget build(BuildContext context) {
    final location = RackChainLocation(rack, index);
    return Opacity(
      key: keyFor(rack, index),
      opacity: chain.condition.isSatisfiedBy(tools.context)
          ? 1
          : DeviceCard.offOpacity,
      child: NewDeviceDropTarget(
        section: DeviceSection.midi,
        canDrop: (drag) =>
            NewDeviceDrop.canAdd(controller, drag, track, chain: location),
        onDrop: (context, drag, _) => NewDeviceDrop.add(
          context,
          controller,
          drag,
          track,
          chain: location,
        ),
        child: Container(
          padding: const EdgeInsets.all(PhiSpacing.s1),
          decoration: BoxDecoration(
            color: PhiColors.bg1,
            border: Border.all(color: PhiColors.line1),
            borderRadius: PhiRadii.all1,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('CHAIN ${index + 1}', style: PhiType.caption()),
                  const SizedBox(width: PhiSpacing.s1),
                  SizedBox(
                    width: 150,
                    height: 20,
                    child: ChainConditionPicker(
                      condition: chain.condition,
                      tools: tools,
                      onChanged: (condition) => _change(
                        (chain) => chain.copyWith(condition: condition),
                      ),
                    ),
                  ),
                  const SizedBox(width: PhiSpacing.s1),
                  DeviceAddButton(
                    key: DeviceAddButton.keyFor(
                      DeviceSection.midi,
                      chain: location,
                    ),
                    controller: controller,
                    track: track,
                    section: DeviceSection.midi,
                    chain: location,
                    customTransforms: tools.customTransforms,
                  ),
                  const SizedBox(width: PhiSpacing.s0),
                  PhiMiniButton(
                    key: removeKey,
                    label: '×',
                    tooltip: 'Remove the chain and its devices',
                    onPressed: () => _change((_) => null),
                  ),
                ],
              ),
              const SizedBox(height: PhiSpacing.s1),
              DeviceCards(
                controller: controller,
                track: track,
                section: DeviceSection.midi,
                chain: location,
                devices: chain.devices,
                tools: tools,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
