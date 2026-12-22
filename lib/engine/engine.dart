import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../domain/code/code_script.dart';
import '../domain/fx/fx_definition.dart';
import '../domain/fx/fx_kind.dart';
import '../domain/midi/custom_transform_registry.dart';
import '../domain/midi/midi_clip_seed.dart';
import '../domain/midi/store/clip_document.dart';
import '../domain/midi/store/midi_transform_codec.dart';
import '../domain/mix/mix_send.dart';
import '../domain/mix/mix_strip.dart';
import '../domain/patcher/patch_file_path.dart';
import '../domain/patcher/patch_payload.dart';
import '../domain/project/app_settings/audio_settings.dart';
import '../domain/project/app_settings/midi_settings.dart';
import '../domain/project/commands/create_entity_command.dart';
import '../domain/project/commands/create_group_command.dart';
import '../domain/project/commands/move_entity_command.dart';
import '../domain/project/commands/remove_entity_command.dart';
import '../domain/project/commands/reorder_child_command.dart';
import '../domain/project/commands/update_entity_payload_command.dart';
import '../domain/project/commands/update_group_payload_command.dart';
import '../domain/project/delete_impact.dart';
import '../domain/project/entity_address.dart';
import '../domain/project/name_slug.dart';
import '../domain/project/project_command.dart';
import '../domain/project/project_registry.dart';
import '../domain/project/registry_entity.dart';
import '../domain/project/registry_group.dart';
import '../domain/project/registry_kinds.dart';
import '../domain/project/registry_node.dart';
import '../domain/runtime/runtime_variable_registry.dart';
import '../domain/state_machine/slices/clip_slice_entry.dart';
import '../domain/state_machine/store/state_seed.dart';
import '../domain/synth/sine_synth.dart';
import '../domain/time_domains/time_domain.dart';
import '../domain/time_domains/time_domain_registry.dart';
import '../domain/tracks/edit/patch_effects.dart';
import 'bridge/audio_device_coordinator.dart';
import 'bridge/audio_device_descriptor.dart';
import 'bridge/audio_device_notice.dart';
import 'bridge/audio_device_recovery.dart';
import 'bridge/audio_device_state.dart';
import 'bridge/audio_recovery_status.dart';
import 'bridge/bus_tap.dart';
import 'bridge/code_evaluator.dart';
import 'bridge/control_plane_dispatcher.dart';
import 'bridge/engine_log_source.dart';
import 'bridge/flutter_scene_renderer.dart';
import 'bridge/fx_gateway.dart';
import 'bridge/live_code_library.dart';
import 'bridge/materialised_synth.dart';
import 'bridge/midi_gateway.dart';
import 'bridge/no_op_bus_tap.dart';
import 'bridge/no_op_live_code_library.dart';
import 'bridge/no_op_registry_mirror.dart';
import 'bridge/patcher_gateway.dart';
import 'bridge/patcher_insert_source.dart';
import 'bridge/real_engine_log_source.dart';
import 'bridge/real_fx_gateway.dart';
import 'bridge/real_midi_gateway.dart';
import 'bridge/real_patcher_gateway.dart';
import 'bridge/real_synth_gateway.dart';
import 'bridge/real_yse_gateway.dart';
import 'bridge/registry_mirror.dart';
import 'bridge/registry_mirror_binder.dart';
import 'bridge/scene_renderer.dart';
import 'bridge/state_current_mirror.dart';
import 'bridge/synth_gateway.dart';
import 'bridge/yse_gateway.dart';
import 'state/audio_stall_tracker.dart';
import 'state/audition_voice_control_port.dart';
import 'state/bus_audibility.dart';
import 'state/clip_registry_publisher.dart';
import 'state/domain_clock_publisher.dart';
import 'state/domain_tempo_control_port.dart';
import 'state/engine_midi_controller.dart';
import 'state/engine_state_slice_applier.dart';
import 'state/engine_state_slice_source.dart';
import 'state/engine_telemetry.dart';
import 'state/live_fx_control_port.dart';
import 'state/metronome_controller.dart';
import 'state/mix_tree_node.dart';
import 'state/mixer_channel.dart';
import 'state/notice_notifier.dart';
import 'state/patch_bus_option.dart';
import 'state/patch_library_controller.dart';
import 'state/patch_placement_notice.dart';
import 'state/patch_reconciler.dart';
import 'state/patcher_controller.dart';
import 'state/rack_materialiser.dart';
import 'state/runtime_variable_control_port.dart';
import 'state/session_clip_control_port.dart';
import 'state/state_application_engine.dart';
import 'state/state_application_notice.dart';
import 'state/state_machine_control_port.dart';
import 'state/state_machine_controller.dart';
import 'state/state_trigger_scheduler.dart';
import 'state/tracks/live_track_control_port.dart';
import 'state/tracks/live_tracks.dart';
import 'state/tracks/track_strip.dart';
import 'state/tutorial/bundle_patch_tutorial_source.dart';
import 'state/tutorial/patch_tutorial_source.dart';

/// High-level façade over the YSE audio engine.
///
/// `PhiEngine` is the only thing the rest of the app talks to about audio.
/// It composes a [YseGateway] (injected for testability), owns the engine
/// lifecycle, and exposes live telemetry as a broadcast stream.
class PhiEngine {
  PhiEngine(
    this._gateway, {
    this._sceneRenderer,
    this._patcherGateway,
    this._midiGateway,
    this._synthGateway,
    this._fxGateway,
    RegistryMirror registryMirror = const NoOpRegistryMirror(),
    this._liveCodeLibrary = const NoOpLiveCodeLibrary(),
    BusTap? busTap,
    this._engineLogSource = const NoOpEngineLogSource(),
    this._telemetryInterval = const Duration(milliseconds: 50),
    this._audioRecoverySchedule = AudioDeviceRecovery.defaultSchedule,
    this._patchTutorialSource = const BundlePatchTutorialSource(),
  }) : _busTap = busTap ?? _gateway.busTap,
       _mirrorBinder = RegistryMirrorBinder(registryMirror) {
    // The registry is the source of truth for the channel set (design §8): the
    // engine materialises its `MixerChannel`s from `mix.` entities and re-syncs
    // whenever the tree changes. Until [bindProject] points it at the project's
    // registry it owns a private empty one, so a bare engine (Phase-1 tests)
    // still adds channels — they just live in a registry nobody persists.
    _mixRegistry.addListener(_syncChannelsFromRegistry);
    // Seed the default `intro → verse` state pair into the scratch registry
    // (design state-graph §3, issue #241): a bare engine — tests, or a run
    // before any project is bound — still shows the graph the State surface
    // has always seeded. Done *before* the mirror binds so the boot resync is
    // the one push that carries the seeded states. A *project* registry is
    // never touched: its states are authored content (seeded by
    // `seedDefaultProject` for a fresh project; an intentionally emptied one
    // stays empty).
    _seedDefaultStatesIfUnbound();
    // The RegistryMirror seam (design §8) follows the same registry, mirroring
    // create / rename / delete / regroup into the engine's Python namespace —
    // a no-op until the live-coding epic swaps in a live mirror.
    _mirrorBinder.bind(_mixRegistry);
  }

  /// Production constructor — wires the real `package:yse` gateway and,
  /// by default, the `flutter_scene` Scene renderer (Flutter GPU, issue #455)
  /// + the real patcher and MIDI-output gateways. Tests can inject alternates via the named
  /// parameters.
  factory PhiEngine.production({
    SceneRenderer? sceneRenderer,
    PatcherGateway? patcherGateway,
    MidiGateway? midiGateway,
    SynthGateway? synthGateway,
    FxGateway? fxGateway,
    RegistryMirror registryMirror = const NoOpRegistryMirror(),
    LiveCodeLibrary liveCodeLibrary = const NoOpLiveCodeLibrary(),
  }) {
    final yse = RealYseGateway();
    // The synth + fx gateways resolve a mix-bus channel id into the live yse
    // `Channel` through the same gateway that minted it — the resolver stays in
    // the bridge so `package:yse` is never touched here (issue #208).
    final busResolver = yse.busResolver();
    final PatcherGateway patcher =
        patcherGateway ?? RealPatcherGateway(busResolver: busResolver);
    // The fx gateway borrows a patch's live native patcher for a
    // `patcherInsert` fx from the patcher gateway (issue #225) — the real one is
    // a `PatcherInsertSource`; an injected fake that is not simply leaves patcher
    // inserts non-placeable.
    final PatcherInsertSource? insertSource = patcher is PatcherInsertSource
        ? patcher as PatcherInsertSource
        : null;
    return PhiEngine(
      yse,
      sceneRenderer: sceneRenderer ?? FlutterSceneRenderer(),
      patcherGateway: patcher,
      midiGateway: midiGateway ?? RealMidiGateway(),
      engineLogSource: const RealEngineLogSource(),
      synthGateway: synthGateway ?? RealSynthGateway(busResolver: busResolver),
      fxGateway:
          fxGateway ??
          RealFxGateway(
            busResolver: busResolver,
            patcherInsertSource: insertSource,
          ),
      // The live-coding name-table mirror (issue #314). Defaults to the no-op;
      // the app composition root hands in a `RealRegistryMirror` bound to the
      // shared Code evaluator when the build has Python, so create / rename /
      // regroup / delete + the boot resync populate the interpreter's `phi`
      // table.
      registryMirror: registryMirror,
      liveCodeLibrary: liveCodeLibrary,
    );
  }

  final YseGateway _gateway;
  final SceneRenderer? _sceneRenderer;
  final PatcherGateway? _patcherGateway;

  /// Where the patcher's bundled tutorials are read from (issue #489) — the
  /// asset bundle in production, an in-memory map in tests.
  final PatchTutorialSource _patchTutorialSource;
  final MidiGateway? _midiGateway;
  final SynthGateway? _synthGateway;
  final FxGateway? _fxGateway;

  /// Loads the `phi` library into the interpreter of each new audio session,
  /// ahead of everything that is evaluated there (issue #718).
  final LiveCodeLibrary _liveCodeLibrary;

  /// The host bus tap the control plane listens on — the gateway's
  /// session-bound tap ([YseGateway.busTap]: the real `Bus.tap` in production,
  /// issue #480) unless a test injects one (a `FakeBusTap`, or a [NoOpBusTap]
  /// to keep the plane silent).
  final BusTap _busTap;
  final EngineLogSource _engineLogSource;
  final Duration _telemetryInterval;

  /// The delay before each audio-device recovery attempt, and by its length the
  /// attempt budget (issue #410). Injected so a test can drive a whole run —
  /// including the give-up — in milliseconds instead of the two real minutes the
  /// shipped schedule takes.
  final List<Duration> _audioRecoverySchedule;

  /// The period Phi drives the engine's control tick (`system::update`) at.
  ///
  /// Shared deliberately with [_stallTracker]: the engine's device-stall gauge
  /// counts in these ticks, so the threshold that decides what a real stall is
  /// can only be derived if the two agree (issue #350).
  static const Duration engineUpdateInterval = Duration(milliseconds: 16);

  /// Interprets the engine's raw device-stall gauge into the session drop count
  /// [audioStalls] reports (issue #350). Reset on every [start], so the count is
  /// scoped to the running session.
  final AudioStallTracker _stallTracker = AudioStallTracker(
    updateInterval: engineUpdateInterval,
  );

  /// The live-coding **control plane** (issue #334): decodes `phi.ctl.*` frames
  /// off the injected [BusTap] and routes each to its owning controller —
  /// the production activation of the dispatcher issue #233 built. Constructed
  /// on [start] once every owning controller exists and disposed on [stop] —
  /// and rebuilt around an audio-session restart, because a tap belongs to one
  /// engine session (issue #480). In production the frames arrive through
  /// yse's `Bus.tap`, on the main isolate.
  ControlPlaneDispatcher? _controlPlane;

  /// The engine's log lines (design `docs/design/diagnostics.md` §2) — yse's
  /// `Log.messages` in production, an empty stream on a bare engine. The shell's
  /// log coordinator subscribes and records each line into the unified log;
  /// subscribing replaces yse's own file sink. yse carries no per-message level,
  /// so the level is classified downstream.
  Stream<String> get engineLogMessages => _engineLogSource.messages;

  /// Coordinates the boot and live-switch device rules (design §5, §9.3) over
  /// the gateway, and supervises recovery from a total loss (issue #410). Its
  /// notices flow into [_lastAudioNotice].
  late final AudioDeviceCoordinator _audio = AudioDeviceCoordinator(
    _gateway,
    onNotice: (notice) {
      if (_collectBootNotices) _bootAudioNotices.add(notice);
      _lastAudioNotice.raise(notice);
    },
    recoverySchedule: _audioRecoverySchedule,
  );

  /// The audio settings the next [start] boots onto — see [requestBootAudio].
  AudioSettings _bootAudio = const AudioSettings();

  /// Whether a notice the coordinator raises belongs to [start]'s boot.
  bool _collectBootNotices = false;
  final List<AudioDeviceNotice> _bootAudioNotices = [];

  final NoticeNotifier<AudioDeviceNotice> _lastAudioNotice =
      NoticeNotifier<AudioDeviceNotice>();

  /// The Scene renderer, if one was wired in. `null` in test setups that
  /// don't exercise the Scene surface.
  SceneRenderer? get sceneRenderer => _sceneRenderer;

  PatchLibraryController? _patchLibrary;

  /// The conventional name of the patch seeded when a patcher-enabled project
  /// carries none, so the surface always has one open (the entity-strip analogue
  /// of the demo clip seed).
  static const String _defaultPatchName = 'patch_1';

  /// The editor for the currently-open `patch.` entity (issue #224) — bound to
  /// the reconciler's live native instance for that patch. Created on [start]
  /// when a patcher gateway was injected; throws before that or when no patch is
  /// open. Use [patcherOrNull] when the caller needs to render a fallback.
  PatcherController get patcher {
    final p = _patchLibrary?.openEditor;
    if (p == null) {
      throw StateError(
        'PhiEngine.patcher used before start() or no patch open',
      );
    }
    return p;
  }

  /// Nullable variant of [patcher] — `null` before [start], when no patcher
  /// gateway was injected, or when no patch is open.
  PatcherController? get patcherOrNull => _patchLibrary?.openEditor;

  /// The patcher entity strip's controller — the source of truth for which
  /// `patch.` entity is open, the entity affordances (new / duplicate / rename /
  /// delete / group), and source placement (issue #224). Created on [start] when
  /// a patcher gateway was injected; throws before that.
  PatchLibraryController get patchLibrary {
    final l = _patchLibrary;
    if (l == null) {
      throw StateError(
        'PhiEngine.patchLibrary used before start() or without a patcher gateway',
      );
    }
    return l;
  }

  /// Nullable variant of [patchLibrary]: `null` before [start] and without a
  /// patcher gateway. This, not [patcherOrNull], says whether the patcher runs:
  /// it can run with no patch open (issue #732).
  PatchLibraryController? get patchLibraryOrNull => _patchLibrary;

  /// The placeable buses a patch source can mount onto — master, every track,
  /// group and return (issue #694), and every materialised user strip / group bus
  /// / return of the old mix (issue #224, design §4 role 1).
  /// The patcher placement picker renders these; the reconciler resolves the
  /// chosen [PatchBusOption.address] back to a live channel id.
  ///
  /// No surface calls this by name: [start] hands it to [PatchLibraryController]
  /// as a tear-off and the placement bar reads it back through
  /// [PatchLibraryController.busOptions]. It is live production code reached by
  /// injection, not a dead accessor (issue #407).
  List<PatchBusOption> patchBusOptions() => [
    PatchBusOption(address: _masterAddress, label: 'master'),
    for (final strip in tracks.strips) _trackBusOption(strip),
    for (final entry in _channelsByAddress.entries)
      PatchBusOption(
        address: entry.key,
        label: entry.value.channel.name,
        group: 'mix',
      ),
  ];

  static PatchBusOption _trackBusOption(TrackStrip strip) => PatchBusOption(
    address: strip.address,
    label: strip.address.segments.join('.'),
    group: 'tracks',
  );

  /// The per-entity patch reconciler — the source of truth for which `patch.`
  /// entities are open, their placement, and their running state (issue #220).
  /// Created on [start] when a patcher gateway was injected; throws before that or
  /// when none was wired.
  ///
  /// **An inspection handle, deliberately** (issue #407): the surfaces never
  /// touch the reconciler directly — the placement bar drives it through
  /// [PatchLibraryController.place] / [PatchLibraryController.start] /
  /// [PatchLibraryController.stop], and the engine itself calls it on every
  /// registry sync. This getter is how the engine's own tests read the native
  /// instance ids and open/running state that no surface needs to see. Keep it
  /// zero-logic so there is nothing here to rot.
  PatchReconciler get patches {
    final p = _patchReconciler;
    if (p == null) {
      throw StateError(
        'PhiEngine.patches used before start() or without a patcher gateway',
      );
    }
    return p;
  }

  /// The last patch degradation, or `null`. A placement naming a bus no longer
  /// in the mix leaves the patch unplaced and raises one of these (design §4,
  /// §8), as does a patch whose address is too long to name its native patcher
  /// (issue #452); the shell surfaces it like an [lastAudioNotice]. Notifies on
  /// every degradation, a repeated one too (issue #720).
  ValueListenable<PatchPlacementNotice?> get lastPatchNotice =>
      _lastPatchNotice;

  /// Refresh every open patch's entity payload from its live native dump — the
  /// dump-to-payload step the shell wires to the project's save / autosave hook
  /// (design §3, §8; issue #220). A no-op without a patcher gateway, and it writes
  /// nothing for a patch whose dump is unchanged.
  void flushPatchPayloads() =>
      _patchReconciler?.flushToPayloads(_mixRegistry, _recordCommand);

