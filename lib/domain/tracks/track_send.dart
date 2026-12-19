import '../project/entity_address.dart';

/// One aux send of a track, group or return. Its slot is its index in the
/// strip's `sends` list, as in the engine.
///
/// Only a return may be the target; `TrackTree.validateSend` checks that.
class TrackSend {
  const TrackSend({required this.to, this.level = 1.0, this.preFader = false});

  /// Reads a send. Throws a [FormatException] without a valid `to` address.
  factory TrackSend.fromJson(Map<String, Object?> json) => TrackSend(
    to: EntityAddress.parse(json['to'] as String? ?? ''),
    level: (json['level'] as num?)?.toDouble() ?? 1.0,
    preFader: json['preFader'] as bool? ?? false,
  );

  /// The return this send feeds.
  final EntityAddress to;

  /// The send amount in `[0, 1]`.
  final double level;

  /// Whether the send is taken before the fader.
  final bool preFader;

  TrackSend copyWith({EntityAddress? to, double? level, bool? preFader}) =>
      TrackSend(
        to: to ?? this.to,
        level: level ?? this.level,
        preFader: preFader ?? this.preFader,
      );

  Map<String, Object?> toJson() => {
    'to': to.format(),
    'level': level,
    'preFader': preFader,
  };

  @override
  bool operator ==(Object other) =>
      other is TrackSend &&
      other.to == to &&
      other.level == level &&
      other.preFader == preFader;

  @override
  int get hashCode => Object.hash(to, level, preFader);

  @override
  String toString() => 'TrackSend($to @ $level${preFader ? ', pre' : ''})';
}
