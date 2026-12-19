import 'package:flutter/foundation.dart';

import '../../project/entity_address.dart';
import 'device_names.dart';
import 'midi_device.dart';
import 'midi_device_kind.dart';
import 'midi_rack_chain.dart';
import 'track_device.dart';

/// A MIDI rack: parallel [chains] that all get the same notes and whose outputs
/// are merged (design `docs/design/tracks.md` §4). A chain may hold racks.
class MidiRackDevice extends MidiDevice {
  MidiRackDevice({
    super.name = 'rack',
    super.active,
    Iterable<MidiRackChain> chains = const [],
  }) : chains = List.unmodifiable(chains);

  factory MidiRackDevice.fromJson(Map<String, Object?> json) => MidiRackDevice(
    name: json['name'] as String? ?? '',
    active: json['active'] as bool? ?? true,
    chains: [
      for (final chain in json['chains'] as List? ?? const [])
        MidiRackChain.fromJson((chain as Map).cast()),
    ],
  );

  final List<MidiRackChain> chains;

  @override
  MidiDeviceKind get kind => MidiDeviceKind.rack;

  /// Only if every device in every chain does.
  @override
  bool get worksOnSingleNotes => chains.every(
    (chain) => chain.devices.every((device) => device.worksOnSingleNotes),
  );

  @override
  String get defaultName => DeviceNames.fromKind(kind.name);

  @override
  Iterable<TrackDevice> get nested => chains.expand((chain) => chain.devices);

  MidiRackDevice withChains(Iterable<MidiRackChain> chains) =>
      MidiRackDevice(name: name, active: active, chains: chains);

  @override
  MidiRackDevice copyWith({String? name, bool? active}) => MidiRackDevice(
    name: name ?? this.name,
    active: active ?? this.active,
    chains: chains,
  );

  @override
  MidiRackDevice withNamesApartFrom(Iterable<String> taken) {
    final used = taken.toSet();
    final ownName = DeviceNames.unique(name, used);
    used.add(ownName);
    final renamed = <MidiRackChain>[];
    for (final chain in chains) {
      final devices = <MidiDevice>[];
      for (final device in chain.devices) {
        final apart = device.withNamesApartFrom(used);
        used.addAll(apart.selfAndNested.map((d) => d.name));
        devices.add(apart);
      }
      renamed.add(chain.copyWith(devices: devices));
    }
    return MidiRackDevice(name: ownName, active: active, chains: renamed);
  }

  @override
  Set<EntityAddress> get references => {
    for (final chain in chains) ...chain.references,
  };

  @override
  MidiRackDevice withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      withChains([
        for (final chain in chains) chain.withReferenceUpdated(from, to),
      ]);

  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'kind': kind.name,
    'active': active,
    'chains': [for (final chain in chains) chain.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is MidiRackDevice &&
      other.name == name &&
      other.active == active &&
      listEquals(other.chains, chains);

  @override
  int get hashCode => Object.hash(name, active, Object.hashAll(chains));

  @override
  String toString() => 'MidiRackDevice(${toJson()})';
}