  StateMachineController? _stateMachine;

  /// The state-machine subsystem. Pure Dart — no gateway, no native
  /// counterpart. Created on [start], disposed on [stop]. Throws before
  /// [start]; use [stateMachineOrNull] for the nullable variant.
  ///
  /// The **assertive** half of the pair (issue #407): the shell always takes the
  /// `OrNull` half because it has to render a fallback, so only callers that
  /// know the engine is started reach for this one. Kept because it is
  /// zero-logic sugar over the same field, not a second code path.
  StateMachineController get stateMachine {
    final s = _stateMachine;
    if (s == null) {
      throw StateError('PhiEngine.stateMachine used before start()');
    }
    return s;
  }

  /// Nullable variant of [stateMachine] — `null` before [start].
  StateMachineController? get stateMachineOrNull => _stateMachine;

  StateTriggerScheduler? _stateTriggers;

  /// The transition trigger behaviour (design state-graph §5, issue #244):
  /// timed schedules on reserved domain-paced clocks, variable watchers on
  /// the runtime registry, and the code-fire seam (`fireTo`). Created on
  /// [start], torn down on [stop]. Throws before [start].
  ///
  /// **An inspection handle, deliberately** (issue #407): nothing above the
  /// engine drives the scheduler by hand — the engine arms it on every state
  /// entry / move and the live-coding control plane fires through
  /// [StateMachineControlPort]. This getter is how the state end-to-end tests
  /// read back what production armed. Keep it zero-logic.
  StateTriggerScheduler get stateTriggers {
    final s = _stateTriggers;
    if (s == null) {
      throw StateError('PhiEngine.stateTriggers used before start()');
    }
    return s;
  }

  /// The journal-free state application engine (design state-graph §4, issue
  /// #243) — applies an entered state's captured slices through the owning
  /// controllers (variables → tempos → mix → clips → slots → on-enter script).
  /// Created on [start], torn down on [stop]; `null` outside that window.
  StateApplicationEngine? _stateApplication;

  /// The evaluator on-enter state scripts run through (issue #243) — owned by
  /// the shell (the Code surface's evaluator) and handed in here so a state's
  /// script and the editor share one interpreter and one `phi` library. While
  /// `null` (the bare default) on-enter scripts skip with a [lastStateNotice].
  ///
  /// Wiring an evaluator also seeds the interpreter's `state.current` readable
  /// (issue #246): the shell hands the evaluator in after [start], so the
  /// [StateCurrentMirror] pushes the live state the moment there is an
  /// interpreter to read it.
  CodeEvaluator? get stateScriptEvaluator => _stateScriptEvaluator;
  set stateScriptEvaluator(CodeEvaluator? value) {
    _stateScriptEvaluator = value;
    if (value != null && _started) {
      _stateCurrentMirror.push(_stateMachine?.activeStateAddress);
    }
  }

  CodeEvaluator? _stateScriptEvaluator;

  /// Mirrors the live state into the interpreter's `phi` name table — the
  /// `state.current` readable (issue #246). Pushes ride the shared
  /// [stateScriptEvaluator]; a live-state change with no evaluator wired is
  /// simply not mirrored (nothing can read it).
  late final StateCurrentMirror _stateCurrentMirror = StateCurrentMirror(
    () => _stateScriptEvaluator,
  );

  /// The listener [start] hangs on the state machine so every live-state
  /// change — an entry, a load's passive re-seed, a rename remapping the live
  /// address — re-pushes `state.current`. Detached on [stop].
  VoidCallback? _stateCurrentListener;

  /// The most recent state-application degradation — a deleted slice referent,
  /// a skipped variable or clip, a missing or failed on-enter script — or
  /// `null`. Surfaced the same way [lastPatchNotice] is (design state-graph
  /// §4, issue #243). Notifies on every degradation, a repeated one too (#720).
  ValueListenable<StateApplicationNotice?> get lastStateNotice =>
      _lastStateNotice;
  final NoticeNotifier<StateApplicationNotice> _lastStateNotice =
      NoticeNotifier<StateApplicationNotice>();

  RuntimeVariableRegistry? _runtimeVariables;

  /// The runtime-variable registry — the store backing the MIDI graph's
  /// `var · name = value` edge guards (issue #78). Pure Dart, like the state
  /// machine; created on [start], disposed on [stop]. Throws before [start];
  /// use [runtimeVariablesOrNull] for the nullable variant — the assertive half
  /// of the pair, kept for the same reason as [stateMachine] (issue #407).
  RuntimeVariableRegistry get runtimeVariables {
    final r = _runtimeVariables;
    if (r == null) {
      throw StateError('PhiEngine.runtimeVariables used before start()');
    }
    return r;
  }

  /// Nullable variant of [runtimeVariables] — `null` before [start].
  RuntimeVariableRegistry? get runtimeVariablesOrNull => _runtimeVariables;

  EngineMidiController? _midi;

  /// The MIDI subsystem — owns the transform chain, its editor, and the
  /// playback playhead. Created on [start] when a [MidiGateway] was injected;
  /// throws before [start] or when no gateway was wired (tests that don't
  /// exercise MIDI playback). Use [midiOrNull] when the caller needs a
  /// fallback — the assertive half of the pair, kept for the same reason as
  /// [stateMachine] (issue #407).
  EngineMidiController get midi {
    final m = _midi;
    if (m == null) {
      throw StateError(
        'PhiEngine.midi used before start() or without a gateway',
      );
    }
    return m;
  }

  /// Nullable variant of [midi] — `null` before [start] *or* when no
  /// [MidiGateway] was injected.
  EngineMidiController? get midiOrNull => _midi;

  MetronomeController? _metronome;

  /// The reserved click voice — a sine synth routed to master (design §4, §8).
  /// Materialised on [start] when a synth gateway is wired; `null` otherwise, so
  /// the click transport runs silently in setups without one (Phase-1 tests).
  MaterialisedSynth? _clickSynth;

  /// The metronome — the click session on a chosen time domain (issue #262).
  /// Created on [start] alongside the MIDI subsystem; throws before [start] or
  /// when no [MidiGateway] was wired. Use [metronomeOrNull] for the nullable
  /// variant — the assertive half of the pair, kept for the same reason as
  /// [stateMachine] (issue #407).
  MetronomeController get metronome {
    final m = _metronome;
    if (m == null) {
      throw StateError(
        'PhiEngine.metronome used before start() or without a MIDI gateway',
      );
    }
    return m;
  }

  /// Nullable variant of [metronome] — `null` before [start] *or* when no
  /// [MidiGateway] was injected.
  MetronomeController? get metronomeOrNull => _metronome;

  /// Lazily materialise the reserved click voice (design §4, §8) the first time
  /// the metronome is enabled — a sine synth on the reserved click channel,
  /// routed to master like any voice. Materialised on demand (not at [start]) so
  /// a project that never clicks pays nothing and the racks stay untouched.
  /// Returns `null` (the click then runs silently) before [start], without a
  /// synth gateway, or without the MIDI subsystem. Disposed on [stop].
  MaterialisedSynth? _ensureClickSynth() {
    if (_clickSynth != null) return _clickSynth;
    final sg = _synthGateway;
    if (!_started || sg == null || _midi == null) return null;
    return _clickSynth = sg.materialiseSynth(
      const SineSynth(voiceCount: 2),
      channel: MetronomeController.clickSynthChannel,
    )..bindToBus(null); // master
  }

  /// Panic — one unmissable, idempotent stop-everything (issue #264, design
  /// `docs/design/midi-recording.md` §6). The status-bar button, the palette
  /// command and the permanent shortcut all route here. It:
  ///
  /// 1. stops every playing clip session (each rewinds; an armed take ends but
  ///    **keeps its notes** — authored content) and clears pending scene spawns;
  /// 2. all-notes-off the MIDI output port and every materialised synth — the
  ///    voice synths (through the MIDI subsystem) and the reserved click voice;
  ///    and
  /// 3. stops the click and every track, ends the recording on a track (its notes
  ///    stay), and releases the notes of the tracks' instruments.
  ///
  /// Safe to mash: every underlying call is idempotent, so a second panic changes
  /// nothing. A no-op before [start].
  void panic() {
    if (!_started) return;
    // Sessions + armed take + voice synths + MIDI-out port + scene agents.
    // `null` in setups without a MIDI gateway (the click voice is handled below).
    _midi?.panic();
    // Stop the click, then release the reserved click voice outright — it is a
    // materialised synth too, so it gets the same all-notes-off safety net.
    _metronome?.setEnabled(false);
    _clickSynth?.allNotesOff();
    tracks.panic();
  }

  Timer? _telemetryTimer;
  final StreamController<EngineTelemetry> _telemetry =
      StreamController<EngineTelemetry>.broadcast();
  final ValueNotifier<bool> _testSignal = ValueNotifier<bool>(false);

  /// The master strip's user-set level and mute. Plain fields, not notifiers:
  /// the shell holds the truth in [SessionState] and pushes it down here, so
  /// nothing above the façade observes the engine's own copy (issue #407).
  double _masterVolume = 1;
  bool _masterMuted = false;

  final MixerChannel _masterChannel = MixerChannel.master();

  /// The mix source of truth (design §8). Defaults to a private empty registry
  /// the engine owns until [bindProject] hands it the project's registry.
  ProjectRegistry _mixRegistry = ProjectRegistry();
  bool _ownsMixRegistry = true;

  /// Forwards the bound registry's lifecycle events to the [RegistryMirror]
  /// seam (design §8). Rebound alongside [_mixRegistry] on every [bindProject].
  final RegistryMirrorBinder _mirrorBinder;

  /// Records structural channel commands (create/remove) for dirty-tracking and
  /// the recovery journal — wired to `ProjectController.recordCommand`. `null`
  /// for a bare engine, which then makes registry edits without journaling them.
  void Function(ProjectCommand)? _recordCommand;

  /// Publishes the live MIDI clip's edits into its `clip.` registry entity
  /// (issue #135). Created when the MIDI subsystem starts, re-bound alongside the
  /// channel registry on every [bindProject]. `null` without a MIDI subsystem.
  ClipRegistryPublisher? _clipPublisher;

  /// The catalogue a persisted `clip.` document's live-coded [CustomTransform]s
  /// re-link against when the engine adopts the clip on [bindProject] (issue
  /// #139). Held as a bare reference — the shell owns it — refreshed on every
  /// bind. `null` decodes customs to passthrough stubs (the default project has
  /// none).
  CustomTransformRegistry? _clipCustomTransforms;

  /// The live channel materialised for each `mix.` node (strip, group bus, or
  /// return), keyed by address so a re-sync preserves channel identity (and its
  /// live volume/peak). Groups are buses (a `mix.` group *is* a channel, design
  /// §3); returns sit outside the tree (design §4).
  final Map<EntityAddress, _MaterialisedChannel> _channelsByAddress = {};

  /// The conventional address of the master bus (master is implicit — not a
  /// registry entity — so a patch placement onto it resolves specially).
  static final EntityAddress _masterAddress = EntityAddress(
    kind: RegistryKinds.mix,
    segments: const ['master'],
  );

  /// Reconciles the live racks — synths per internal `voice.`, insert chains per
  /// `mix.` bus — against the registry, in step with the channel sync (issue
  /// #208). `null` when no synth/fx gateway was injected (Phase-1 tests that
  /// don't exercise voices): voice/fx materialisation then no-ops. Created on
  /// [start], torn down with the channels, disposed on [stop].
  RackMaterialiser? _racks;

  /// The project's tracks as they sound (issue #686). Empty before [start]. The
  /// Tracks surface reads its strips here.
  late final LiveTracks tracks = LiveTracks(
    gateway: _gateway,
    synthGateway: _synthGateway,
    fxGateway: _fxGateway,
    midiGateway: _midiGateway,
    patchInstanceId: _trackPatchInstance,
    clockOf: (domain) => _domainClocks?.clockOf(domain),
    stage: () => _midi,
    customTransforms: () => _clipCustomTransforms,
    bufferSeconds: () {
      final rate = _gateway.activeSampleRate;
      return rate > 0 ? _gateway.activeBufferSize / rate : 0;
    },
    countInBars: () => _midi?.countIn.bars ?? 0,
  )..clickGuide.addListener(_followClickGuide);

  /// The metronome counts along with the armed track.
  void _followClickGuide() => _metronome?.guide = tracks.clickGuide.value;

  /// [_livePatchInstance] for an effect on a track, or `null` when the old mix
  /// has the patch as an insert: one patch cannot process two buses. An undo on
  /// the Tracks surface can bring back a device whose patch went to the mix.
  int? _trackPatchInstance(EntityAddress patch) =>
      PatchEffects(_mixRegistry).mixPlaceOf(patch) == null
      ? _livePatchInstance(patch)
      : null;

  /// The native patcher an effect made from the `patch.` at [patch] borrows
  /// (issue #225), or `null`. `null` too once the patch has left the project: its
  /// patcher is freed at the end of the sync, so no chain may link it any more.
  int? _livePatchInstance(EntityAddress patch) =>
      _mixRegistry.entityAt(patch) == null
      ? null
      : _patchReconciler?.instanceIdOf(patch);

  /// Reconciles the live native patchers — one per open `patch.` entity — against
  /// the registry, in step with the channel sync so a placement bus resolves to a
  /// live channel (issue #220). `null` when no patcher gateway was injected
  /// (Phase-1 tests): patch materialisation then no-ops. Created on [start], torn
  /// down with the channels, disposed on [stop].
  PatchReconciler? _patchReconciler;

  /// One engine clock per `domain.` entity, named by its address, for patches
  /// to follow (issue #529). `null` when no patcher gateway was injected.
  /// Created on [start], released around an audio-session restart and on
  /// [stop].
  DomainClockPublisher? _domainClocks;

  /// The published clock name a patch uses to follow the `domain.` entity at
  /// [domain] — its address, e.g. `domain.drum` (issue #529).
  String domainClockName(EntityAddress domain) =>
      DomainClockPublisher.clockNameFor(domain);

  /// The `domain.` entities of the bound registry that carry a [TimeDomain].
  Iterable<EntityAddress> _domainAddresses() sync* {
    for (final node in _mixRegistry.childrenOfKind(RegistryKinds.domain)) {
      if (node is RegistryEntity && node.payload is TimeDomain) {
        yield EntityAddress(kind: RegistryKinds.domain, segments: [node.name]);
      }
    }
  }

  /// The tempo the `domain.` entity at [domain] is *played* at — its
  /// effective tempo (a state's live override over the authored BPM) bent by
  /// the tempo fader, the rate a clip subscribed to it runs at. `null` when no
  /// such domain exists. What its published clock runs at (issue #529).
  double? _playedDomainTempo(EntityAddress domain) {
    final tempo = _effectiveDomainTempo(domain);
    if (tempo == null) return null;
    return _midi?.tempoSources.apply(tempo) ?? tempo;
  }

  void _syncDomainClocks() => _domainClocks?.sync();

  /// The last patch source-placement degradation (a stale placement bus), or
  /// `null` — surfaced the same way [lastAudioNotice] is (design §4, §8).
  final NoticeNotifier<PatchPlacementNotice> _lastPatchNotice =
      NoticeNotifier<PatchPlacementNotice>();

  /// The materialised **non-return** channels (strips + group buses) in tree
  /// pre-order — rebuilt on every sync. Returns are excluded (their own section
  /// lands with the surface work, #170); master is implicit.
  final List<MixerChannel> _userChannels = [];
  final ValueNotifier<List<MixerChannel>> _channels =
      ValueNotifier<List<MixerChannel>>(const []);

  /// The materialised non-return channels shaped as a **tree** (groups carrying
  /// their children), rebuilt on every sync — the grouped rack the Mix surface
  /// renders (design §7). A parallel view of [_channels]; the flat list stays
  /// for the header count and for callers that don't care about nesting.
  final ValueNotifier<List<MixTreeNode>> _mixTree =
      ValueNotifier<List<MixTreeNode>>(const []);

  /// The materialised **return** buses in tree order — the aux buses beside
  /// master (design §4), rebuilt on every sync. Kept apart from [_channels] so
  /// the rack renders strips + groups while the returns section (#170) renders
  /// these.
  final ValueNotifier<List<MixerChannel>> _returns =
      ValueNotifier<List<MixerChannel>>(const []);
  int _voiceCursor = 1;

  /// The (channel, slot) whose send level is mid-drag, or `null` when no send
  /// gesture is live. Mirrors [_volumeGestureChannel] for aux sends (design §4):
  /// while set, [setChannelSendLevel] rams the gateway every tick but defers the
  /// journal write, so a send-level drag emits one `mix.` payload command on
  /// [endSendLevelGesture].
  ({EntityAddress address, int slot})? _sendGesture;

  /// The latest level pushed during the live [_sendGesture], persisted when the
  /// gesture ends.
  double _sendGestureLevel = 1.0;

  /// The channel whose fader is mid-drag, or `null` when no volume gesture is
  /// live. While set, [setChannelVolume] mutates transient state (the live
  /// `MixerChannel` + the gateway) freely but defers the journal write, so a
  /// drag emits **one** `mix.` payload command on [endChannelVolumeGesture]
  /// rather than one per tick (design §6, the gesture-coalescing seam).
  MixerChannel? _volumeGestureChannel;

  bool _started = false;

  /// Whether [start] has been called and [stop] has not.
  bool get isStarted => _started;

  /// Live broadcast of engine telemetry. Listeners receive a new snapshot
  /// every [_telemetryInterval] while the engine is running.
  Stream<EngineTelemetry> get telemetry => _telemetry.stream;

  /// Tick stream that fires on every MIDI input event the engine sees.
  /// Bottom status uses this to flash the MIDI activity dot.
  Stream<void> get midiActivity => _gateway.midiActivity;

