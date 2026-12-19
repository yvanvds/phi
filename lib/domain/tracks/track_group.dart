import 'package:flutter/foundation.dart';

import 'devices/device_names.dart';
import 'devices/effect_device.dart';
import 'track_payload.dart';
import 'track_send.dart';
import 'track_type.dart';

/// The payload of a `track.` registry group: the bus its child tracks run
/// through (design `docs/design/tracks.md` §3). A strip and audio effects, but
/// no MIDI effects, instrument or slots.
class TrackGroup extends TrackPayload {
  TrackGroup({
    super.color,
    super.volume,
    super.muted,
    this.soloed = false,
    super.sends,
    super.effects,
  }) {
    DeviceNames.validate(devices);
  }

  factory TrackGroup.fromJson(Map<String, Object?> json) => TrackGroup(
    color: json['color'] as String? ?? TrackPayload.defaultColor,
    volume: (json['volume'] as num?)?.toDouble() ?? 1.0,
    muted: json['muted'] as bool? ?? false,
    soloed: json['soloed'] as bool? ?? false,
    sends: TrackPayload.sendsFrom(json),
    effects: TrackPayload.effectsFrom(json),
  );

  @override
  TrackType get type => TrackType.group;

  @override
  final bool soloed;

  @override
  TrackGroup copyWith({
    String? color,
    double? volume,
    bool? muted,
    bool? soloed,
    List<TrackSend>? sends,
    List<EffectDevice>? effects,
  }) => TrackGroup(
    color: color ?? this.color,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    soloed: soloed ?? this.soloed,
    sends: sends ?? this.sends,
    effects: effects ?? this.effects,
  );

  @override
  Map<String, Object?> toJson() => {
    'type': type.wire,
    'color': color,
    'volume': volume,
    'muted': muted,
    'soloed': soloed,
    'sends': [for (final send in sends) send.toJson()],
    'effects': [for (final effect in effects) effect.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is TrackGroup &&
      other.color == color &&
      other.volume == volume &&
      other.muted == muted &&
      other.soloed == soloed &&
      listEquals(other.sends, sends) &&
      listEquals(other.effects, effects);

  @override
  int get hashCode => Object.hash(
    color,
    volume,
    muted,
    soloed,
    Object.hashAll(sends),
    Object.hashAll(effects),
  );
}
