import '../../synth/synth_kind.dart';

/// What a track's instrument can be (design `docs/design/tracks.md` §3): a
/// built-in synth, or hardware on the MIDI output. Saved by [name].
enum InstrumentKind {
  sine(SynthKind.sine),
  va(SynthKind.va),
  fm(SynthKind.fm),
  sampler(SynthKind.sampler),

  /// A hardware synth on a MIDI channel. Makes no audio in Phi.
  external(null);

  const InstrumentKind(this.synthKind);

  /// The built-in synth, or `null` for [external].
  final SynthKind? synthKind;

  /// The instrument kind of a built-in synth.
  static InstrumentKind ofSynth(SynthKind synthKind) =>
      values.firstWhere((kind) => kind.synthKind == synthKind);

  /// The kind saved as [name]. Throws a [FormatException] when unknown.
  static InstrumentKind parse(Object? name) => values.firstWhere(
    (kind) => kind.name == name,
    orElse: () => throw FormatException('Unknown instrument kind: "$name".'),
  );
}