  /// Test-signal toggle. Observable so widgets can reflect the armed state.
  ValueListenable<bool> get testSignal => _testSignal;

  /// The master mixer channel. Always present, never destroyed. Mute and
  /// solo on the master are no-ops by design — there is nothing to mix
  /// against it.
  MixerChannel get masterChannel => _masterChannel;

  /// Live list of user channels (master excluded). Fires when channels are
  /// added or removed; per-channel state changes (volume, mute, solo, peak)
  /// fire on the individual [MixerChannel] instead.
  ValueListenable<List<MixerChannel>> get channels => _channels;

  /// The materialised non-return channels as a tree (groups nesting their
  /// children) — the source the Mix surface renders its grouped rack from
  /// (design §7). Fires on every structural re-sync (add / remove / move /
  /// reorder); per-channel state changes fire on the individual [MixerChannel].
  ValueListenable<List<MixTreeNode>> get mixTree => _mixTree;

  /// Live list of return buses (design §4) — the aux buses beside master. Fires
  /// when returns are added or removed; per-return state changes fire on the
  /// individual [MixerChannel].
  ValueListenable<List<MixerChannel>> get returns => _returns;

  /// The registry the engine currently syncs its channels from — its own private
  /// one until [bindProject] rebinds it.
  ProjectRegistry get mixRegistry => _mixRegistry;

  /// Points the engine at the project's [registry] as the channel source of
  /// truth, recording structural channel commands through [recordCommand]
  /// (design §8). Channels materialised from the previous registry are torn down
  /// and rebuilt from [registry] — so opening a project re-creates its saved
  /// strips, and starting a new one clears them. The registry's `clip.` document
  /// is adopted into the live MIDI session (issue #139), so opening a project
  /// also restores its edited clip rather than the boot default. [customTransforms]
  /// is the catalogue that clip's live-coded transforms re-link against. Idempotent
  /// when [registry] is already bound (it only refreshes [recordCommand] and
  /// [customTransforms]).
  void bindProject(
    ProjectRegistry registry, {
    void Function(ProjectCommand)? recordCommand,
    CustomTransformRegistry? customTransforms,
  }) {
    if (identical(registry, _mixRegistry)) {
      _recordCommand = recordCommand;
      _clipCustomTransforms = customTransforms;
      _clipPublisher?.updateRecordCommand(recordCommand);
      _stateMachine?.rebind(registry: registry, recordCommand: recordCommand);
      return;
    }
    // What is being recorded belongs to the project that goes.
    tracks.recorder.abandon();
    _mixRegistry.removeListener(_syncChannelsFromRegistry);
    if (_ownsMixRegistry) _mixRegistry.dispose();
    _mixRegistry = registry;
    _ownsMixRegistry = false;
    _recordCommand = recordCommand;
    _clipCustomTransforms = customTransforms;
    _mixRegistry.addListener(_syncChannelsFromRegistry);
    _mirrorBinder.bind(_mixRegistry);
    // The new tree wholesale replaces the old one — push a full sync so the
    // Python name table matches it, rather than leaking the previous project's
    // names (design §3, issue #231). The incremental event stream keeps it in
    // step from here.
    _mirrorBinder.resync();
    // A new project's domains are new domains, even under the old names: drop
    // the old project's clocks so the channel sync below publishes fresh ones
    // that count from this project's opening (issue #529).
    _domainClocks?.release();
    _teardownChannels();
    tracks.clear();
    _syncChannelsFromRegistry();
    // Re-point the state machine at the project's `state.` namespace (issue
    // #241): the canvas re-renders from the new registry and the live state
    // re-seeds from its first state.
    _stateMachine?.rebind(registry: registry, recordCommand: recordCommand);
    // The previous performance's armed triggers die with it too (issue #244):
    // a timed schedule from the old project must never fire into the new
    // one's addresses, and the new live state re-seeds passively (not an
    // entry), so nothing re-arms until the performer enters a state.
    _stateTriggers?.cancelAll();
    // The previous performance's live tempo overrides (a fired state's tempos
    // slice, issue #243) die with it — the new project runs on its authored
    // domain tempos until one of *its* states applies.
    _midi?.clearDomainTempoOverrides();
    _syncDomainClocks();
    _adoptClipAndRebindPublisher();
    // Rebind the patcher entity strip to the new project's `patch.` namespace,
    // seeding a default patch when it carries none, and open the first (issue
    // #224). No-op before [start] (no reconciler yet — start runs it once).
    _setupPatchLibrary();
    // The new project brings its own `domain.` entities — refresh the metronome's
    // picker and re-pace a running click against them (issue #262).
    _metronome?.refreshDomains();
  }

  /// Points the engine at the open project's `.phi` folder [projectDirectory],
  /// or, for `null` (a project that was never saved), back at the engine's own
  /// rules. The shell calls this whenever the project's location changes: an
  /// open, a Save As, a New.
  ///
  /// - The files the project's patches read and write land in its `files/`
  ///   subfolder (issue #566). Takes effect at once for every open patch, and
  ///   holds for the patches rebuilt after an audio-session restart.
  /// - The synths' project-relative asset refs (FM banks, SFZ instruments,
  ///   samples under `assets/`) resolve against the folder, not the process's
  ///   working directory (issue #576). The project controller moves the
  ///   location before it hands over a newly opened registry, so the voices of
  ///   the project being opened already materialise against it.
  ///
  /// Each half is a no-op without its gateway.
  void setProjectFolder(String? projectDirectory) {
    _patcherGateway?.fileFolder = projectDirectory == null
        ? null
        : PatchFilePath.folderIn(projectDirectory);
    _synthGateway?.projectFolder = projectDirectory;
  }

  /// Adopt the bound registry's `clip.` document into the live MIDI objects, then
  /// (re)bind the clip-edit publisher (issue #139). The publisher is detached
  /// **before** adoption so the in-place mutations that replay the loaded clip
  /// never publish back as spurious edits, and re-bound **after** so it seeds its
  /// de-dupe baseline from the adopted state. No-op without a MIDI subsystem (a
  /// [bindProject] before [start] — [start] runs this once the subsystem exists).
  void _adoptClipAndRebindPublisher() {
    final midi = _midi;
    if (midi == null) return;
    _clipPublisher?.unbind();
    _adoptClipDocument(midi);
    _rebindClipPublisher();
  }

  /// Decode the bound registry's first `clip.` entity into a [ClipDocument] and
  /// adopt it into [midi]'s live clip objects (issue #139). Re-resolves domain
  /// subscriptions against the project's `domain.` entities and re-links custom
  /// transforms against [_clipCustomTransforms], both through the decoding codec.
  /// No-op when the registry carries no clip (or an undecodable payload).
  void _adoptClipDocument(EngineMidiController midi) {
    final address = _clipAddressIn(_mixRegistry);
    if (address == null) return;
    final document = _clipDocumentAt(address);
    if (document == null) return;
    // Adopt into the edited session in place *and* reconcile that session to the
    // clip's address (issue #197): the boot session (keyed `null`) is promoted to
    // this first clip, so a later panel selection of it reuses the same session,
    // and the publisher — which follows the edited session's address — has an
    // entity to publish into.
    midi.adoptDocumentAsEdited(address, document);
  }

  /// Decode the [ClipDocument] stored at [address], re-resolving domain
  /// subscriptions and custom transforms through the decoding codec — or
  /// `null` when no clip entity with a decodable document sits there.
  ClipDocument? _clipDocumentAt(EntityAddress address) {
    final payload = _mixRegistry.entityAt(address)?.payload;
    if (payload is ClipDocument) return payload;
    if (payload is! Map) return null;
    return ClipDocument.fromJson(
      payload.cast<String, Object?>(),
      transformCodec: MidiTransformCodec(
        customRegistry: _clipCustomTransforms,
        timeDomains: _sessionTimeDomains(),
      ),
    );
  }

  /// Run the entered [state] through the application engine (issue #243): its
  /// slices resolved against the current registry (dangling referents dropped
  /// and surfaced) and its on-enter script reference, applied journal-free.
  /// Fire-and-forget — the script evaluation is async, but the performance
  /// never waits on it.
  void _applyEnteredState(EntityAddress state) {
    final sm = _stateMachine;
    final application = _stateApplication;
    if (sm == null || application == null) return;
    unawaited(
      application.enterState(
        state: state,
        resolution: sm.resolveSlicesOf(state),
        onEnter: sm.documentOf(state)?.onEnter,
      ),
    );
  }

  /// Bring the captured clip [entry] to play (issue #243): reuse its open
  /// session or open one from its stored document, refresh the captured loop
  /// flag, and start it (a no-op when already playing — it keeps sounding).
  /// Returns `false` when the clip could not be started — no MIDI subsystem,
  /// or no decodable document to open a session from.
  bool _playSliceClip(ClipSliceEntry entry) {
    final midi = _midi;
    if (midi == null) return false;
    if (midi.sessionFor(entry.clip) == null) {
      final document = _clipDocumentAt(entry.clip);
      if (document == null) return false;
      midi.ensureSession(entry.clip, document);
    }
    midi.setSessionLoop(entry.clip, entry.loop);
    midi.playSession(entry.clip);
    return true;
  }

  /// Lay a live tempo override of [bpm] over the `domain.` entity at [domain] —
  /// the clock-binding half of a state's tempos slice (issue #243) *and* the
  /// receiving end of the control plane's `domain.<d>.tempo` set (issue #334).
  /// Journal-free: the playing sessions subscribed to the domain re-pace their
  /// clocks at once, a running metronome click bound to it re-paces too (issue
  /// #331), and the authored `domain.` payload is untouched. Shared by the
  /// state-slice applier and the [DomainTempoControlPort] so both apply through
  /// exactly one seam.
  void _applyDomainTempo(EntityAddress domain, double bpm) {
    _midi?.applyDomainTempo(domain, bpm);
    _metronome?.applyTempo();
    _syncDomainClocks();
  }

  /// The current effective tempo of the `domain.` entity at [domain] — a live
  /// performance override (a fired state's tempos slice, issue #243) over the
  /// authored payload BPM — or `null` when no such domain exists. What timed
  /// transition schedules pace their reserved clocks from (issue #244).
  double? _effectiveDomainTempo(EntityAddress domain) {
    final override = _midi?.domainTempoOverride(domain.name);
    if (override != null) return override;
    final payload = _mixRegistry.entityAt(domain)?.payload;
    return payload is TimeDomain ? payload.tempo : null;
  }

  /// The stored source of the `code.` entity at [address], or `null` when no
  /// script sits there — the on-enter missing-reference seam (issue #243).
  String? _codeSourceAt(EntityAddress address) {
    final payload = _mixRegistry.entityAt(address)?.payload;
    if (payload is CodeScript) return payload.source;
    if (payload is Map) {
      return CodeScript.fromJson(payload.cast<String, Object?>()).source;
    }
    return null;
  }

  /// Seed the default `intro → verse` state pair (design state-graph §3)
  /// into the engine's own scratch registry when it carries no states yet.
  /// A bound project registry is never seeded here.
  void _seedDefaultStatesIfUnbound() {
    if (!_ownsMixRegistry) return;
    if (_mixRegistry.childrenOfKind(RegistryKinds.state).isNotEmpty) return;
    _mixRegistry
      ..createEntity(introStateAddress, payload: introStateDocument())
      ..createEntity(verseStateAddress, payload: verseStateDocument());
  }

  /// The session time-domain registry, materialised from the bound registry's
  /// top-level `domain.` entities — what a persisted `DomainSubscriptionTransform`
  /// re-resolves its name against when a clip is adopted (issue #139).
  TimeDomainRegistry _sessionTimeDomains() {
    final domains = <TimeDomain>[];
    for (final node in _mixRegistry.childrenOfKind(RegistryKinds.domain)) {
      if (node is! RegistryEntity) continue;
      final payload = node.payload;
      if (payload is TimeDomain) domains.add(payload);
    }
    return TimeDomainRegistry(domains);
  }

  /// (Re)binds the clip-edit publisher to the bound registry's `clip.` entity so
  /// piano-roll / chain / graph edits persist (issue #135). No-op without a MIDI
  /// subsystem or a clip entity to publish into. Created lazily against the live
  /// [EngineMidiController]'s clip objects, which are stable for its lifetime.
  void _rebindClipPublisher() {
    final midi = _midi;
    if (midi == null) return;
    _clipPublisher ??= ClipRegistryPublisher(
      // The loop flag lives in the payload but is carried by none of the
      // observed listenables (issue #190); read it live off the edited session
      // and re-publish on toggle.
      loop: () => midi.loop,
    );
    // Follow the edited session (issue #197): a library selection swaps it, so the
    // publisher must move its listeners and its bound `clip.` address to the newly
    // edited clip. The loop toggle republishes through the same publisher.
    midi.onEditedLoopChanged = _clipPublisher!.republish;
    midi.onEditedSessionChanged = _bindClipPublisherToEdited;
    _bindClipPublisherToEdited();
  }

  /// Bind the clip publisher to the **edited** session's live objects and its
  /// `clip.` address (issue #197). Called on project open and whenever a library
  /// selection swaps the edited session. Leaves the publisher unbound when the
  /// edited session has no address (the boot session before any clip is adopted).
  void _bindClipPublisherToEdited() {
    final midi = _midi;
    final publisher = _clipPublisher;
    if (midi == null || publisher == null) return;
    publisher.bind(
      registry: _mixRegistry,
      chain: midi.chain,
      editor: midi.editor,
      graphController: midi.graphController,
      clipAddress: midi.editedSession.address,
      recordCommand: _recordCommand,
    );
  }

  /// The address of the first top-level `clip.` entity in [registry], or `null`
  /// when none exists — the clip the publisher writes edits back to (the seed
  /// creates exactly one, `clip.phrase_a`).
  EntityAddress? _clipAddressIn(ProjectRegistry registry) {
    for (final node in registry.childrenOfKind(RegistryKinds.clip)) {
      if (node is RegistryEntity) {
        return EntityAddress(kind: RegistryKinds.clip, segments: [node.name]);
      }
    }
    return null;
  }

