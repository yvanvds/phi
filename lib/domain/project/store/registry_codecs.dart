import '../../code/code_script_codec.dart';
import '../../fx/fx_codec.dart';
import '../../midi/midi_clip_codec.dart';
import '../../mix/mix_strip_codec.dart';
import '../../patcher/patch_codec.dart';
import '../../state_machine/store/state_document_codec.dart';
import '../../synth/synth_codec.dart';
import '../../time_domains/time_domain_codec.dart';
import '../../tracks/store/preset_codec.dart';
import '../../tracks/store/track_codec.dart';
import '../../voice/voice_codec.dart';
import '../registry_kinds.dart';
import 'entity_payload_codec.dart';

/// The per-kind [EntityPayloadCodec] map the v1 migration registers on every
/// [ProjectStore] (design `docs/design/project-registry.md` §5).
///
/// Before the migration the store fell back to the pass-through codec for every
/// kind; now the three migrated namespaces carry real, versioned payloads, so
/// the same map is handed to both `RealProjectStore` (production) and the test
/// fakes. A kind absent here still uses the pass-through codec.
Map<String, EntityPayloadCodec> defaultEntityCodecs() => const {
  RegistryKinds.clip: MidiClipCodec(),
  RegistryKinds.mix: MixStripCodec(),
  RegistryKinds.voice: VoiceCodec(),
  RegistryKinds.synth: SynthCodec(),
  RegistryKinds.fx: FxCodec(),
  RegistryKinds.patch: PatchCodec(),
  RegistryKinds.code: CodeScriptCodec(),
  ...typedPayloadCodecs,
};

/// The codecs of the kinds whose payload is a typed object rather than a JSON
/// map (`docs/design/tracks.md` §3). Crash recovery decodes journaled payloads
/// of these kinds through here, so a replayed track is the same object a loaded
/// one is. Such a payload needs a `toJson`, which is what the journal writes,
/// and is a `ReferenceSource` if it holds addresses, so a rename rewrites them.
const Map<String, EntityPayloadCodec> typedPayloadCodecs = {
  RegistryKinds.domain: TimeDomainCodec(),
  RegistryKinds.track: TrackCodec(),
  RegistryKinds.preset: PresetCodec(),
  RegistryKinds.state: StateDocumentCodec(),
};

/// The kinds whose *groups* carry a persisted payload in `_group.json` (issue
/// #165, design `docs/design/mix.md` §3). A `mix.` group is a bus with its own
/// fader/sends, so it round-trips a [MixStripCodec] payload, and a `track.`
/// group is one with effects ([TrackCodec]); every other kind has plain
/// structural groups (order/colour metadata only). Handed to every
/// [ProjectStore] alongside [defaultEntityCodecs].
Set<String> defaultGroupPayloadKinds() => const {
  RegistryKinds.mix,
  RegistryKinds.track,
};
