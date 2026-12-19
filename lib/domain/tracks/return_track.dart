import 'package:flutter/foundation.dart';

import 'devices/device_names.dart';
import 'devices/effect_device.dart';
import 'track_payload.dart';
import 'track_send.dart';
import 'track_type.dart';

/// A return: a strip and audio effects that other tracks send to (design
/// `docs/design/tracks.md` §3). Top level only, and exempt from solo, so it has
/// no solo of its own. It may send on to another return.
class ReturnTrack extends TrackPayload {
  ReturnTrack({
    super.color,
    super.volume,
    super.muted,
    super.sends,
    super.effects,
  }) {
    DeviceNames.validate(devices);
  }

  factory ReturnTrack.fromJson(Map<String, Object?> json) => ReturnTrack(
    color: json['color'] as String? ?? TrackPayload.defaultColor,
    volume: (json['volume'] as num?)?.toDouble() ?? 1.0,
    muted: json['muted'] as bool? ?? false,
    sends: TrackPayload.sendsFrom(json),
    effects: TrackPayload.effectsFrom(json),
  );

  @override
  TrackType get type => TrackType.returnBus;

  @override
  bool get soloed => false;

  @override
  ReturnTrack copyWith({
    String? color,
    double? volume,
    bool? muted,
    bool? soloed,
    List<TrackSend>? sends,
    List<EffectDevice>? effects,
  }) => ReturnTrack(
    color: color ?? this.color,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    sends: sends ?? this.sends,
    effects: effects ?? this.effects,
  );

  @override
  Map<String, Object?> toJson() => {
    'type': type.wire,
    'color': color,
    'volume': volume,
    'muted': muted,
    'sends': [for (final send in sends) send.toJson()],
    'effects': [for (final effect in effects) effect.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is ReturnTrack &&
      other.color == color &&
      other.volume == volume &&
      other.muted == muted &&
      listEquals(other.sends, sends) &&
      listEquals(other.effects, effects);

  @override
  int get hashCode => Object.hash(
    color,
    volume,
    muted,
    Object.hashAll(sends),
    Object.hashAll(effects),
  );
}
