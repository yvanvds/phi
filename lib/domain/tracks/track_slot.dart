import '../project/entity_address.dart';
import 'launch_quantisation.dart';

/// One filled slot of a track: a clip, placed (design
/// `docs/design/tracks.md` §2, §5).
///
/// The clip is shared: two slots on one clip are ghosts of each other. What
/// belongs to this placement alone is here. States name a slot by [id], which
/// stays the same when slots are reordered.
class TrackSlot {
  const TrackSlot({
    required this.id,
    required this.clip,
    this.transpose = 0,
    this.offset = 0,
    this.loop = true,
    this.launch = LaunchQuantisation.bar,
  });

  /// Reads a slot. Throws a [FormatException] without an `id` or a valid `clip`
  /// address, or on an unknown `launch`.
  factory TrackSlot.fromJson(Map<String, Object?> json) {
    final id = json['id'] as String? ?? '';
    if (id.isEmpty) throw const FormatException('A slot needs an "id".');
    final launch = json['launch'] ?? LaunchQuantisation.bar.name;
    return TrackSlot(
      id: id,
      clip: EntityAddress.parse(json['clip'] as String? ?? ''),
      transpose: (json['transpose'] as num?)?.toInt() ?? 0,
      offset: (json['offset'] as num?)?.toDouble() ?? 0,
      loop: json['loop'] as bool? ?? true,
      launch: LaunchQuantisation.values.firstWhere(
        (value) => value.name == launch,
        orElse: () => throw FormatException('Unknown launch: "$launch".'),
      ),
    );
  }

  /// Unique within the track.
  final String id;

  /// The `clip.` this slot plays.
  final EntityAddress clip;

  /// Semitones added before the track's MIDI effects.
  final int transpose;

  /// Where in the clip playback starts, in beats.
  final double offset;

  /// Whether the clip repeats.
  final bool loop;

  /// The boundary a launch waits for.
  final LaunchQuantisation launch;

  TrackSlot copyWith({
    String? id,
    EntityAddress? clip,
    int? transpose,
    double? offset,
    bool? loop,
    LaunchQuantisation? launch,
  }) => TrackSlot(
    id: id ?? this.id,
    clip: clip ?? this.clip,
    transpose: transpose ?? this.transpose,
    offset: offset ?? this.offset,
    loop: loop ?? this.loop,
    launch: launch ?? this.launch,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'clip': clip.format(),
    'transpose': transpose,
    'offset': offset,
    'loop': loop,
    'launch': launch.name,
  };

  @override
  bool operator ==(Object other) =>
      other is TrackSlot &&
      other.id == id &&
      other.clip == clip &&
      other.transpose == transpose &&
      other.offset == offset &&
      other.loop == loop &&
      other.launch == launch;

  @override
  int get hashCode => Object.hash(id, clip, transpose, offset, loop, launch);

  @override
  String toString() => 'TrackSlot(${toJson()})';
}
