/// The MIDI effects a track can hold (design `docs/design/tracks.md` §4).
///
/// Saved by [name]. Route, split and domain subscription are missing on
/// purpose: the track is the destination and owns the time domain.
enum MidiDeviceKind {
  transpose('transpose'),
  scale('scale_conformance'),
  inversion('inversion'),
  spectralMap('spectral_mapping'),
  quantise('quantization'),
  stretch('stretch'),
  humanise('humanization'),
  skipRepeat('probabilistic_skip_repeat'),
  loop('loop'),
  reverse('reverse'),
  conditionalMute('conditional_muting'),
  velocityToParameter('velocity_to_parameter'),
  agentSpawn('agent_spawn'),

  /// A live-coded transform.
  custom('custom'),

  /// Parallel chains of MIDI effects.
  rack(null);

  const MidiDeviceKind(this.transformType);

  /// The `MidiTransformCodec` type it wraps, or `null` for the [rack].
  final String? transformType;

  /// The kind saved as [name]. Throws a [FormatException] when unknown.
  static MidiDeviceKind parse(Object? name) => values.firstWhere(
    (kind) => kind.name == name,
    orElse: () => throw FormatException('Unknown MIDI effect kind: "$name".'),
  );

  /// The kind that wraps a transform of [transformType], or `null` when a track
  /// does not offer it.
  static MidiDeviceKind? ofTransformType(Object? transformType) {
    if (transformType == null) return null;
    for (final kind in values) {
      if (kind.transformType == transformType) return kind;
    }
    return null;
  }
}
