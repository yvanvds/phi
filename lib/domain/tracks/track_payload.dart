import '../project/entity_address.dart';
import '../project/reference_source.dart';
import 'devices/device_names.dart';
import 'devices/effect_device.dart';
import 'devices/track_device.dart';
import 'return_track.dart';
import 'track.dart';
import 'track_group.dart';
import 'track_send.dart';
import 'track_type.dart';

/// The payload of a `track.` node (design `docs/design/tracks.md` §3): a
/// [Track], a [ReturnTrack] or a [TrackGroup]. What they share, the mixer strip
/// and the audio effects, is here.
///
/// The registry stores this object itself, not its JSON map. It is a
/// [ReferenceSource], so renaming a clip, domain, return, patch or state
/// rewrites every track that uses it, and deleting one lists those tracks. A
/// journal line encodes it through [toJson].
///
/// Immutable and compared by value. Building one throws an [ArgumentError] when
/// two devices share a name or a name breaks the rules ([DeviceNames]). Rules
/// that need the rest of the project are in `TrackTree`.
abstract class TrackPayload implements ReferenceSource {
  TrackPayload({
    this.color = defaultColor,
    this.volume = 1.0,
    this.muted = false,
    Iterable<TrackSend> sends = const [],
    Iterable<EffectDevice> effects = const [],
  }) : sends = List.unmodifiable(sends),
       effects = List.unmodifiable(effects);

  /// Reads the payload of the `type` in [json]. Missing keys get their
  /// defaults; anything malformed throws a [FormatException].
  factory TrackPayload.fromJson(Map<String, Object?> json) {
    try {
      return switch (TrackType.parse(json['type'])) {
        TrackType.track => Track.fromJson(json),
        TrackType.returnBus => ReturnTrack.fromJson(json),
        TrackType.group => TrackGroup.fromJson(json),
      };
    } on ArgumentError catch (error) {
      throw FormatException('Invalid track: $error');
    }
  }

  /// The colour token of a new track.
  static const String defaultColor = 'voice1';

  /// The colour tokens a track can be given.
  static const List<String> colors = [
    'voice1',
    'voice2',
    'voice3',
    'voice4',
    'voice5',
    'voice6',
  ];

  TrackType get type;

  /// A design-token name. The design layer turns it into a colour.
  final String color;

  /// The fader in `[0, 1]`, before mute and solo.
  final double volume;

  final bool muted;

  /// Whether the strip is soloed. Always `false` on a return.
  bool get soloed;

  /// The aux sends in slot order.
  final List<TrackSend> sends;

  /// The audio effects in chain order.
  final List<EffectDevice> effects;

  /// The whole device line, left to right. Devices inside racks are not
  /// listed; see [allDevices].
  List<TrackDevice> get devices => effects;

  /// Every device, those inside racks included.
  Iterable<TrackDevice> get allDevices =>
      devices.expand((device) => device.selfAndNested);

  /// The names of [allDevices].
  Set<String> get deviceNames => {for (final device in allDevices) device.name};

  /// The device called [name], or `null`.
  TrackDevice? deviceNamed(String name) {
    for (final device in allDevices) {
      if (device.name == name) return device;
    }
    return null;
  }

  /// A copy with the given strip settings or effects. A return ignores
  /// [soloed].
  TrackPayload copyWith({
    String? color,
    double? volume,
    bool? muted,
    bool? soloed,
    List<TrackSend>? sends,
    List<EffectDevice>? effects,
  });

  Map<String, Object?> toJson();

  @override
  Set<EntityAddress> get references => {
    for (final send in sends) send.to,
    for (final device in devices) ...device.references,
  };

  @override
  TrackPayload withReferenceUpdated(EntityAddress from, EntityAddress to) =>
      copyWith(
        sends: [
          for (final send in sends)
            send.to == from ? send.copyWith(to: to) : send,
        ],
        effects: [
          for (final effect in effects) effect.withReferenceUpdated(from, to),
        ],
      );

  @override
  String toString() => '$runtimeType(${toJson()})';

  /// The `sends` of a decoded payload.
  static List<TrackSend> sendsFrom(Map<String, Object?> json) => [
    for (final send in json['sends'] as List? ?? const [])
      TrackSend.fromJson((send as Map).cast()),
  ];

  /// The `effects` of a decoded payload.
  static List<EffectDevice> effectsFrom(Map<String, Object?> json) => [
    for (final effect in json['effects'] as List? ?? const [])
      EffectDevice.fromJson((effect as Map).cast()),
  ];
}
