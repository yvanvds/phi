import 'package:phi/domain/synth/synth_definition.dart';
import 'package:phi/domain/synth/synth_kind.dart';
import 'package:phi/engine/bridge/materialised_synth.dart';
import 'package:phi/engine/bridge/synth_gateway.dart';
import 'package:phi/engine/bridge/synth_materialisation.dart';

/// In-memory [SynthGateway] used in unit, widget, and integration tests.
///
/// Mints [FakeMaterialisedSynth]s that model the whole surface — materialisation
/// per kind, live-vs-rebuild param re-application, bus binding, and disposal —
/// without touching `package:yse`. Mirrors `FakeYseGateway` / `FakeMidiGateway`
/// for the synth side. Tests reach the minted handles through [synths] / [last].
class FakeSynthGateway implements SynthGateway {
  /// Every handle minted by [materialiseSynth], in creation order.
  final List<FakeMaterialisedSynth> synths = [];

  /// The most recently minted handle, or `null` before the first call.
  FakeMaterialisedSynth? get last => synths.isEmpty ? null : synths.last;

  @override
  String? projectFolder;

  @override
  MaterialisedSynth materialiseSynth(
    SynthDefinition definition, {
    required int channel,
  }) {
    final s = FakeMaterialisedSynth(definition, channel: channel);
    synths.add(s);
    return s;
  }
}

/// The [MaterialisedSynth] a [FakeSynthGateway] mints.
///
/// Records the lifecycle so tests can assert it: [materialiseCount] rises on
/// every (re)build, [liveApplyCount] on every in-place param apply, and [calls]
/// keeps an ordered log (`materialise:<kind>` / `apply:<kind>` / `bind:<bus>` /
/// `dispose:sound` / `dispose:synth`). It shares the real gateway's
/// re-materialisation rule via [SynthMaterialisation.needsRematerialise], so a
/// test that drives the fake exercises the same decision the real gateway makes.
class FakeMaterialisedSynth implements MaterialisedSynth {
  FakeMaterialisedSynth(this._definition, {required this.channel}) {
    calls.add('materialise:${_definition.kind.name}');
  }

  SynthDefinition _definition;

  @override
  final int channel;

  int? _boundBus;
  bool _hasSound = false;
  bool _disposed = false;

  /// How many times the engine voice pool was (re)built — starts at 1 for the
  /// initial materialisation, then rises on each rebuild-forcing edit.
  int materialiseCount = 1;

  /// How many edits were applied in place (live setters, no rebuild).
  int liveApplyCount = 0;

  /// How many times [bindToBus] created or moved the sound binding.
  int bindCount = 0;

  /// Ordered lifecycle log — see the class doc for the vocabulary.
  final List<String> calls = [];

  /// Ordered log of immediate audition notes (design §7): `on:<note>@<vel>` per
  /// [noteOn] (velocity rounded to two places) and `off:<note>` per [noteOff].
  /// Lets a test assert the arm / test-strip / roll-preview path reached the
  /// right synth without inspecting the whole [calls] log.
  final List<String> noteLog = [];

  /// The MIDI note numbers currently held (a [noteOn] not yet matched by a
  /// [noteOff]) — so a test can assert a released / still-sounding audition.
  final Set<int> heldNotes = {};

  @override
  SynthKind get kind => _definition.kind;

  @override
  SynthDefinition get definition => _definition;

  @override
  int? get boundBus => _boundBus;

  /// Whether [dispose] has run.
  bool get isDisposed => _disposed;

  @override
  void applyDefinition(SynthDefinition next) {
    if (SynthMaterialisation.needsRematerialise(_definition, next)) {
      materialiseCount++;
      calls.add('materialise:${next.kind.name}');
      // A rebuild re-binds the sound to the same bus, mirroring the real handle.
      if (_hasSound) {
        bindCount++;
        calls.add('bind:$_boundBus');
      }
    } else {
      liveApplyCount++;
      calls.add('apply:${next.kind.name}');
    }
    _definition = next;
  }

  @override
  void bindToBus(int? busChannelId) {
    _boundBus = busChannelId;
    _hasSound = true;
    bindCount++;
    calls.add('bind:$busChannelId');
  }

  @override
  void noteOn(int note, {double velocity = 0.8}) {
    noteLog.add('on:$note@${velocity.toStringAsFixed(2)}');
    heldNotes.add(note);
  }

  @override
  void noteOff(int note) {
    noteLog.add('off:$note');
    heldNotes.remove(note);
  }

  @override
  void allNotesOff() {
    // Mirror the real handle's panic safety net (issue #264): release every held
    // note. Logged as `allNotesOff` so a test can assert panic reached this synth.
    noteLog.add('allNotesOff');
    heldNotes.clear();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    // Sound before synth — the leak-safe order the real handle enforces.
    if (_hasSound) calls.add('dispose:sound');
    calls.add('dispose:synth');
  }
}
