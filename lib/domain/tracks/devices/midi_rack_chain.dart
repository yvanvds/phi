import 'package:flutter/foundation.dart';

import '../../midi/graph/always_condition.dart';
import '../../midi/graph/edge_condition.dart';
import '../../midi/graph/state_match_condition.dart';
import '../../midi/store/edge_condition_codec.dart';
import '../../project/entity_address.dart';
import '../../project/reference_source.dart';
import 'midi_device.dart';

/// One parallel chain of a MIDI rack: MIDI effects in order, behind a
/// [condition] (always, a state is live, or a runtime variable has a value).
class MidiRackChain implements ReferenceSource {
  MidiRackChain({
    this.condition = const AlwaysCondition(),
    Iterable<MidiDevice> devices = const [],
  }) : devices = List.unmodifiable(devices);

  factory MidiRackChain.fromJson(Map<String, Object?> json) => MidiRackChain(
    condition: json['condition'] == null
        ? const AlwaysCondition()
        : _codec.decode((json['condition'] as Map).cast()),
    devices: [
      for (final device in json['devices'] as List? ?? const [])
        MidiDevice.fromJson((device as Map).cast()),
    ],
  );

  static const EdgeConditionCodec _codec = EdgeConditionCodec();

  /// When the chain plays.
  final EdgeCondition condition;

  /// The chain's MIDI effects. Empty passes the notes through.
  final List<MidiDevice> devices;

  MidiRackChain copyWith({
    EdgeCondition? condition,
    Iterable<MidiDevice>? devices,
  }) => MidiRackChain(
    condition: condition ?? this.condition,
    devices: devices ?? this.devices,
  );

  /// The state the [condition] waits for, and those of nested racks.
  @override
  Set<EntityAddress> get references => {
    if (condition case StateMatchCondition(:final state)) state,
    for (final device in devices) ...device.references,
  };

  @override
  MidiRackChain withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      MidiRackChain(
        condition: switch (condition) {
          StateMatchCondition(:final state) when state == from =>
            StateMatchCondition(to),
          final other => other,
        },
        devices: [
          for (final device in devices) device.withReferenceUpdated(from, to),
        ],
      );

  Map<String, Object?> toJson() => {
    'condition': _codec.encode(condition),
    'devices': [for (final device in devices) device.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is MidiRackChain &&
      other.condition == condition &&
      listEquals(other.devices, devices);

  @override
  int get hashCode => Object.hash(condition, Object.hashAll(devices));

  @override
  String toString() => 'MidiRackChain(${toJson()})';
}