  /// Initialise the engine, start the update loop, begin emitting telemetry.
  ///
  /// Brings audio up straight on the device [requestBootAudio] named — the
  /// stored one — or the platform default when none was requested (design §4,
  /// §5, issue #449), with Phi — not the engine — supervising recovery if it
  /// ever goes away (issue #410). A missing or refusing stored device falls
  /// back to the default with a [lastAudioNotice]; the notices raised here are
  /// kept in [bootAudioNotices] for a shell that mounts afterwards.
  ///
  /// Throws a [StateError] while a [stop] is still closing the old session.
  void start() {
    if (_started) return;
    if (_stopping != null) {
      throw StateError('PhiEngine.start: await the running stop() first');
    }
    _bootAudioNotices.clear();
    _collectBootNotices = true;
    try {
      _audio.boot(_bootAudio);
    } finally {
      _collectBootNotices = false;
    }
    _liveCodeLibrary.load();
    // Patcher subsystem is optional — tests that don't inject a
    // PatcherGateway get an engine without a patcher (engine.patcher throws).
    // When wired, the native patchers are created per `patch.` entity by the
    // [PatchReconciler] (below) as it syncs, and the editor binds to the open
    // entity's instance through the [PatchLibraryController] (issue #224).
    final pg = _patcherGateway;
    // The default `intro → verse` state pair was seeded into the scratch
    // registry at construction (never into a bound project registry); the
    // controller fronts whichever registry is bound now.
    final sm = StateMachineController(
      registry: _mixRegistry,
      recordCommand: _recordCommand,
    );
    _stateMachine = sm;
    // Rename = refactor reaches the live MIDI graphs too (issue #241): when a
    // `state.` entity moves, repoint every open session's guard edges so a
    // state-guarded branch keeps routing — the stored clip follows through
    // the edited session's registry publisher.
    sm.onStateMoved = (from, to) {
      _midi?.repointStateGuards(from, to);
      // The armed trigger references follow too (issue #244): a rename
      // mid-count keeps the count, a rename mid-watch keeps the watch.
      _stateTriggers?.onStateMoved(from, to);
    };
    // Mirror the live state into the interpreter's `state.current` (issue
    // #246) on every controller change — an entry, a load's passive re-seed,
    // a rename remapping the live address. The controller notifies *before*
    // it publishes an entry through [onStateEntered], so the push enters the
    // shared evaluator's queue ahead of the entered state's on-enter script.
    void currentListener() => _stateCurrentMirror.push(sm.activeStateAddress);
    _stateCurrentListener = currentListener;
    sm.addListener(currentListener);
    final rv = RuntimeVariableRegistry();
    _runtimeVariables = rv;
    // MIDI subsystem is optional — tests that don't inject a MidiGateway get
    // an engine without a player (engine.midi throws). When wired, it owns
    // the demo chain + its editor so playback and the piano-roll editor
    // share one source clip.
    final mg = _midiGateway;
    if (mg != null) {
      _midi =
          EngineMidiController(
              chain: defaultDemoChain(),
              gateway: mg,
              // The state machine drives the graph's live evaluation context, so a
              // graph clip's state-guarded branch re-routes the sounding notes as the
              // live state flips (issue #77).
              stateMachine: sm,
              // The runtime-variable registry drives the graph's other context
              // source, so a `var · mode = lead` branch re-routes as the performance
              // moves the variable (issue #78).
              runtimeVariables: rv,
              // The Scene renderer doubles as the agent sink (issue #37): playing a
              // clip whose chain has an active AgentSpawnTransform populates the 3D
              // Scene. `null` when no renderer is wired — spawning just no-ops.
              agentSink: _sceneRenderer,
            )
            ..frameClient = tracks
            ..outputUser = tracks.players;
      // The metronome (issue #262): a click session on a chosen `domain.` entity,
      // paced from its tempo (the session tempo when none is bound). Built on the
      // same transport machinery as clips, on its own reserved clock. The
      // reserved click voice ([_clickSynth]) is materialised below once the synth
      // gateway is known; the controller reads it lazily when the click runs.
      _metronome = MetronomeController(
        gateway: mg,
        domains: _sessionTimeDomains,
        sessionTempo: () => _midi?.sessionBpm ?? 120,
        clickSynth: _ensureClickSynth,
        // A state application can override the bound domain's tempo (issue
        // #331): the click reads the same live override the subscribed clip
        // sessions do, so firing a state that re-tempos the domain re-paces the
        // click too — and it falls back to the authored tempo when the
        // overrides clear (project swap).
        domainTempoOverride: (name) => _midi?.domainTempoOverride(name),
      )..guide = tracks.clickGuide.value;
    }
    // Capture-from-live (design state-graph §4, issue #242): the state machine
    // reads each slice category off its owning controller through this source —
    // the playing clip sessions, the track players, the materialised mix tree
    // and the track strips, the runtime variables, and the bound registry's
    // `domain.` tempos. Closures read the live fields, so a project swap
    // (bindRegistry) needs no rewiring; without a MIDI gateway the clips
    // category simply captures empty.
    sm.sliceSource = EngineStateSliceSource(
      playingClips: () => _midi?.playingClipEntries ?? const [],
      trackStrips: () => tracks.strips,
      playingSlot: (track) => tracks.players.at(track)?.playing,
      mixNodes: () => _mixTree.value,
      variables: () => rv,
      registry: () => _mixRegistry,
    );
    // The application engine (design state-graph §4, issue #243): entering a
    // state applies its captured slices through the owning controllers in
    // fixed order — variables → tempos → mix → clips → slots → on-enter script.
    // Application is performance, not authorship: mix levels apply live
    // (never persisted), tempos as clock-binding overrides, clips through the
    // sessions — nothing journals, so recovery replays land on the authored
    // state (§8 decision 2). Degradations surface on [lastStateNotice].
    _stateApplication = StateApplicationEngine(
      applier: EngineStateSliceApplier(
        variables: () => rv,
        domainTempo: _applyDomainTempo,
        mixLevel: applyLiveBusLevel,
        playingClips: () => _midi?.playingClipEntries ?? const [],
        playClip: _playSliceClip,
        stopClip: (clip) => _midi?.stopSession(clip),
        matchSlots: tracks.players.match,
      ),
      evaluator: () => stateScriptEvaluator,
      scriptSourceOf: _codeSourceAt,
      onNotice: _lastStateNotice.raise,
    );
    // The trigger behaviour (design state-graph §5, issue #244): timed
    // transitions count on reserved clocks paced from their `domain.` entity's
    // effective tempo, variable transitions watch the runtime registry, and
    // `fireTo` is the control plane's `state.fire` seam. Degradations surface
    // on [lastStateNotice] exactly like the application engine's.
    _stateTriggers = StateTriggerScheduler(
      stateMachine: sm,
      variables: rv,
      createTransport: mg == null
          ? null
          : ({required String clockName, required double tempo}) =>
                mg.createTransport(clockName: clockName, tempo: tempo),
      domainTempo: _effectiveDomainTempo,
      onNotice: _lastStateNotice.raise,
    );
    // Entering a state applies its slices *and* arms its outbound timed
    // triggers — application first, so a tempos slice is already live when
    // the entry beat is captured on the domain clock.
    sm.onStateEntered = (state) {
      _applyEnteredState(state);
      _stateTriggers?.onStateEntered(state);
    };
    // Activate the live-coding control plane over the engine's bus tap (issue
    // #334): every owning controller now exists, so construct the dispatcher
    // #233 built and hand it the *real* ports — state fires through the trigger
    // scheduler, `var` assignments into the runtime registry, `domain.<d>.tempo`
    // as the same live override the state-slice application uses, clip verbs
    // onto the session manager (opening a clip from the registry when none is
    // open yet), voice notes through the racks audition path, and fx param sets
    // onto the live insert-effect handles, unjournaled (issue #348). Every
    // degradation is a
    // notice, never a crash. In production the frames come through the
    // gateway's real `Bus.tap` (issue #480).
    _controlPlane = _buildControlPlane();
    // The rack materialiser (issue #208) reconciles synths per internal voice
    // and insert chains per bus, then hands the live voice table + synth map to
    // the MIDI controller so sessions flatten + connect by routed voice. It runs
    // at the tail of every channel sync (bus ids must exist first). Only wired
    // when both gateways were injected *and* the MIDI subsystem exists (the
    // voice table has no consumer without it).
    final sg = _synthGateway;
    final fg = _fxGateway;
    final midi = _midi;
    if (sg != null && fg != null && midi != null) {
      _racks = RackMaterialiser(
        synthGateway: sg,
        fxGateway: fg,
        busChannelId: (bus) => _channelsByAddress[bus]?.channel.id,
        onVoicesChanged: midi.bindVoices,
        patchInstanceId: _livePatchInstance,
      );
    }
    // Reconcile per-entity patchers the same way (issue #220): one native patcher
    // per `patch.` entity (its dump parsed on open), the source placement resolved
    // against the live mix. Runs at the tail of every channel sync (bus ids must
    // exist first). Only wired when a patcher gateway was injected.
    if (pg != null) {
      _patchReconciler = PatchReconciler(
        gateway: pg,
        resolveBus: _resolvePatchBus,
        onNotice: _lastPatchNotice.raise,
      );
      // The time domains' clocks for patches to follow (issue #529). Synced
      // at the head of every channel sync — before the reconciler creates
      // any patch, so a patch object naming `domain.drum` finds Phi's clock
      // rather than making one of its own — and whenever a played tempo
      // moves (a state override, the tempo fader).
      _domainClocks = DomainClockPublisher(
        publish: (name, tempo) => pg.publishClock(name, tempo: tempo),
        domains: _domainAddresses,
        tempoOf: _playedDomainTempo,
      );
      _midi?.tempoSources.addListener(_syncDomainClocks);
    }
    // Explicit rather than defaulted: the stall tracker derives its threshold
    // from this exact period, so the two must not drift (issue #350).
    _gateway.startUpdateTimer(engineUpdateInterval);
    // The drop count is scoped to the running session — a stop → start begins
    // from zero rather than carrying the previous device's stalls forward.
    _stallTracker.reset();
    _sceneRenderer?.init();
    // Note: `mountAsSound` is *not* called here. The patcher is empty at
    // start, and `Sound.fromPatcher` on an empty patcher crashes the audio
    // thread (it reads `~dac` on every callback). The surface mounts after
    // it has seeded a `~dac`.
    _telemetryTimer = Timer.periodic(_telemetryInterval, _emit);
    _started = true;
    // Push the master gain down; never read it back (issue #402).
    //
    // `RealYseGateway.masterVolume` reads `Channel.master.volume`, which is the
    // *interface-side* mirror `YSE::channel::volume` — written only by
    // `setVolume()` ("only used for getVolume"), on an object with **process**
    // lifetime, because the master channel is a plain member of the singleton
    // `CHANNEL::managerObject`. Nothing in `System::close()`, `init()` or
    // `createGlobal()` ever resets it.
    //
    // The gain that is actually applied lives on the *implementation*, which
    // `close()` destroys and `init()` re-creates at unity
    // (`newVolume(1.f), lastVolume(1.f)`) with no VOLUME message replayed. So
    // across a stop → start the engine mixes at 1.0 while the getter still
    // answers the last value set: seeding the listenable from it produced a
    // fader that agreed with neither the performer nor the engine, and left the
    // master silently back at full. Worse, the getter reports the *effective*
    // volume, so restarting while master-muted would have written 0.0 into the
    // remembered user volume and lost it.
    //
    // Phi already holds the truth — `_masterVolume` / `_masterMuted` survive a
    // stop, and the project restores them — so re-assert it onto the fresh
    // master channel instead. On a first start this writes the unity the engine
    // was already at, which is exactly right.
    _pushMasterEffective();
    // Materialise any channels the bound registry already holds (e.g. a project
    // restored before start, or a re-start after stop). No-op for the default
    // empty registry.
    _syncChannelsFromRegistry();
    // Now the MIDI subsystem exists, adopt whatever clip the bound registry
    // carries and wire the clip-edit publisher (bindProject may have run before
    // start). A no-op for the default empty registry.
    _adoptClipAndRebindPublisher();
    // Set up the patcher entity strip (issue #224): seed a default patch when the
    // project carries none, build the library controller, and open the first
    // patch so the surface has an editor. No-op without a patcher gateway.
    _setupPatchLibrary();
    // Refresh the metronome picker against whatever `domain.` entities the bound
    // registry carries (bindProject may have run before start, issue #262).
    _metronome?.refreshDomains();
    // Boot / re-init full sync (design §3, issue #231): the embedded interpreter
    // is (re)ready here — on the first start, and again after a stop → start
    // re-inits the `System` and blanks its Python — so push the whole tree at the
    // mirror to repopulate the name table. A no-op for the production
    // `NoOpRegistryMirror`; the live-coding shell wiring hangs a real mirror here.
    _mirrorBinder.resync();
    // Seed the interpreter's `state.current` beside the table sync (issue
    // #246). The re-init blanked any previous push, so the de-dupe memo is
    // reset first — an unchanged live state still re-seeds the fresh table.
    _stateCurrentMirror.reset();
    _stateCurrentMirror.push(sm.activeStateAddress);
  }

  /// The live-coding control plane over the engine's bus tap (issue #334),
  /// wired to the running controllers. Built on [start], and again after an
  /// audio-session restart (issue #448), whose `close()` releases every bus
  /// subscription the previous one held.
  ControlPlaneDispatcher _buildControlPlane() => ControlPlaneDispatcher(
    busTap: _busTap,
    clips: SessionClipControlPort(midi: _midi, documentAt: _clipDocumentAt),
    voices: AuditionVoiceControlPort(_midi),
    variables: RuntimeVariableControlPort(_runtimeVariables!),
    states: StateMachineControlPort(_stateTriggers!),
    tempo: DomainTempoControlPort(_applyDomainTempo),
    fx: LiveFxControlPort(_applyLiveFxParam),
    tracks: LiveTrackControlPort(
      tracks,
      onVolumeArrived: _mirrorBinder.volumeFromCode,
    ),
  );

  /// Build (or, after a project swap, rebind) the [PatchLibraryController] and
  /// open the first `patch.` entity (issue #224). Seeds a default empty patch
  /// when a patcher-enabled project carries none, so the surface always has a
  /// patch to open — the entity-strip analogue of the demo clip seed. No-op
  /// without a patcher gateway or reconciler.
  void _setupPatchLibrary() {
    final pg = _patcherGateway;
    final reconciler = _patchReconciler;
    if (pg == null || reconciler == null) return;
    if (_mixRegistry.childrenOfKind(RegistryKinds.patch).isEmpty) {
      _mixRegistry.createEntity(
        EntityAddress(
          kind: RegistryKinds.patch,
          segments: const [_defaultPatchName],
        ),
        payload: PatchPayload.empty,
      );
    }
    reconciler.sync(_mixRegistry);
    final library = _patchLibrary;
    if (library == null) {
      _patchLibrary = PatchLibraryController(
        registry: _mixRegistry,
        patches: reconciler,
        gateway: pg,
        busOptions: patchBusOptions,
        recordCommand: _recordCommand,
        tutorialSource: _patchTutorialSource,
      )..openFirst();
      // The tutorial index is an asset read — async, and harmless to miss: the
      // tutorial buttons simply appear once it lands (issue #489).
      unawaited(_patchLibrary!.loadTutorials());
    } else {
      library.rebind(
        registry: _mixRegistry,
        patches: reconciler,
        busOptions: patchBusOptions,
        recordCommand: _recordCommand,
      );
      library.openFirst();
    }
  }

  /// Set while [stop] waits for the closing patches; completes when the native
  /// session is closed.
  Future<void>? _stopping;

  /// Stop telemetry, close the engine.
  ///
  /// Everything on the Phi side is torn down before this returns, the sound
  /// of every patch included. The native session closes last, and only after
  /// the files the patches were still writing are on disk: closing it sooner
  /// loses them (issue #611). The future completes then, so await it before
  /// the process ends or [start] is called again. With nothing to write, the
  /// session too is closed when this returns. The wait is bounded.
  Future<void> stop() {
    final stopping = _stopping;
    if (stopping != null) return stopping;
    Future<void>? patchesClosing;
    // A device change waiting for a patch's files has no session to change.
    _audioChange++;
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
    // Nothing to recover once the engine is down — a pending retry would reopen
    // a device on a closed session (issue #410).
    _audio.stopRecovery();
    if (_started) {
      // While the notes can still be saved.
      tracks.recorder.stop();
      // Tear the control plane down first (issue #334): cancel its tap
      // subscription so no late `phi.ctl` frame routes into a half-disposed
      // subsystem below. Its owning controllers are disposed further down.
      unawaited(_controlPlane?.dispose());
      _controlPlane = null;
      // Dispose the editor controllers first (Dart-side only — they don't own
      // their native instances, the reconciler does), then tear the per-entity
      // patchers down (unmount running sources + dispose their native instances)
      // *before* the blanket closeAll, so teardown never touches an
      // already-freed instance (issue #220/#224). Nulling the reconciler makes the
      // later `_teardownChannels` reconciler line a no-op.
      _patchLibrary?.dispose();
      _patchLibrary = null;
      // The effects borrow the patches' native patchers, so they go first. An
      // effect freed after its patch crashes the engine (issue #694).
      _racks?.teardown();
      tracks.release();
      _patchReconciler?.teardown();
      _patchReconciler = null;
      patchesClosing = _patcherGateway?.closeAll();
      // The domains' published clocks close with the session (issue #529).
      _midi?.tempoSources.removeListener(_syncDomainClocks);
      _domainClocks?.release();
      _domainClocks = null;
      // The trigger scheduler listens to the state machine and the runtime
      // variables — detach it (and its reserved clocks) before they go.
      _stateTriggers?.dispose();
      _stateTriggers = null;
      // The `state.current` mirror's listener goes with the controller; the
      // memo resets so the next start re-seeds the re-inited interpreter.
      final currentListener = _stateCurrentListener;
      if (currentListener != null) {
        _stateMachine?.removeListener(currentListener);
        _stateCurrentListener = null;
      }
      _stateCurrentMirror.reset();
      _stateMachine?.dispose();
      _stateMachine = null;
      _stateApplication = null;
      _runtimeVariables?.dispose();
      _runtimeVariables = null;
      _clipPublisher?.unbind();
      _clipPublisher = null;
      // The metronome first (it may hold a live connection to the click synth),
      // then the reserved click voice — Sound before Synth, before the device
      // closes below (issue #262).
      _metronome?.dispose();
      _metronome = null;
      _clickSynth?.dispose();
      _clickSynth = null;
      // Before the MIDI output closes: the tracks play on it too.
      tracks.players.release();
      _midi?.dispose();
      _midi = null;
      _teardownChannels();
      tracks.clear();
      _racks = null;
      _sceneRenderer?.dispose();
      _started = false;
      if (patchesClosing == null) _gateway.close();
    }
    _testSignal.value = false;
    if (patchesClosing == null) return Future<void>.value();
    return _stopping = patchesClosing.whenComplete(() {
      _stopping = null;
      _gateway.close();
    });
  }

  /// Tears down every materialised channel (disposing its `MixerChannel` and
  /// destroying its gateway channel while the engine is running), leaving the
  /// registry untouched. A later [_syncChannelsFromRegistry] rebuilds from the
  /// tree.
  void _teardownChannels() {
    _volumeGestureChannel = null;
    _sendGesture = null;
    // Tear the racks down before the buses they place onto (issue #208): synths
    // unbind their `Sound`s, chains detach from their channels. A later sync
    // rebuilds them from the (rebound) registry.
    _racks?.teardown();
    // The tracks go as a whole, channels included, and before the patches their
    // effects borrow. The strips stay, so an audio restart keeps live levels.
    tracks.release();
    // Same for the per-entity patchers (issue #220): unmount every running source
    // and dispose its native patcher before the buses go. A later sync rebuilds
    // them from the (rebound) registry's `patch.` entities.
    _patchReconciler?.teardown();
    for (final mc in _channelsByAddress.values) {
      if (_started) _gateway.destroyChannel(mc.channel.id);
      mc.channel.dispose();
    }
    _channelsByAddress.clear();
    _userChannels.clear();
    _channels.value = const [];
    _mixTree.value = const [];
    _returns.value = const [];
  }

