/// A named tempo and metre a clip can lock against.
///
/// The value object of the time-domains layer (issue #60): a [name] (e.g.
/// `drum`), a [tempo] in beats-per-minute and a metre, [beatsPerBar] — the
/// bar a launch in the domain waits for (issue #681). A clip's
/// `DomainSubscriptionTransform` (the #32 follow-up) resolves a domain by
/// name through a [TimeDomainRegistry] and tempo-locks to it.
///
/// Immutable, pure Dart — no Flutter imports (domain-layer rule), no engine
/// wiring. Per-domain transport, the toolbar tempo control, and the engine
/// bridge are all explicitly out of scope here; this is the value object a
/// subscription binds to and nothing more.
class TimeDomain {
  const TimeDomain({
    required this.name,
    required this.tempo,
    this.beatsPerBar = defaultBeatsPerBar,
  }) : assert(tempo > 0, 'tempo must be a positive BPM'),
       assert(beatsPerBar > 0, 'a bar must hold at least one beat');

  /// Reads a domain from the map [toJson] wrote. One without a usable metre gets
  /// [defaultBeatsPerBar].
  factory TimeDomain.fromJson(Map<String, Object?> json) {
    final beatsPerBar = (json['beatsPerBar'] as num?)?.toInt() ?? 0;
    return TimeDomain(
      name: json['name'] as String? ?? 'domain',
      tempo: (json['tempo'] as num?)?.toDouble() ?? 120,
      beatsPerBar: beatsPerBar > 0 ? beatsPerBar : defaultBeatsPerBar,
    );
  }

  /// The metre of a domain that states none: 4/4.
  static const int defaultBeatsPerBar = 4;

  /// Human-facing identifier, also the registry key (e.g. `drum`, `pad`).
  final String name;

  /// Tempo in beats-per-minute. Always positive.
  final double tempo;

  /// Beats in one bar. Always positive.
  final int beatsPerBar;

  TimeDomain copyWith({String? name, double? tempo, int? beatsPerBar}) =>
      TimeDomain(
        name: name ?? this.name,
        tempo: tempo ?? this.tempo,
        beatsPerBar: beatsPerBar ?? this.beatsPerBar,
      );

  /// The domain as JSON, for its project file and for the command journal.
  Map<String, Object?> toJson() => {
    'name': name,
    'tempo': tempo,
    'beatsPerBar': beatsPerBar,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimeDomain &&
          other.name == name &&
          other.tempo == tempo &&
          other.beatsPerBar == beatsPerBar;

  @override
  int get hashCode => Object.hash(name, tempo, beatsPerBar);

  @override
  String toString() => 'TimeDomain($name @ ${tempo}bpm, $beatsPerBar/bar)';
}
