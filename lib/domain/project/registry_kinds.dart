/// The registry namespace names the v1 migration populates (design
/// `docs/design/project-registry.md` §2, entity-kinds table).
///
/// The registry core is kind-generic — it never hard-codes these — but the
/// migration layer (seeding, the per-kind codec map, the engine's channel sync)
/// needs a single, spelled-once home for the strings so `mix`, `clip` and
/// `domain` are never re-typed as literals scattered across files.
abstract final class RegistryKinds {
  /// MIDI clips — the demo clip migrates here in v1.
  static const String clip = 'clip';

  /// Mix buses / channels — the current strips migrate here in v1.
  static const String mix = 'mix';

  /// Time domains — `TimeDomainRegistry` migrates here in v1.
  static const String domain = 'domain';

  /// Playable voices — `voice.` entities binding synth + bus + colour (racks
  /// epic, `docs/design/racks-and-voices.md` §3).
  static const String voice = 'voice';

  /// Synth definitions — `synth.` recipes voices instantiate (racks epic §4).
  static const String synth = 'synth';

  /// Insert-effect instances — `fx.` entities placed on mix buses (racks
  /// epic §5).
  static const String fx = 'fx';

  /// Node-and-cable patchers — `patch.` entities whose payload is the engine
  /// dump (patcher epic, `docs/design/patcher.md` §3).
  static const String patch = 'patch';

  /// Live-coding scripts — `code.` entities whose payload is the source text
  /// (live-coding epic, `docs/design/live-coding.md` §5). Scripts are authored,
  /// not addressed from within a script, so the `phi` library models no `code`
  /// namespace — the registry mirror silently ignores the kind.
  static const String code = 'code';

  /// Performance states — `state.` entities carrying canvas position,
  /// transitions and captured slices (state-graph epic,
  /// `docs/design/state-graph.md` §3).
  static const String state = 'state';

  /// Tracks, returns and group buses: a device line, a mixer strip and clip
  /// slots (`docs/design/tracks.md` §3). Takes over from `voice`, `synth`, `fx`
  /// and `mix`, which #697 removes.
  static const String track = 'track';

  /// Device presets: one device's kind and parameters, copied onto a track
  /// (`docs/design/tracks.md` §3).
  static const String preset = 'preset';
}