  /// Tree-aware reconciliation of the materialised channels against the `mix.`
  /// tree in [_mixRegistry] (design §8): groups (buses) are materialised **before
  /// their children** so a child always has a parent to hang from, returns are
  /// created outside the tree, nodes whose entity is gone are destroyed, a node
  /// that merely moved (a regroup — same leaf name, new parent) is **re-parented
  /// with `moveChannel`** rather than torn down, and — in a **second pass**, once
  /// every channel exists — aux sends are wired to their return buses. Channel
  /// identity stays keyed by address, so a persisting node keeps its live
  /// volume/mute/solo/peak (and mid-gesture state) across an unrelated re-sync.
  /// No-op before [start] (no gateway to create channels on).
  void _syncChannelsFromRegistry() {
    if (!_started) return;
    // Domain clocks first (issue #529): the patch reconcile at the tail of
    // this sync must find them already published.
    _syncDomainClocks();
    final desired = _walkMixTree();
    final desiredAddresses = {for (final node in desired) node.address};

    // A move changes a node's address (its address *is* its tree path, so a
    // regroup shifts it), which reads here as one address gone and another
    // appeared. Correlate a gone address to an appeared one by **leaf name** — a
    // pure reparent keeps the name — so the gateway channel is `moveChannel`d
    // rather than destroyed and rebuilt, preserving its live meters and sends.
    // Ambiguous names (present more than once on either side) fall back to a
    // destroy + create, which is correct, just a brief dropout.
    final gone = _channelsByAddress.keys
        .where((a) => !desiredAddresses.contains(a))
        .toList();
    final appeared = desired
        .where((node) => !_channelsByAddress.containsKey(node.address))
        .map((node) => node.address)
        .toList();
    final correlated = _correlateMoves(gone, appeared);

    // Rekey correlated survivors to their new address (identity preserved).
    for (final entry in correlated.entries) {
      _channelsByAddress[entry.key] = _channelsByAddress.remove(entry.value)!;
    }
    // Destroy the genuinely removed nodes.
    for (final address in gone) {
      if (correlated.containsValue(address)) continue;
      final mc = _channelsByAddress.remove(address)!;
      _gateway.destroyChannel(mc.channel.id);
      mc.channel.dispose();
    }

    // Materialise / re-parent in tree pre-order (parents precede children).
    for (final node in desired) {
      final parentId = node.parentAddress == null
          ? null
          : _channelsByAddress[node.parentAddress]?.channel.id;
      final existing = _channelsByAddress[node.address];
      if (existing == null) {
        _channelsByAddress[node.address] = _createChannel(node, parentId);
      } else if (!existing.isReturn && existing.parentId != parentId) {
        // A re-parented survivor (or one whose parent bus was rebuilt with a
        // new id): move it under the current parent.
        _gateway.moveChannel(existing.channel.id, parentId);
        existing.parentId = parentId;
      }
    }

    _userChannels
      ..clear()
      ..addAll([
        for (final node in desired)
          if (!node.isReturn) _channelsByAddress[node.address]!.channel,
      ]);
    _channels.value = List<MixerChannel>.unmodifiable(_userChannels);
    _returns.value = List<MixerChannel>.unmodifiable([
      for (final node in desired)
        if (node.isReturn) _channelsByAddress[node.address]!.channel,
    ]);

    // Second pass: every channel exists now, so aux sends can be wired to their
    // return targets (design §8 — "targets must exist first").
    for (final node in desired) {
      _reconcileSends(node);
    }

    _rebuildMixTree(desired);
    _recomputeEffectiveVolumes();

    // Every bus channel now exists, so reconcile the racks against it. The
    // patcher subsystem is split into two phases around the rack sync (issue
    // #225): a `patcherInsert` fx borrows a live native patcher, so
    //  1. materialise new / surviving patchers first (so a chain can build a
    //     `DspObject.patcherInsert` that borrows one), then
    //  2. sync the racks — synths per internal voice + insert chains per bus
    //     (issue #208); a wrapper whose patch just vanished resolves to no
    //     instance and is dropped from the chain here, then
    //  3. tear down the native patchers of removed patches — now unborrowed, so
    //     none is freed while a chain still links it.
    // Each runs only when its subsystem is wired; the patcher phases no-op
    // without a reconciler.
    //
    // The tracks (issue #686) wrap the same phases: their channels come before
    // the patches, their devices with the racks.
    tracks.syncBuses(_mixRegistry);
    _patchReconciler?.materialise(_mixRegistry);
    _racks?.sync(_mixRegistry);
    tracks.syncDevices();
    _patchReconciler?.teardownRemoved(_mixRegistry);
  }

  /// Resolves a `patch.` source-placement bus [address] to the live gateway
  /// channel its `Sound` mounts on, for [PatchReconciler] (issue #220): the master
  /// bus resolves to a `null` channel id (mount routes to master), a user bus to
  /// its materialised channel id, a track to its channel, and a bus absent from
  /// both to `null` (the whole record) — the stale-placement signal the
  /// reconciler degrades on.
  ({int? channelId})? _resolvePatchBus(EntityAddress address) {
    if (address == _masterAddress) return (channelId: null);
    final channel = _channelsByAddress[address];
    if (channel != null) return (channelId: channel.channel.id);
    final trackChannelId = tracks.sourceChannelIdAt(address);
    if (trackChannelId != null) return (channelId: trackChannelId);
    return null;
  }

  /// Rebuilds the [mixTree] view from the flat, pre-ordered [desired] nodes —
  /// nesting each non-return node under its parent so the surface renders groups
  /// as framed sections (design §7). Returns are excluded (they surface through
  /// [returns]); pre-order guarantees a parent is built before its children.
  void _rebuildMixTree(List<_MixNode> desired) {
    final builders = <EntityAddress, _MixTreeBuilder>{};
    final roots = <_MixTreeBuilder>[];
    for (final node in desired) {
      if (node.isReturn) continue;
      final builder = _MixTreeBuilder(
        _channelsByAddress[node.address]!.channel,
        node.address,
        node.isGroup,
      );
      builders[node.address] = builder;
      final parent = node.parentAddress == null
          ? null
          : builders[node.parentAddress];
      if (parent == null) {
        roots.add(builder);
      } else {
        parent.children.add(builder);
      }
    }
    _mixTree.value = List<MixTreeNode>.unmodifiable(
      roots.map((b) => b.freeze()),
    );
  }

  /// Creates the gateway channel + `MixerChannel` for a freshly-appeared [node],
  /// adopting its persisted live mix state (issue #136). A return goes through
  /// [YseGateway.createReturnChannel] with enough send slots for its payload
  /// (design §10 decision 4); a strip or group bus is an ordinary tree channel
  /// under [parentId] (`null` = master).
  _MaterialisedChannel _createChannel(_MixNode node, int? parentId) {
    final name = node.address.name;
    final int id;
    if (node.isReturn) {
      id = _gateway.createReturnChannel(
        name,
        sendSlots: node.strip.sends.length > 4 ? node.strip.sends.length : 4,
      );
    } else {
      id = _gateway.createChannel(name, parentId: parentId);
    }
    final channel =
        MixerChannel.user(id: id, name: name, voice: node.strip.voice)
          ..applyVolume(node.strip.volume)
          ..applyMuted(node.strip.muted)
          ..applySoloed(node.strip.soloed);
    return _MaterialisedChannel(
      channel,
      isReturn: node.isReturn,
      parentId: parentId,
    );
  }

  /// old → new address for every gone/appeared pair that shares a **unique** leaf
  /// name — a node reparented within the tree. Returns `{newAddress: oldAddress}`.
  Map<EntityAddress, EntityAddress> _correlateMoves(
    List<EntityAddress> gone,
    List<EntityAddress> appeared,
  ) {
    List<EntityAddress> uniqueByName(List<EntityAddress> addresses) {
      final counts = <String, int>{};
      for (final a in addresses) {
        counts[a.name] = (counts[a.name] ?? 0) + 1;
      }
      return [
        for (final a in addresses)
          if (counts[a.name] == 1) a,
      ];
    }

    final goneByName = {for (final a in uniqueByName(gone)) a.name: a};
    final result = <EntityAddress, EntityAddress>{};
    for (final newAddress in uniqueByName(appeared)) {
      final old = goneByName[newAddress.name];
      if (old != null) result[newAddress] = old;
    }
    return result;
  }

  /// Walks the `mix.` tree depth-first (pre-order, so a group precedes its
  /// children) into a flat list of nodes carrying their parent address. A
  /// top-level entity with `return: true` is a return bus (outside the tree, so
  /// no parent, no children); every other node is a strip or a group bus.
  List<_MixNode> _walkMixTree() {
    final nodes = <_MixNode>[];
    void visit(
      RegistryNode node,
      EntityAddress address,
      EntityAddress? parent,
    ) {
      if (node is RegistryGroup) {
        // A `mix.` group *is* a bus (design §3). A payload-less structural
        // ancestor still becomes a bus so its children have a parent.
        nodes.add(
          _MixNode(address, parent, false, true, _stripOf(node.payload)),
        );
        for (final child in node.children) {
          visit(child, address.child(child.name), address);
        }
      } else if (node is RegistryEntity) {
        final strip = _stripOf(node.payload);
        final isReturn = strip.isReturn && address.isTopLevel;
        nodes.add(
          _MixNode(address, isReturn ? null : parent, isReturn, false, strip),
        );
      }
    }

    for (final child in _mixRegistry.childrenOfKind(RegistryKinds.mix)) {
      visit(
        child,
        EntityAddress(kind: RegistryKinds.mix, segments: [child.name]),
        null,
      );
    }
    return nodes;
  }

  /// A [MixStrip] from a node's opaque [payload] — the map form entities/groups
  /// store, falling back to a bare default for a payload-less structural group.
  MixStrip _stripOf(Object? payload) => payload is Map
      ? MixStrip.fromJson(payload.cast<String, Object?>())
      : const MixStrip(voice: 1);

  /// Wires [node]'s aux sends to their return buses, reconciling against what is
  /// already applied so an unchanged send is not re-sent (design §4): a new or
  /// re-targeted slot goes through [YseGateway.setSend], a level-only change
  /// through the ramped [YseGateway.setSendLevel], and a dropped slot through
  /// [YseGateway.clearSend]. A send whose target is missing or is not a return is
  /// skipped (the gateway would reject it anyway). The slot mid-gesture is left
  /// untouched so a live send-level drag is never stomped by an unrelated sync.
  void _reconcileSends(_MixNode node) {
    final mc = _channelsByAddress[node.address]!;
    final applied = mc.appliedSends;
    final sends = node.strip.sends;

    // Drop applied slots the payload no longer carries.
    for (final slot in applied.keys.toList()) {
      if (slot >= sends.length) {
        _gateway.clearSend(mc.channel.id, slot);
        applied.remove(slot);
      }
    }

    for (var slot = 0; slot < sends.length; slot++) {
      if (_sendGesture == (address: node.address, slot: slot)) continue;
      final send = sends[slot];
      final target = _channelsByAddress[send.to];
      if (target == null || !target.isReturn) {
        if (applied.remove(slot) != null) {
          _gateway.clearSend(mc.channel.id, slot);
        }
        continue;
      }
      final returnId = target.channel.id;
      final prev = applied[slot];
      if (prev == null ||
          prev.returnId != returnId ||
          prev.preFader != send.preFader) {
        _gateway.setSend(
          mc.channel.id,
          slot,
          returnId,
          send.level,
          send.preFader,
        );
        applied[slot] = _AppliedSend(returnId, send.level, send.preFader);
      } else if (prev.level != send.level) {
        _gateway.setSendLevel(mc.channel.id, slot, send.level);
        prev.level = send.level;
      }
    }
  }

  /// Turn the engine's built-in audio test signal on or off.
  void setTestSignal({required bool on}) {
    if (!_started) return;
    _gateway.audioTest = on;
    _testSignal.value = on;
  }

  /// The audio settings describing the device currently open — what a failed
  /// live switch reverts to. Reads the coordinator's live state, not the stored
  /// preference (they can differ after a boot fallback, design §5).
  ///
  /// `null` when **no device is open at all** (issue #408): a total loss where
  /// the switch and its revert both failed, or a boot on a machine whose engine
  /// came up device-less. Render it as "no device" — never fall back to the last
  /// known name, which is the stale reading this nullability exists to prevent.
  AudioSettings? get activeAudioSettings => _audio.current;

  /// The audio devices the engine enumerated, as pure FFI-free
  /// [AudioDeviceDescriptor]s (design §4) — the list the settings dialog's AUDIO
  /// section builds its output-device / rate / buffer pickers from. Empty before
  /// [start] (no device surface yet); the shell never touches the gateway, so
  /// this façade method is the only way above the bridge to enumerate devices.
  ///
  /// A **snapshot, not a live list** (issues #412, #445): it is the engine's
  /// last enumeration, which cannot be rescanned while a device is playing. So
  /// the pickers go on offering an interface that has been unplugged — choosing
  /// it fails the open, which is the intended way to find out — and an interface
  /// plugged in while audio runs does not appear until [rescanAudioDevices]
  /// (issue #450). The list also changes after a total loss: each recovery
  /// attempt re-enumerates with nothing open, so hardware that came back (or
  /// arrived) is listed once a run has looked.
  List<AudioDeviceDescriptor> audioDevices() =>
      _started ? _gateway.audioDevices() : const [];

  /// The live state of whichever device is open — active sample rate, buffer, and
  /// output latency (design §4) — the settings dialog's read-back line. Reads the
  /// device, not the stored settings (they can differ). [AudioDeviceState.none]
  /// before [start] or when no device is open.
  AudioDeviceState activeAudioState() =>
      _started ? _gateway.activeAudioState() : AudioDeviceState.none;

  /// The most recent non-blocking audio notice — a boot fallback or a reverted
  /// live switch (design §5, §9.3) — or `null` when none has been raised.
  /// Retained (not a stream) so a consumer that binds after boot still sees a
  /// launch-time fallback. Notifies on every notice, also one equal to the last
  /// (issue #726).
  ValueListenable<AudioDeviceNotice?> get lastAudioNotice => _lastAudioNotice;

  /// What Phi's audio-device supervisor is doing (issue #410): retrying after a
  /// loss, or given up and waiting for the performer. [AudioRecoveryStatus.idle]
  /// before [start] and whenever a device is open.
  ///
  /// The status-bar chip reads it to tell RECONNECTING (Phi is still trying)
  /// from NO AUDIO (the budget is spent, recovery is manual now), and the
  /// diagnostics row / pasted report say the same thing in words.
  AudioRecoveryStatus get audioRecovery =>
      _started ? _audio.recovery : AudioRecoveryStatus.idle;

  /// Applies a live audio-device change (design §5 "Live change", §9.3): swaps to
  /// [desired], reverting to the previous working device (with a
  /// [lastAudioNotice]) when it is missing or refuses to open. Returns `true` on
  /// success — or a no-op when [desired] is already open — so the caller persists
  /// the stored choice only when it does. Returns `false` (a no-op) before
  /// [start].
  ///
  /// A change the running session cannot take — a different sample rate, or a
  /// device that cannot run at the session's — restarts the audio session in
  /// place ([_restartAudioSession], issue #448) rather than waiting for the
  /// next launch.
  ///
  /// A restart waits, up to [_patchFilesTimeout], until no patch has a file
  /// request in flight, because closing the session loses those (issue #611).
  /// The engine runs on as it was meanwhile; another device change or a [stop]
  /// takes the place of the waiting one, which then returns `false`. With no
  /// file in flight, or no restart needed, the change is done before this
  /// returns its future.
  Future<bool> switchAudioDevice(AudioSettings desired) async {
    if (!_started) return false;
    final change = ++_audioChange;
    final waited = Stopwatch()..start();
    while (_audio.needsSessionRestart(desired) &&
        (_patcherGateway?.fileRequestsInFlight ?? 0) > 0 &&
        waited.elapsed < _patchFilesTimeout) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
      if (change != _audioChange) return false;
    }
    // No await from here on: a patch told to write in between would lose it.
    final ok = _audio.needsSessionRestart(desired)
        ? _restartAudioSession(desired)
        : _audio.switchTo(desired);
    // A restart comes back on what the performer picked, as the next launch
    // does once the caller has persisted it.
    if (ok) _bootAudio = desired;
    return ok;
  }

  /// Counts the calls that decide about the audio session ([switchAudioDevice]
  /// and [stop]), so one that waited knows whether a later one replaced it.
  int _audioChange = 0;

  /// How long a session restart waits for the patches' file requests, the same
  /// as the patcher gateway gives a closing patch.
  static const Duration _patchFilesTimeout = Duration(seconds: 5);

  /// Rescans the machine's audio devices while one is playing (issue #450) —
  /// Settings › Audio's "Rescan devices". The open device is closed (the
  /// session and everything built on it stay), the list re-read, and the same
  /// device reopened: a brief, deliberate dropout. Afterwards [audioDevices]
  /// lists an interface plugged in since and drops one that was pulled. Returns
  /// `true` when the device that was open is open again; otherwise the default
  /// (or nothing) is open and a [lastAudioNotice] says why. Changes no stored
  /// choice. Returns `false` (a no-op) before [start].
  bool rescanAudioDevices() => _started && _audio.rescanDevices();

  /// Restarts the **native** audio session under the running engine (issue
  /// #448): `close()` and a fresh session at the rate [desired] needs, with
  /// every Phi controller kept alive.
  ///
  /// The session rate is locked from init until close (yse 0.2.0, issue #443),
  /// so a new rate needs a new session — and `close()` frees every native
  /// object built on it. A [stop] → [start] would get there too, but it
  /// rebuilds the engine-side controllers, and the shell holds those from its
  /// own `initState` (`midi.chain` / `midi.editor` and their undo scope, the
  /// clip library, the voice audition, every surface). So instead the restart
  /// goes *below* the controllers: each lets go of only its native handles —
  /// transports and clocks, the click voice, the racks, the patchers, the
  /// channels — the coordinator restarts the session, and the same objects
  /// re-materialise from the registry the way a project open does. Patch
  /// dumps are flushed into their payloads first, so nothing edited is lost.
  ///
  /// Performance carries across: the clips that were playing start again
  /// (from the top, on fresh transports), a running click resumes, running
  /// patch sources are remounted, armed timed transitions keep their count,
  /// and the master level, test signal and Python name table are re-pushed.
  bool _restartAudioSession(AudioSettings desired) {
    flushPatchPayloads();
    unawaited(_controlPlane?.dispose());
    _controlPlane = null;
    final reconciler = _patchReconciler;
    final runningPatches = reconciler == null
        ? const <EntityAddress>[]
        : [
            for (final address in reconciler.openPatches)
              if (reconciler.isRunning(address)) address,
          ];
    _stateTriggers?.releaseClocks();
    // Before the MIDI output closes: the tracks play on it too.
    tracks.suspend();
    final released = _midi?.releaseTransports();
    _metronome?.releaseTransport();
    _clickSynth?.dispose();
    _clickSynth = null;
    _patchLibrary?.releaseEditors();
    _teardownChannels();
    _patcherGateway?.disposeAll();
    // The domains' clocks go with the session; the channel sync below
    // publishes them again before any patch reopens (issue #529).
    _domainClocks?.release();

    final ok = _audio.restartTo(desired);
    _liveCodeLibrary.load();

    _gateway.startUpdateTimer(engineUpdateInterval);
    _stallTracker.reset();
    if (_testSignal.value) _gateway.audioTest = true;
    _pushMasterEffective();
    _syncChannelsFromRegistry();
    _patchLibrary?.reopen();
    for (final address in runningPatches) {
      _patchLibrary?.start(address);
    }
    if (released != null) _midi?.resumeTransports(released);
    _metronome?.resumeTransport();
    _stateTriggers?.restoreClocks();
    _controlPlane = _buildControlPlane();
    _mirrorBinder.resync();
    _mirrorTrackVolumes();
    _stateCurrentMirror.reset();
    _stateCurrentMirror.push(_stateMachine?.activeStateAddress);
    return ok;
  }

  /// Names the audio settings the **next** [start] boots onto — the stored
  /// `settings.json` audio section, read by the composition root before the
  /// engine starts (issue #449). Its device is the one opened, and its rate
  /// the session runs at: the engine locks the rate from start to stop (issue
  /// #443), so it can only be asked for here. Called on a running engine it only
  /// affects a later start.
  void requestBootAudio(AudioSettings stored) => _bootAudio = stored;

  /// The audio notices the last [start] raised while booting — a stored device
  /// that was missing or refused, an unsupported stored rate or buffer — in
  /// order. [lastAudioNotice] retains only the latest, and boot runs before the
  /// shell is listening, so the shell surfaces these once when it mounts.
  List<AudioDeviceNotice> get bootAudioNotices =>
      List.unmodifiable(_bootAudioNotices);

  /// The rate, in Hz, the running engine session is locked at — what every
  /// device opened in it runs at (issue #443). `0` before [start].
  double get sessionSampleRate => _started ? _gateway.sessionSampleRate : 0;

  // ─── MIDI ports (design §5, §6) ──────────────────────────────────────────
  //
  // The settings dialog's MIDI section reaches the hardware only through these
  // façade methods — the shell never touches the MIDI gateway directly. Output
  // and input ports are addressed by **name**; a stored name resolves to the
  // current device index each time a port is opened, so a replug keeps working.

  /// The MIDI output ports the engine can currently see, by name — the list the
  /// settings dialog's output-port picker is built from. Empty when no MIDI
  /// gateway was wired (tests that don't exercise MIDI).
  List<String> midiOutputPorts() {
    final mg = _midiGateway;
    if (mg == null) return const [];
    return [
      for (var i = 0; i < mg.outputDeviceCount; i++) mg.outputDeviceName(i),
    ];
  }

  /// The MIDI input ports the engine can currently see, by name — the settings
  /// dialog's input checklist. Empty when no MIDI gateway was wired.
  List<String> midiInputPorts() => _midiGateway?.inputDeviceNames() ?? const [];

  /// Broadcast of the **port name** on every MIDI message received on an open
  /// input port — the settings dialog flashes that port's activity dot (design
  /// §6). An empty stream when no MIDI gateway was wired.
  Stream<String> get midiInputActivity =>
      _midiGateway?.inputActivity ?? const Stream<String>.empty();

  /// Applies [settings] to the MIDI subsystem (design §5): sets the output port
  /// by name (resolved to an index at open time, so a replug keeps working) and
  /// opens exactly the enabled input ports, closing any others. The output port
  /// no-ops before [start] (no player yet); input ports open through the gateway
  /// regardless. Nothing is *routed* from the inputs yet — this only remembers
  /// and opens the hardware (design §8).
  void applyMidiSettings(MidiSettings settings) {
    _midi?.outputPortName = settings.outputPort;
    _midiGateway?.openInputs(settings.inputPorts);
  }

  // ─── Diagnostics (design §6) ─────────────────────────────────────────────

  /// The libYSE library version string — a read-only diagnostics fact.
  String get engineVersion => _gateway.engineVersion;

  /// The resolved engine-library path (`YSE_DLL_PATH`), or `null` when unset —
  /// a read-only diagnostics fact.
  String? get engineLibraryPath => _gateway.libraryPath;

  /// The diagnostics **drop counter**: how many times this session the audio
  /// device actually went silent long enough to count as a stall (issue #350).
  ///
  /// Cumulative and latched — a stall that persists counts once, not once per
  /// telemetry tick. `0` before [start], and reset by every [start], so it
  /// measures the running session rather than the process. See
  /// [AudioStallTracker] for why the engine's raw gauge can't be shown directly.
  int get audioStalls => _started ? _stallTracker.stalls : 0;

  /// The worst raw device-stall reading seen this session — the "how bad did it
  /// get" companion to [audioStalls] carried in the diagnostics bundle (the
  /// instantaneous gauge itself rides the telemetry tick as
  /// [EngineTelemetry.deviceStallTicks]). `0` before [start].
  int get peakStallTicks => _started ? _stallTracker.peakTicks : 0;

  /// Set the master-channel volume. Clamped to `[0.0, 1.0]`. No-op before
  /// [start]. When master mute is engaged the *effective* gateway volume stays
  /// zero, but the user value is still remembered — unmuting restores it.
  void setMasterVolume(double value) {
    if (!_started) return;
    final clamped = value.clamp(0.0, 1.0);
    _masterVolume = clamped;
    _masterChannel.applyVolume(clamped);
    _pushMasterEffective();
  }

  /// Mute or unmute the master channel — collapses the effective gateway volume
  /// to zero while remembering the user volume. No-op before [start]. Persists
  /// through the manifest like [setMasterVolume].
  void setMasterMuted({required bool muted}) {
    if (!_started) return;
    _masterMuted = muted;
    _masterChannel.applyMuted(muted);
    _pushMasterEffective();
  }

  /// Pushes the master channel's *effective* volume (zero while muted) to the
  /// gateway — the master counterpart of the per-channel mute collapse.
  void _pushMasterEffective() {
    _gateway.masterVolume = _masterMuted ? 0.0 : _masterVolume;
  }

  /// Adds a user channel by creating a `mix.` entity in the registry — the
  /// registry is the source of truth, so the [MixerChannel] is materialised by
  /// the ensuing sync rather than appended directly (design §8). Picks the next
  /// voice slot in `[1, 6]`, wrapping, and slugs [name] into a unique address.
  /// The create is recorded for dirty-tracking + journaling. No-op before
  /// [start]. Returns the materialised [MixerChannel].
  MixerChannel addChannel({String? name}) {
    if (!_started) {
      throw StateError('PhiEngine.addChannel called before start()');
    }
    final voice = _voiceCursor;
    _voiceCursor = (_voiceCursor % 6) + 1;
    final resolvedName = name ?? 'ch ${_userChannels.length + 1}';
    final address = _uniqueMixAddress(resolvedName);
    final command = CreateEntityCommand(
      _mixRegistry,
      address,
      payload: MixStrip(voice: voice).toJson(),
    );
    command.apply(); // notifies → _syncChannelsFromRegistry materialises it
    _recordCommand?.call(command);
    return _channelsByAddress[address]!.channel;
  }

  /// Adds a **group bus** — a `mix.` group carrying a strip payload, so it has a
  /// fader of its own (design §3). Created top-level through [CreateGroupCommand];
  /// child strips join it by being dragged in ([moveChannelToGroup]). Picks the
  /// next voice slot and slugs [name] into a unique address, recording the create
  /// for dirty-tracking + journaling. Returns the materialised group [MixerChannel].
  MixerChannel addGroup({String? name}) {
    if (!_started) {
      throw StateError('PhiEngine.addGroup called before start()');
    }
    final voice = _voiceCursor;
    _voiceCursor = (_voiceCursor % 6) + 1;
    final address = _uniqueMixAddress(name ?? 'group');
    final command = CreateGroupCommand(
      _mixRegistry,
      address,
      payload: MixStrip(voice: voice).toJson(),
    );
    command.apply(); // notifies → sync materialises the group bus
    _recordCommand?.call(command);
    return _channelsByAddress[address]!.channel;
  }

  /// Adds a **return bus** — a top-level `mix.` entity flagged `return: true`
  /// (design §4), so it lands outside the tree in [returns] rather than the rack.
  /// Picks the next voice slot and slugs [name] into a unique address, recording
  /// the create. Returns the materialised return [MixerChannel].
  MixerChannel addReturn({String? name}) {
    if (!_started) {
      throw StateError('PhiEngine.addReturn called before start()');
    }
    final voice = _voiceCursor;
    _voiceCursor = (_voiceCursor % 6) + 1;
    final address = _uniqueMixAddress(name ?? 'return');
    final command = CreateEntityCommand(
      _mixRegistry,
      address,
      payload: MixStrip(voice: voice, isReturn: true).toJson(),
    );
    command.apply(); // notifies → sync materialises the return bus
    _recordCommand?.call(command);
    return _channelsByAddress[address]!.channel;
  }

  /// Re-parents [channel] under the group bus at [group] (appended among its
  /// children), or back to top level when [group] is `null` — the drag-into /
  /// drag-out-of-a-group gesture (design §7). A registry **move** rewrites the
  /// address to follow the tree (rename = refactor), and the ensuing sync
  /// `moveChannel`s the gateway channel, preserving its live meters (design §8).
  /// No-op for the master, a stale handle, a channel already directly under
  /// [group], or a group dropped into its own subtree. Records the move.
  void moveChannelToGroup(MixerChannel channel, EntityAddress? group) {
    if (!_started || channel.isMaster) return;
    final from = _addressOf(channel);
    if (from == null) return;
    final parentSegments = group?.segments ?? const <String>[];
    if (_sameSegments(from.groupPath, parentSegments)) return; // already there
    // Never drop a group into itself or its own subtree (the registry throws).
    if (group != null && (group == from || group.isDescendantOf(from))) return;
    final to = _uniqueMixAddressUnder(parentSegments, from.name);
    final command = MoveEntityCommand(_mixRegistry, from, to);
    command.apply(); // notifies → sync re-parents the gateway channel
    _recordCommand?.call(command);
  }

  /// Reorders [channel] to sit immediately before [before] among their shared
  /// siblings — the drag-to-reorder-within-a-section gesture (design §7). No-op
  /// unless the two currently share a parent (a cross-group drop is a
  /// [moveChannelToGroup] instead). The new order persists through the
  /// `_group.json` of the group or, at the top level, of the kind. Records the
  /// reorder.
  void moveChannelBefore(MixerChannel channel, MixerChannel before) {
    if (!_started) return;
    final from = _addressOf(channel);
    final target = _addressOf(before);
    if (from == null || target == null || from == target) return;
    if (from.parent != target.parent) return; // reorder is within one parent
    final group = from.parent; // null → the kind root (top level)
    final siblings = group == null
        ? _mixRegistry.childrenOfKind(RegistryKinds.mix)
        : _mixRegistry.childrenOfGroup(group);
    final names = siblings.map((n) => n.name).toList();
    final fromIndex = names.indexOf(from.name);
    final targetIndex = names.indexOf(target.name);
    if (fromIndex < 0 || targetIndex < 0) return;
    // "Immediately before target": removing the moved child first shifts an
    // earlier target left by one, so land at targetIndex-1 in that case.
    final toIndex = fromIndex < targetIndex ? targetIndex - 1 : targetIndex;
    if (toIndex == fromIndex) return;
    final command = ReorderChildCommand(
      _mixRegistry,
      kind: RegistryKinds.mix,
      group: group,
      childName: from.name,
      fromIndex: fromIndex,
      toIndex: toIndex,
    );
    command.apply(); // notifies → sync rebuilds the tree in the new order
    _recordCommand?.call(command);
  }

  /// Removes a user channel by removing its `mix.` entity; the ensuing sync
  /// destroys the gateway channel and disposes the [MixerChannel]. No-op for the
  /// master channel or an instance the engine no longer holds. The removal is
  /// recorded for dirty-tracking + journaling.
  void removeChannel(MixerChannel channel) {
    if (channel.isMaster) return;
    final address = _addressOf(channel);
    if (address == null) return;
    final command = RemoveEntityCommand(_mixRegistry, address);
    command.apply(); // notifies → _syncChannelsFromRegistry tears it down
    _recordCommand?.call(command);
  }

  /// Renames a user channel by **moving** its `mix.` entity to the slug of the
  /// new name, so the address follows the name — "rename = refactor" (design §4),
  /// which rewrites any back-references to the channel as one journaled command.
  /// Since the one-name re-alignment (issue #166) a strip has no separate display
  /// name — the channel is named by its address leaf — so a rename is purely that
  /// move: the live volume/mute/solo/sends ride the payload and survive it. No-op
  /// for the master channel, an instance the engine no longer holds, a blank
  /// name, or a name whose slug is unchanged (the name already *is* the slug, so
  /// there is nothing to rename).
  void renameChannel(MixerChannel channel, String name) {
    if (!_started || channel.isMaster) return;
    if (!_userChannels.contains(channel)) return;
    final address = _addressOf(channel);
    if (address == null) return;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    final newSlug = NameSlug.of(trimmed, fallback: 'channel');
    if (newSlug == address.name) return; // the name *is* the slug — no change
    final newAddress = _uniqueMixAddress(trimmed);
    final move = MoveEntityCommand(_mixRegistry, address, newAddress);
    move.apply(); // notifies → sync rematerialises the channel at the new slug
    _recordCommand?.call(move);
  }

  /// The registry address of a materialised [channel], or `null` when the engine
  /// no longer holds it.
  EntityAddress? _addressOf(MixerChannel channel) {
    for (final entry in _channelsByAddress.entries) {
      if (identical(entry.value.channel, channel)) return entry.key;
    }
    return null;
  }

  /// Whether the engine currently materialises [channel] (a strip, group bus, or
  /// return) — the guard for the per-channel mutators. Master and stale handles
  /// are excluded.
  bool _holds(MixerChannel channel) => _addressOf(channel) != null;

  /// A free top-level `mix.` address for a channel named [displayName] — the
  /// slug of the name, suffixed `_2`, `_3`, … until it is unused.
  EntityAddress _uniqueMixAddress(String displayName) {
    final base = NameSlug.of(displayName, fallback: 'channel');
    var segment = base;
    var n = 2;
    while (_mixRegistry.contains(
      EntityAddress(kind: RegistryKinds.mix, segments: [segment]),
    )) {
      segment = '${base}_$n';
      n++;
    }
    return EntityAddress(kind: RegistryKinds.mix, segments: [segment]);
  }

  /// A free `mix.` address for [leaf] directly under [parentSegments] (empty =
  /// top level) — the leaf itself, else suffixed `_2`, `_3`, … until unused. The
  /// destination a drag-into-a-group move targets.
  EntityAddress _uniqueMixAddressUnder(
    List<String> parentSegments,
    String leaf,
  ) {
    var segment = leaf;
    var n = 2;
    while (_mixRegistry.contains(
      EntityAddress(
        kind: RegistryKinds.mix,
        segments: [...parentSegments, segment],
      ),
    )) {
      segment = '${leaf}_$n';
      n++;
    }
    return EntityAddress(
      kind: RegistryKinds.mix,
      segments: [...parentSegments, segment],
    );
  }

  static bool _sameSegments(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Set a channel's user-facing volume. Clamped to `[0.0, 1.0]`. Routes
  /// through [setMasterVolume] for the master channel; for user channels
  /// the effective gateway volume also respects mute and solo.
  void setChannelVolume(MixerChannel channel, double value) {
    if (!_started) return;
    final clamped = value.clamp(0.0, 1.0);
    if (channel.isMaster) {
      setMasterVolume(clamped);
      return;
    }
    if (!_holds(channel)) return;
    channel.applyVolume(clamped);
    _recomputeEffectiveVolumes();
    // Persist the new fader value — unless a drag gesture is live for this
    // channel, in which case the write is coalesced into the single command
    // [endChannelVolumeGesture] emits (design §6). A tap or a programmatic set
    // has no gesture, so it persists immediately.
    if (!identical(_volumeGestureChannel, channel)) {
      _persistChannelState(channel);
    }
  }

  /// Marks the start of a fader drag on [channel]: subsequent
  /// [setChannelVolume] calls mutate transient state without journaling, so the
  /// whole drag coalesces into one `mix.` payload command on
  /// [endChannelVolumeGesture]. No-op for the master strip (not a persisted
  /// `mix.` entity) or a channel the engine no longer holds. If a previous
  /// gesture on another channel was never ended, it is flushed first so no edit
  /// is lost.
  void beginChannelVolumeGesture(MixerChannel channel) {
    if (!_started || channel.isMaster) return;
    if (!_userChannels.contains(channel)) return;
    final pending = _volumeGestureChannel;
    if (pending != null && !identical(pending, channel)) {
      _volumeGestureChannel = null;
      _persistChannelState(pending);
    }
    _volumeGestureChannel = channel;
  }

  /// Marks the end of a fader drag on [channel] and flushes the coalesced fader
  /// value as one journaled `mix.` payload command. No-op when no gesture is
  /// live for [channel].
  void endChannelVolumeGesture(MixerChannel channel) {
    if (!identical(_volumeGestureChannel, channel)) return;
    _volumeGestureChannel = null;
    if (!_started || channel.isMaster) return;
    if (!_userChannels.contains(channel)) return;
    _persistChannelState(channel);
  }

  /// Set the **live** level of the materialised bus at [bus] — volume and mute
  /// together — without persisting either (issue #243). The state application
  /// engine's mix slice applies through here: the fader and mute follow (the
  /// live [MixerChannel] notifies), the gateway ramps the effective volumes,
  /// and the authored `mix.` payload is untouched — so a crash-recovery
  /// replay lands on the authored levels, and the next save persists what was
  /// *authored*, not what a fired state dialled in. A no-op for an address
  /// with no materialised channel (master is implicit and never captured).
  /// A `track.` address sets that track's strip in the same way.
  ///
  /// No surface calls this by name: [start] hands it to
  /// [EngineStateSliceApplier] as the `mixLevel` tear-off. Live production code
  /// reached by injection, not a dead accessor (issue #407).
  void applyLiveBusLevel(
    EntityAddress bus, {
    required double volume,
    required bool muted,
  }) {
    if (!_started) return;
    if (bus.kind == RegistryKinds.track) {
      tracks
        ..setLiveVolume(bus, volume)
        ..setLiveMuted(bus, muted: muted);
      // Now, and not on the next tick: the state's script may start a fade here.
      if (tracks.stripAt(bus) case final strip?) {
        _mirrorBinder.syncVolume(bus, strip.volume);
      }
      return;
    }
    final materialised = _channelsByAddress[bus];
    if (materialised == null) return;
    materialised.channel.applyVolume(volume.clamp(0.0, 1.0));
    materialised.channel.applyMuted(muted);
    _recomputeEffectiveVolumes();
  }

  /// Set one param on the live insert effect at [fx] **without journaling** —
  /// the live-coding control plane's `fx.<addr>.<param> = v` (issue #348),
  /// performance rather than authorship, like [applyLiveBusLevel]. Writes onto
  /// the materialised effect through the same click-free setter a definition
  /// edit uses; the authored `fx.` payload is untouched, so a later journaled
  /// edit of that effect re-applies over the live value. A no-op while stopped,
  /// without the rack subsystem, or for an address with no live effect.
  void _applyLiveFxParam(EntityAddress fx, String param, double value) {
    if (!_started) return;
    _racks?.setLiveFxParam(fx, param, value);
  }

  /// Mute or unmute a channel (strip or group bus). Master mute is set through
  /// [setMasterMuted]; muting a group silences its whole subtree (design §5).
  /// Triggers a tree-wide solo/mute re-evaluation. Discrete, so it persists
  /// immediately (issue #136).
  void setChannelMuted(MixerChannel channel, {required bool muted}) {
    if (!_started || channel.isMaster) return;
    if (!_holds(channel)) return;
    channel.applyMuted(muted);
    _recomputeEffectiveVolumes();
    _persistChannelState(channel);
  }

  /// Toggle a channel's solo flag. Solo audibility follows the tree (design §5):
  /// the soloed nodes, their descendants, and their ancestors stay open; every
  /// other tree node is silenced until solo clears; returns are exempt. Mute wins
  /// on the path, so a soloed leaf inside a muted group stays silent.
  void setChannelSoloed(MixerChannel channel, {required bool soloed}) {
    if (!_started || channel.isMaster) return;
    if (!_userChannels.contains(channel)) return;
    channel.applySoloed(soloed);
    _recomputeEffectiveVolumes();
    // Only the toggled channel's own soloed flag is persisted state; the effect
    // on other channels is derived (effective volume), not saved.
    _persistChannelState(channel);
  }

  /// Recomputes and pushes every materialised channel's **effective** gateway
  /// volume from the live solo/mute state, walking the tree (design §5):
  ///
  /// - **Mute wins on the path** — a node with a muted ancestor (or itself muted)
  ///   is silent, so a soloed leaf inside a muted group stays silent.
  /// - **Solo** (when any tree node is soloed) keeps audible only the soloed
  ///   nodes, their descendants, and their ancestors (the path to master); every
  ///   other tree node is silenced.
  /// - **Returns are exempt from solo** (design §5 / §10 decision 3) — a return's
  ///   effective volume follows its own mute alone.
  ///
  /// The address *is* the tree path, so ancestry is read straight off addresses.
  void _recomputeEffectiveVolumes() {
    final tree = {
      for (final entry in _channelsByAddress.entries)
        if (!entry.value.isReturn) entry.key: entry.value.channel,
    };
    final audible = BusAudibility.audible({
      for (final MapEntry(key: address, value: channel) in tree.entries)
        address: (muted: channel.muted, soloed: channel.soloed),
    });
    for (final MapEntry(key: address, value: channel) in tree.entries) {
      _gateway.setChannelVolume(
        channel.id,
        audible.contains(address) ? channel.volume : 0.0,
      );
    }

    // Returns sit outside the tree and are exempt from solo — mute alone.
    for (final mc in _channelsByAddress.values.where((mc) => mc.isReturn)) {
      _gateway.setChannelVolume(
        mc.channel.id,
        mc.channel.muted ? 0.0 : mc.channel.volume,
      );
    }
  }

  // ─── Aux sends (design §4) ───────────────────────────────────────────────

  /// Adds or replaces the aux send in [slot] of [channel], routing it to the
  /// [returnBus] at [level] (post-fader unless [preFader]). The edit lands in the
  /// strip payload and the ensuing sync wires the gateway (the second-pass send
  /// wiring), so it persists and journals like any payload change. No-op unless
  /// [returnBus] is a materialised return (the only legal target, design §4) and
  /// [channel] is a materialised strip/bus.
  void setChannelSend(
    MixerChannel channel,
    int slot, {
    required MixerChannel returnBus,
    double level = 1.0,
    bool preFader = false,
  }) {
    if (!_started || slot < 0) return;
    final address = _addressOf(channel);
    final returnAddress = _addressOf(returnBus);
    if (address == null || returnAddress == null) return;
    if (!(_channelsByAddress[returnAddress]?.isReturn ?? false)) return;
    final strip = _storedStrip(address);
    if (strip == null) return;
    final send = MixSend(
      to: returnAddress,
      level: level.clamp(0.0, 1.0),
      preFader: preFader,
    );
    _persistSends(address, _withSendAt(strip.sends, slot, send));
  }

  /// Detaches the send in [slot] of [channel] (design §4) — a payload edit the
  /// sync clears at the gateway. No-op when the slot is unset.
  void clearChannelSend(MixerChannel channel, int slot) {
    if (!_started || slot < 0) return;
    final address = _addressOf(channel);
    if (address == null) return;
    final strip = _storedStrip(address);
    if (strip == null || slot >= strip.sends.length) return;
    _persistSends(address, _withSendRemovedAt(strip.sends, slot));
  }

  /// Set the level of the send in [slot] of [channel], ramped and click-free
  /// (design §4) — safe to write every control tick during a drag. Coalesces the
  /// journal write like a fader gesture: while a [beginSendLevelGesture] is live
  /// for this slot the level rams the gateway but the payload is written once, on
  /// [endSendLevelGesture]; a set with no gesture persists immediately.
  void setChannelSendLevel(MixerChannel channel, int slot, double level) {
    if (!_started || slot < 0) return;
    final address = _addressOf(channel);
    if (address == null) return;
    final mc = _channelsByAddress[address]!;
    if (!mc.appliedSends.containsKey(slot)) return;
    final clamped = level.clamp(0.0, 1.0);
    _gateway.setSendLevel(mc.channel.id, slot, clamped);
    mc.appliedSends[slot]!.level = clamped;
    if (_sendGesture == (address: address, slot: slot)) {
      _sendGestureLevel = clamped;
      return;
    }
    final strip = _storedStrip(address);
    if (strip == null || slot >= strip.sends.length) return;
    _persistSends(
      address,
      _withSendAt(
        strip.sends,
        slot,
        strip.sends[slot].copyWith(level: clamped),
      ),
    );
  }

  /// Marks the start of a send-level drag on [slot] of [channel]: subsequent
  /// [setChannelSendLevel] calls ram the gateway without journaling, coalescing
  /// into one payload command on [endSendLevelGesture]. Flushes any unfinished
  /// previous send gesture first.
  void beginSendLevelGesture(MixerChannel channel, int slot) {
    if (!_started) return;
    final address = _addressOf(channel);
    if (address == null ||
        !_channelsByAddress[address]!.appliedSends.containsKey(slot)) {
      return;
    }
    final pending = _sendGesture;
    if (pending != null && pending != (address: address, slot: slot)) {
      _sendGesture = null;
      _flushSendGesture(pending);
    }
    _sendGesture = (address: address, slot: slot);
    _sendGestureLevel = _channelsByAddress[address]!.appliedSends[slot]!.level;
  }

  /// Marks the end of a send-level drag on [slot] of [channel] and flushes the
  /// coalesced level as one journaled payload command. No-op when no gesture is
  /// live for that slot.
  void endSendLevelGesture(MixerChannel channel, int slot) {
    final address = _addressOf(channel);
    if (address == null || _sendGesture != (address: address, slot: slot)) {
      return;
    }
    _sendGesture = null;
    _flushSendGesture((address: address, slot: slot));
  }

  /// The aux sends stored on [channel] in slot order — the rows the Mix
  /// surface's SENDS area renders (design §4). Empty when the channel has no
  /// backing strip (e.g. the master) or carries no sends. Read from the stored
  /// payload, so it reflects the last *persisted* level: a live send-level drag
  /// keeps its transient value in the mini-fader until the gesture commits.
  List<MixSend> channelSends(MixerChannel channel) {
    final address = _addressOf(channel);
    if (address == null) return const [];
    return _storedStrip(address)?.sends ?? const [];
  }

  /// The materialised return bus a send [target] addresses, or `null` when no
  /// such return exists (a dangling target). Lets the Mix surface resolve a send
  /// row's stored target to the [MixerChannel] the send-edit API needs — the
  /// target picker's selected value and the pre/post toggle both go through it.
  MixerChannel? returnChannelFor(EntityAddress target) {
    final mc = _channelsByAddress[target];
    return (mc != null && mc.isReturn) ? mc.channel : null;
  }

  /// What removing [channel] would strand: the strips / group buses **still
  /// sending to it** (design §4), as a [DeleteImpact] the surface hands to the
  /// delete-impact dialog. For a return bus these are the aux senders the warning
  /// lists before the delete clears them.
  ///
  /// Computed from the live mix model rather than the registry's back-reference
  /// index: a `mix.` payload is stored map-native (the journal contract, design
  /// §3), so it is not a `ReferenceSource` and its sends never enter that index —
  /// but the engine already holds every strip's sends, so the senders are read
  /// straight off them. A safe (empty) impact when nothing sends to it, or the
  /// channel is stale/master.
  DeleteImpact channelRemovalImpact(MixerChannel channel) {
    final address = _addressOf(channel);
    if (address == null) {
      // Unreachable from the surface (it only asks about a live return); a safe,
      // empty impact for a stale/master handle. The placeholder segment must pass
      // the address validator, so it is a plain word, not a glyph.
      return DeleteImpact(
        EntityAddress(kind: RegistryKinds.mix, segments: const ['unknown']),
        const [],
      );
    }
    return DeleteImpact(address, _sendersTo(address));
  }

  /// Removes [channel] (a return bus) after **clearing every aux send that
  /// targets it** (design §4 — "confirming clears those sends"), so no strip is
  /// left with a dangling send. Each sender's cleared payload and the removal
  /// journal as ordinary commands; the ensuing sync detaches the gateway sends
  /// and destroys the channel. No-op before [start], for the master, or a stale
  /// handle. Safe when nothing sends to it (it just removes the channel).
  void removeChannelClearingSenders(MixerChannel channel) {
    if (!_started || channel.isMaster) return;
    final address = _addressOf(channel);
    if (address == null) return;
    // Snapshot the senders first: each [_persistSends] re-syncs the channel map,
    // and clearing a send is a payload edit (no address change), so the sender
    // addresses stay valid across the loop.
    for (final sender in _sendersTo(address)) {
      final strip = _storedStrip(sender);
      if (strip == null) continue;
      final kept = [
        for (final send in strip.sends)
          if (send.to != address) send,
      ];
      if (kept.length != strip.sends.length) {
        _persistSends(sender, kept);
      }
    }
    removeChannel(channel);
  }

  /// The materialised strips / group buses whose stored sends target [address],
  /// sorted by address — the senders a delete of [address] would strand. Reads
  /// each channel's stored strip, so it covers both entity strips and group
  /// buses (either may carry sends, design §3).
  List<EntityAddress> _sendersTo(EntityAddress address) {
    final senders = <EntityAddress>[
      for (final key in _channelsByAddress.keys)
        if (key != address &&
            (_storedStrip(key)?.sends.any((s) => s.to == address) ?? false))
          key,
    ];
    senders.sort((a, b) => a.format().compareTo(b.format()));
    return senders;
  }

  // ─── Insert effects (racks design §5) ────────────────────────────────────

  /// The ordered `fx.` insert chain stored on [channel] — the addresses the Mix
  /// surface's INSERTS area renders as a linked effect chain (racks design §5).
  /// Empty when the channel has no backing strip (e.g. the master) or carries no
  /// inserts. Read from the stored payload, so it reflects the last *persisted*
  /// order; the engine's [RackMaterialiser] turns it into a live `DspObject`
  /// chain on the ensuing re-sync.
  List<EntityAddress> channelInserts(MixerChannel channel) {
    final address = _addressOf(channel);
    if (address == null) return const [];
    return _storedStrip(address)?.inserts ?? const [];
  }

  /// The `fx.` instances that can be **placed** on [channel] — every fx entity in
  /// the project not already on this bus, in address order. An fx already sitting
  /// on *another* bus is still offered: choosing it **moves** it here (an instance
  /// lives on at most one bus, racks design §5), which the surface confirms
  /// through the impact dialog after checking [busHoldingInsert]. Empty when the
  /// project defines no fx.
  List<EntityAddress> availableFxFor(MixerChannel channel) {
    final address = _addressOf(channel);
    final current = address == null
        ? const <EntityAddress>[]
        : (_storedStrip(address)?.inserts ?? const []);
    return [
      for (final fx in _allFxAddresses())
        if (!current.contains(fx)) fx,
    ];
  }

  /// The mix bus (strip or group) whose stored `inserts` currently hold [fx], or
  /// `null` when the fx is unplaced. Drives the move-with-impact warning: an fx
  /// placed elsewhere is *moved* (removed there, appended here), so the surface
  /// names the losing bus before it confirms (racks design §5).
  ///
  /// [fx] may also be a `patch.`. A patch, or an fx that wraps one, can be on a
  /// track instead (issue #694); then this is that track, group or return.
  EntityAddress? busHoldingInsert(EntityAddress fx) {
    for (final key in _channelsByAddress.keys) {
      if (_storedStrip(key)?.inserts.contains(fx) ?? false) return key;
    }
    final patch = _patchOfInsert(fx);
    return patch == null ? null : PatchEffects(_mixRegistry).placeOf(patch);
  }

  /// The patch that [insert] plays: itself, the one its `fx.` wraps, or `null`
  /// for any other effect.
  EntityAddress? _patchOfInsert(EntityAddress insert) {
    if (insert.kind == RegistryKinds.patch) return insert;
    final definition = _fxDefinitionAt(insert);
    return definition?.kind == FxKind.patcherInsert ? definition?.patch : null;
  }

  /// The [FxKind] of the `fx.` instance at [fx], or `null` when nothing
  /// fx-shaped sits there — the label the INSERTS row shows beside the name.
  FxKind? fxKindOf(EntityAddress fx) {
    final payload = _mixRegistry.entityAt(fx)?.payload;
    if (payload is FxDefinition) return payload.kind;
    if (payload is Map) {
      try {
        return FxDefinition.fromJson(payload.cast<String, Object?>()).kind;
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  /// Places [fx] at the tail of [channel]'s insert chain (racks design §5) — a
  /// journaled strip-payload edit the ensuing sync materialises. Enforces the
  /// **one-bus** invariant: if [fx] already sits on another bus it is first
  /// removed there (its own journaled edit), so the placement *moves* it. A no-op
  /// before [start], for a channel with no backing strip, or when [fx] is already
  /// on this channel. The surface raises the move-impact dialog before calling
  /// this when [busHoldingInsert] reports another bus.
  void addChannelInsert(MixerChannel channel, EntityAddress fx) {
    if (!_started) return;
    final address = _addressOf(channel);
    if (address == null) return;
    final strip = _storedStrip(address);
    if (strip == null || strip.inserts.contains(fx)) return;
    final owner = busHoldingInsert(fx);
    if (owner != null && owner != address) {
      final ownerStrip = _storedStrip(owner);
      if (ownerStrip != null) {
        _persistInserts(owner, [
          for (final insert in ownerStrip.inserts)
            if (insert != fx) insert,
        ]);
      }
    }
    final patch = _patchOfInsert(fx);
    if (patch != null) {
      for (final command in PatchEffects(
        _mixRegistry,
      ).removeFromTracks(patch)) {
        command.apply();
        _recordCommand?.call(command);
      }
    }
    // Re-read after the possible move: address ≠ owner, so its inserts are
    // unchanged, but reading fresh keeps the append robust to that re-sync.
    final current = _storedStrip(address)?.inserts ?? const [];
    _persistInserts(address, [...current, fx]);
  }

  /// Removes the insert in [slot] of [channel] (racks design §5) — a journaled
  /// payload edit the sync detaches from the gateway chain. The fx entity itself
  /// survives (only its placement clears); it can be placed again. No-op when the
  /// slot is out of range.
  void removeChannelInsert(MixerChannel channel, int slot) {
    if (!_started || slot < 0) return;
    final address = _addressOf(channel);
    if (address == null) return;
    final strip = _storedStrip(address);
    if (strip == null || slot >= strip.inserts.length) return;
    _persistInserts(address, [...strip.inserts]..removeAt(slot));
  }

  /// Reorders [channel]'s insert chain by moving [fx] to the slot immediately
  /// **before** [before] (racks design §5, the drag-to-reorder gesture) — mirrors
  /// [moveChannelBefore] for strips. When [before] is not in the chain, [fx] goes
  /// to the tail. A journaled payload edit; no-op when [fx] is absent or the two
  /// are the same.
  void moveChannelInsertBefore(
    MixerChannel channel,
    EntityAddress fx,
    EntityAddress before,
  ) {
    if (!_started || fx == before) return;
    final address = _addressOf(channel);
    if (address == null) return;
    final strip = _storedStrip(address);
    if (strip == null) return;
    final next = [...strip.inserts];
    final fromIndex = next.indexOf(fx);
    if (fromIndex < 0) return;
    next.removeAt(fromIndex);
    final target = next.indexOf(before);
    next.insert(target < 0 ? next.length : target, fx);
    _persistInserts(address, next);
  }

  /// The `patch.` entities a **patcher insert** can be created from on [channel]
  /// (design `docs/design/patcher.md` §4 role 2, issue #225) — every patch that
  /// does **not** already have a wrapping `fx.` instance, in stable address order.
  /// A patch that already has a wrapper is offered through [availableFxFor] like
  /// any other fx instead (the wrapper is what moves / reorders), so the two
  /// picker sources never double-list a patch. Empty when [channel] has no backing
  /// strip or the project defines no patches.
  List<EntityAddress> availablePatchesToInsert(MixerChannel channel) {
    if (_addressOf(channel) == null) return const [];
    return [
      for (final patch in _allPatchAddresses())
        if (_patchInsertWrapperFor(patch) == null) patch,
    ];
  }

  /// Place [patch] as an insert effect on [channel] (design §4 role 2, issue
  /// #225) — the mix-INSERTS-area counterpart of source placement. Finds the
  /// patch's existing `patcherInsert` `fx.` wrapper or **creates** one (a journaled
  /// `fx.` entity of kind `patcherInsert` referencing [patch], so delete-impact on
  /// the patch lists it), then appends it to [channel]'s chain through
  /// [addChannelInsert] — inheriting the one-bus move-with-impact and reorder
  /// behaviour, so a patch behaves like any other insert. The engine materialises
  /// it as a `DspObject.patcherInsert` borrowing the patch's live native graph on
  /// the ensuing re-sync, so edits to the patch are heard live. A no-op before
  /// [start], for a channel with no backing strip, or an unknown patch.
  void addPatchInsert(MixerChannel channel, EntityAddress patch) {
    if (!_started) return;
    if (_addressOf(channel) == null) return;
    if (_mixRegistry.entityAt(patch) == null) return;
    final wrapper = _patchInsertWrapperFor(patch) ?? _createPatchInsert(patch);
    addChannelInsert(channel, wrapper);
  }

  /// The address of the `fx.` `patcherInsert` instance wrapping [patch], or `null`
  /// when no wrapper exists yet — a wrapper is canonical per patch, so a patch is
  /// inserted through one `fx.` entity that then obeys the one-bus invariant.
  EntityAddress? _patchInsertWrapperFor(EntityAddress patch) {
    for (final address in _allFxAddresses()) {
      final def = _fxDefinitionAt(address);
      if (def != null &&
          def.kind == FxKind.patcherInsert &&
          def.patch == patch) {
        return address;
      }
    }
    return null;
  }

  /// Create the wrapping `fx.` entity of kind `patcherInsert` referencing [patch]
  /// — a journaled create whose declared `fx → patch` reference feeds the
  /// back-reference index (so the patch's delete-impact lists it, and a rename of
  /// the patch refactors it). Named after the patch's leaf, uniquified in the fx
  /// namespace. Returns the new wrapper's address.
  EntityAddress _createPatchInsert(EntityAddress patch) {
    final definition = FxDefinition(kind: FxKind.patcherInsert, patch: patch);
    final address = _freshFxAddress(NameSlug.of(patch.name, fallback: 'patch'));
    final command = CreateEntityCommand(
      _mixRegistry,
      address,
      payload: definition.toJson(),
      references: definition.references,
    );
    command.apply(); // notifies → _syncChannelsFromRegistry materialises it
    _recordCommand?.call(command);
    return address;
  }

  /// A free top-level `fx.` address for [leaf], suffixed until unused.
  EntityAddress _freshFxAddress(String leaf) {
    EntityAddress at(String name) =>
        EntityAddress(kind: RegistryKinds.fx, segments: [name]);
    var segment = leaf;
    var n = 2;
    while (_mixRegistry.contains(at(segment))) {
      segment = '${leaf}_$n';
      n++;
    }
    return at(segment);
  }

  /// The `fx.` instance at [address] decoded into its typed [FxDefinition], or
  /// `null` when nothing fx-shaped sits there.
  FxDefinition? _fxDefinitionAt(EntityAddress address) {
    final payload = _mixRegistry.entityAt(address)?.payload;
    if (payload is FxDefinition) return payload;
    if (payload is Map) {
      try {
        return FxDefinition.fromJson(payload.cast<String, Object?>());
      } on FormatException {
        return null;
      }
    }
    return null;
  }

  /// Every `patch.` entity address in the registry, walking groups so a grouped
  /// patch is reached at its real address, in stable address order.
  List<EntityAddress> _allPatchAddresses() {
    final out = <EntityAddress>[];
    void visit(RegistryNode node, EntityAddress address) {
      if (node is RegistryEntity) out.add(address);
      if (node is RegistryGroup) {
        for (final child in node.children) {
          visit(child, address.child(child.name));
        }
      }
    }

    for (final child in _mixRegistry.childrenOfKind(RegistryKinds.patch)) {
      visit(
        child,
        EntityAddress(kind: RegistryKinds.patch, segments: [child.name]),
      );
    }
    out.sort((a, b) => a.format().compareTo(b.format()));
    return out;
  }

  /// Every `fx.` instance address in the registry, walking groups so a grouped
  /// effect is reached at its real address, in stable address order. Only entities
  /// that decode to a valid [FxDefinition] are returned (a group node or a
  /// malformed payload is skipped).
  List<EntityAddress> _allFxAddresses() {
    final out = <EntityAddress>[];
    void visit(RegistryNode node, EntityAddress address) {
      if (node is RegistryEntity && fxKindOf(address) != null) {
        out.add(address);
      }
      if (node is RegistryGroup) {
        for (final child in node.children) {
          visit(child, address.child(child.name));
        }
      }
    }

    for (final child in _mixRegistry.childrenOfKind(RegistryKinds.fx)) {
      visit(
        child,
        EntityAddress(kind: RegistryKinds.fx, segments: [child.name]),
      );
    }
    out.sort((a, b) => a.format().compareTo(b.format()));
    return out;
  }

  void _flushSendGesture(({EntityAddress address, int slot}) gesture) {
    final strip = _storedStrip(gesture.address);
    if (strip == null || gesture.slot >= strip.sends.length) return;
    _persistSends(
      gesture.address,
      _withSendAt(
        strip.sends,
        gesture.slot,
        strip.sends[gesture.slot].copyWith(level: _sendGestureLevel),
      ),
    );
  }

  /// The [MixStrip] stored in the entity **or group bus** at [address], or `null`
  /// when nothing sits there. A send may live on either (design §3).
  MixStrip? _storedStrip(EntityAddress address) {
    final payload = _mixRegistry.nodeAt(address) is RegistryGroup
        ? _mixRegistry.groupAt(address)?.payload
        : _mixRegistry.entityAt(address)?.payload;
    if (payload is MixStrip) return payload;
    if (payload is Map) {
      return MixStrip.fromJson(payload.cast<String, Object?>());
    }
    return null;
  }

  /// [sends] with [send] placed at [slot], padded with copies of the slot before
  /// it when [slot] is past the end (sends are dense, slot = index).
  List<MixSend> _withSendAt(List<MixSend> sends, int slot, MixSend send) {
    final next = [...sends];
    while (next.length <= slot) {
      next.add(send);
    }
    next[slot] = send;
    return next;
  }

  List<MixSend> _withSendRemovedAt(List<MixSend> sends, int slot) =>
      [...sends]..removeAt(slot);

  /// Writes [sends] into the `mix.` node at [address] as a journaled payload
  /// command (de-duped by JSON like [_persistChannelState]); the ensuing sync
  /// reconciles the gateway. Handles both an entity strip and a group bus.
  void _persistSends(EntityAddress address, List<MixSend> sends) {
    final strip = _storedStrip(address);
    if (strip == null) return;
    _persistStripPayload(address, strip.copyWith(sends: sends).toJson());
  }

  /// Writes [inserts] into the `mix.` node at [address] as a journaled payload
  /// command (racks design §5) — the placement/reorder/remove path, de-duped by
  /// JSON; the ensuing sync re-materialises the bus's insert chain.
  ///
  /// The payload is a JSON map (the journal contract), not a `ReferenceSource`,
  /// so the registry keeps the *old* references on the payload edit. Re-point the
  /// back-reference index at the strip's new references (send targets + insert
  /// effects, incl. a `patcherInsert` wrapper) so `mix.inserts → fx` delete-impact
  /// and rename-refactor stay correct — the mirror of `updateVoice` (design §4,
  /// racks §5; issue #225 relies on it so deleting an inserted patcher wrapper
  /// lists the bus). Only the leaf-strip (entity) path is re-pointed here.
  void _persistInserts(EntityAddress address, List<EntityAddress> inserts) {
    final strip = _storedStrip(address);
    if (strip == null) return;
    final next = strip.copyWith(inserts: inserts);
    _persistStripPayload(address, next.toJson());
    if (_mixRegistry.nodeAt(address) is! RegistryGroup &&
        _mixRegistry.referencesOf(address) != next.references) {
      _mixRegistry.setReferences(address, next.references);
    }
  }

  /// Applies [payload] to the `mix.` entity **or group bus** at [address] as a
  /// journaled payload command, de-duped by encoded JSON so a write landing on the
  /// stored value never dirties the project or bloats the journal. The shared tail
  /// of every strip-payload edit (sends, inserts).
  void _persistStripPayload(
    EntityAddress address,
    Map<String, Object?> payload,
  ) {
    final node = _mixRegistry.nodeAt(address);
    final currentPayload = node is RegistryGroup
        ? node.payload
        : _mixRegistry.entityAt(address)?.payload;
    if (jsonEncode(currentPayload) == jsonEncode(payload)) return;
    final command = node is RegistryGroup
        ? UpdateGroupPayloadCommand(_mixRegistry, address, payload)
        : UpdateEntityPayloadCommand(_mixRegistry, address, payload);
    command.apply();
    _recordCommand?.call(command);
  }

  /// Publishes [channel]'s current live state (voice, volume, mute, solo) into
  /// its `mix.` registry entity as a journaled [UpdateEntityPayloadCommand] — the
  /// payload-edit path issue #135 built and #136 reuses for the mix epic. The
  /// parts a [MixerChannel] does not model — the return flag and sends (issue
  /// #166) — are read back off the stored payload and preserved. De-duped by
  /// encoded JSON, so a set that lands on the already-stored value (or restoring a
  /// strip to disk state) never dirties the project or bloats the journal. No-op
  /// when the channel has no backing entity (e.g. the master).
  void _persistChannelState(MixerChannel channel) {
    final address = _addressOf(channel);
    if (address == null) return;
    // A group bus stores its state on the group's own payload (design §3), a
    // strip on the entity's — persist to whichever sits at the address.
    final node = _mixRegistry.nodeAt(address);
    final currentPayload = node is RegistryGroup
        ? node.payload
        : _mixRegistry.entityAt(address)?.payload;
    if (node == null) return;
    final existing = currentPayload is Map
        ? MixStrip.fromJson(currentPayload.cast<String, Object?>())
        : const MixStrip(voice: 1);
    final payload = existing
        .copyWith(
          voice: channel.voice,
          volume: channel.volume,
          muted: channel.muted,
          soloed: channel.soloed,
        )
        .toJson();
    if (jsonEncode(currentPayload) == jsonEncode(payload)) return;
    final command = node is RegistryGroup
        ? UpdateGroupPayloadCommand(_mixRegistry, address, payload)
        : UpdateEntityPayloadCommand(_mixRegistry, address, payload);
    command.apply(); // notifies → _syncChannelsFromRegistry keeps the channel
    _recordCommand?.call(command);
  }

  /// Tells live code about the faders that moved without the project changing
  /// (issue #722).
  void _mirrorTrackVolumes() {
    for (final strip in tracks.strips) {
      _mirrorBinder.syncVolume(strip.address, strip.volume);
    }
  }

  void _emit(Timer _) {
    if (!_started) return;
    // The device-loss watch (issue #410). libyse offers no device-change event,
    // so this tick is the only place an interface pulled mid-set can be noticed
    // — and an unplugged cable goes through no `switchAudioDevice`, so without
    // it the commonest loss of all would be the one nothing retried.
    _audio.observeLiveState();
    final sampleRate = _gateway.activeSampleRate;
    final latencyMs = sampleRate > 0
        ? (_gateway.activeOutputLatency / sampleRate) * 1000
        : 0.0;
    final bufferSize = _gateway.activeBufferSize;
    // Fold the engine's raw device-stall gauge through the tracker rather than
    // publishing it (issue #350): at a 16 ms control tick a healthy device reads
    // `1` routinely, so only a run long enough to outlast the device's callback
    // period counts, and it counts once.
    _stallTracker.sample(
      deviceStallTicks: _gateway.deviceStallTicks,
      sampleRate: sampleRate,
      bufferSize: bufferSize,
    );
    final masterPeak = _gateway.masterPeak;
    _masterChannel.applyPeak(masterPeak);
    // The master strip shows one meter bar per speaker output (design §6): read
    // the live output count + per-output peaks straight off the gateway, so the
    // bar count follows a device/layout swap without a restart. User strips keep
    // their single post meter, so only the master gets per-output peaks.
    final outputCount = _gateway.masterOutputCount;
    _masterChannel.applyOutputPeaks([
      for (var output = 0; output < outputCount; output++)
        _gateway.masterPeakOutput(output),
    ]);
    for (final ch in _userChannels) {
      ch.applyPeak(_gateway.channelPeak(ch.id));
    }
    tracks.updateMeters();
    // Here, so that a drag does not run a script for each of its steps.
    _mirrorTrackVolumes();
    _telemetry.add(
      EngineTelemetry(
        cpuLoad: _gateway.cpuLoad,
        audioStalls: _stallTracker.stalls,
        deviceStallTicks: _stallTracker.ticks,
        peakStallTicks: _stallTracker.peakTicks,
        masterPeak: masterPeak,
        sampleRate: sampleRate,
        bufferSize: bufferSize,
        latencyMs: latencyMs,
      ),
    );
  }

  /// Release stream + notifier resources — [stop] plus everything [start] does
  /// not own. Called when the host widget tree is permanently torn down: the
  /// app's own `dispose` when it owns the engine, and every test tear-down.
  ///
  /// Completes once the native session is closed, which waits for the files the
  /// patches are still writing ([stop]).
  Future<void> dispose() async {
    final stopped = stop();
    // Releases the recovery timer for good (issue #410).
    _audio.dispose();
    _mirrorBinder.dispose();
    _mixRegistry.removeListener(_syncChannelsFromRegistry);
    if (_ownsMixRegistry) _mixRegistry.dispose();
    _testSignal.dispose();
    _masterChannel.dispose();
    tracks.dispose();
    _channels.dispose();
    _mixTree.dispose();
    _returns.dispose();
    _lastAudioNotice.dispose();
    _lastPatchNotice.dispose();
    _lastStateNotice.dispose();
    await stopped;
    await _telemetry.close();
  }
}

/// A `mix.` node flattened out of the tree for reconciliation: its [address],
/// the [parentAddress] its gateway channel hangs from (`null` = master, or a
/// return outside the tree), whether it is a return ([isReturn]), whether it is
/// a group bus ([isGroup] — a framed section in the rack), and the [strip]
/// payload driving its voice / volume / mute / solo / sends.
class _MixNode {
  _MixNode(
    this.address,
    this.parentAddress,
    this.isReturn,
    this.isGroup,
    this.strip,
  );

  final EntityAddress address;
  final EntityAddress? parentAddress;
  final bool isReturn;
  final bool isGroup;
  final MixStrip strip;
}

/// Mutable scratch node used while nesting the flat [_MixNode] list into the
/// immutable [MixTreeNode] forest [PhiEngine.mixTree] exposes.
class _MixTreeBuilder {
  _MixTreeBuilder(this.channel, this.address, this.isGroup);

  final MixerChannel channel;
  final EntityAddress address;
  final bool isGroup;
  final List<_MixTreeBuilder> children = [];

  MixTreeNode freeze() => MixTreeNode(
    channel: channel,
    address: address,
    isGroup: isGroup,
    children: List<MixTreeNode>.unmodifiable(children.map((c) => c.freeze())),
  );
}

/// The engine's live handle on a materialised `mix.` channel: its [channel]
/// (identity + live volume/mute/solo/peak), whether it is a return, the gateway
/// [parentId] currently applied (so a re-parent is only issued on a real change),
/// and the aux sends already wired ([appliedSends], keyed by slot) so the second
/// pass re-sends only what changed.
class _MaterialisedChannel {
  _MaterialisedChannel(this.channel, {required this.isReturn, this.parentId});

  final MixerChannel channel;
  final bool isReturn;
  int? parentId;
  final Map<int, _AppliedSend> appliedSends = {};
}

/// One aux send already wired at the gateway — the target return id, the last
/// level pushed, and the pre/post-fader tap — so the sync diffs against it.
class _AppliedSend {
  _AppliedSend(this.returnId, this.level, this.preFader);

  final int returnId;
  double level;
  final bool preFader;
}
