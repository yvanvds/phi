import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/project/project_registry.dart';
import '../../../domain/tracks/devices/device_params.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_tree.dart';
import '../../bridge/fx_gateway.dart';
import '../../bridge/midi_gateway.dart';
import '../../bridge/midi_input_event.dart';
import '../../bridge/patch_clock.dart';
import '../../bridge/synth_gateway.dart';
import '../../bridge/yse_gateway.dart';
import '../click_guide.dart';
import '../frame_client.dart';
import '../playback_stage.dart';
import 'live_device_values.dart';
import 'note_preview.dart';
import 'subtree_move.dart';
import 'track_buses.dart';
import 'track_effects.dart';
import 'track_input.dart';
import 'track_instruments.dart';
import 'track_notes.dart';
import 'track_players.dart';
import 'track_recorder.dart';
import 'track_strip.dart';
import 'track_strip_node.dart';

/// The project's `track.` entities as they sound (design
/// `docs/design/tracks.md` §3–§4): per track an engine channel, its own
/// instrument, its effects on that channel, what it plays, and what is played and
/// recorded on it from the MIDI input (§8).
///
/// It follows the project and never writes to it: [record] is told how. To change
/// a track, run a registry command. [setLiveVolume], [setLiveMuted] and
/// [setLiveSendLevel] are for what must be heard without being saved: each step of
/// a drag, before the one command at its end, a state's mix levels, and later live
/// code.
///
/// The engine calls [syncBuses] and [syncDevices] on every project change, and
/// creates patches in between, since an effect can borrow one.
class LiveTracks implements FrameClient {
  LiveTracks({
    required YseGateway gateway,
    SynthGateway? synthGateway,
    FxGateway? fxGateway,
    MidiGateway? midiGateway,
    int? Function(EntityAddress patch)? patchInstanceId,
    PatchClock? Function(EntityAddress domain)? clockOf,
    PlaybackStage? Function()? stage,
    CustomTransformRegistry? Function()? customTransforms,
    double Function()? bufferSeconds,
    int Function()? countInBars,
  }) : _buses = TrackBuses(gateway),
       _stage = stage ?? (() => null) {
    instruments = TrackInstruments(
      synthGateway: synthGateway,
      midiGateway: midiGateway,
      channelIdAt: _buses.channelIdAt,
    );
    _effects = TrackEffects(
      gateway: fxGateway,
      channelIdAt: _buses.channelIdAt,
      patchInstanceId: patchInstanceId ?? (_) => null,
    );
    players = TrackPlayers(
      midiGateway: midiGateway,
      instruments: instruments,
      clockOf: clockOf ?? (_) => null,
      stage: _stage,
      customTransforms: customTransforms ?? () => null,
      bufferSeconds: bufferSeconds ?? () => 0,
    );
    _notes = TrackNotes(
      instruments: instruments,
      stage: _stage,
      customTransforms: customTransforms ?? () => null,
    );
    recorder = TrackRecorder(
      players: players,
      countInBars: countInBars ?? () => 0,
    );
    input.addListener(_followArmed);
    players.origins.addListener(_followArmed);
    _inputEvents = midiGateway?.inputEvents.listen(_onInput);
  }

  final TrackBuses _buses;
  late final TrackEffects _effects;
  late final TrackNotes _notes;
  final LiveDeviceValues _deviceValues = LiveDeviceValues();
  final PlaybackStage? Function() _stage;
  StreamSubscription<MidiInputEvent>? _inputEvents;

  /// The instrument of each track, for playback and for trying notes.
  late final TrackInstruments instruments;

  /// Launches and stops the clips. Without a `clockOf` and a `stage` nothing
  /// plays.
  late final TrackPlayers players;

  /// The armed track, which plays from the MIDI input. Change it with [arm].
  late final TrackInput input = TrackInput(
    play: playNote,
    release: releaseNote,
  );

  /// Records what is played on the armed track. Start it with [record].
  late final TrackRecorder recorder;

  late final NotePreview _preview = NotePreview(
    play: playNote,
    release: releaseNote,
  );

  final ValueNotifier<ClickGuide?> _clickGuide = ValueNotifier(null);

  /// What the metronome follows: the time domain of the armed track, or `null` when
  /// none is armed.
  ValueListenable<ClickGuide?> get clickGuide => _clickGuide;

  ProjectRegistry? _registry;

  /// The project's tracks, with the device parameters that live code has set.
  List<(EntityAddress, TrackPayload)> _tracks = const [];
  Map<EntityAddress, EntityAddress> _moves = const {};
  Map<EntityAddress, EntityAddress> _lastMoves = const {};

  /// The tracks and groups as a tree, in project order. Notifies only when the
  /// structure changes; a [TrackStrip] notifies for itself.
  ValueListenable<List<TrackStripNode>> get tree => _buses.tree;

  /// The returns, in project order.
  ValueListenable<List<TrackStrip>> get returns => _buses.returns;

  /// Every strip: the tracks and groups in project order, a group before what is
  /// in it, and then the returns.
  Iterable<TrackStrip> get strips => [
    for (final node in tree.value) ...node.strips,
    ...returns.value,
  ];

  /// The strip of the track, group or return at [address], or `null`.
  TrackStrip? stripAt(EntityAddress address) => _buses.stripAt(address);

  /// The engine channel of the track, group or return at [address], or `null`.
  int? channelIdAt(EntityAddress address) => _buses.channelIdAt(address);

  /// The channel a patch placed on the track at [address] plays on, or `null`.
  ///
  /// The old address of the last move counts too, until a track is added, moved
  /// or removed: a command updates the patch only after the move.
  int? sourceChannelIdAt(EntityAddress address) {
    final moved = _lastMoves[address];
    return channelIdAt(address) ?? (moved == null ? null : channelIdAt(moved));
  }

  /// Sets a fader (`0..1`) without changing the project. It holds until the
  /// saved volume of that track changes.
  void setLiveVolume(EntityAddress track, double volume) =>
      _buses.setLiveVolume(track, volume);

  /// Mutes or unmutes without changing the project, like [setLiveVolume].
  void setLiveMuted(EntityAddress track, {required bool muted}) =>
      _buses.setLiveMuted(track, muted: muted);

  /// Sets the level (`0..1`) of one send without changing the project, like
  /// [setLiveVolume].
  void setLiveSendLevel(EntityAddress track, int slot, double level) =>
      _buses.setLiveSendLevel(track, slot, level);

  // Live code --------------------------------------------------------------------

  /// The fader follows a [volume] that live code sent straight to the engine
  /// channel of [track].
  void volumeArrived(EntityAddress track, double volume) =>
      _buses.volumeArrived(track, volume);

  /// Sets a parameter of a device (`DeviceParams`) without changing the project.
  /// It holds until that same parameter changes there. Whether there is one.
  bool setLiveDeviceParam(
    EntityAddress track,
    String device,
    String param,
    double value,
  ) {
    final changed = _deviceValues.set(track, device, param, value);
    if (changed == null) return false;
    _tracks = [
      for (final (address, payload) in _tracks)
        (address, address == track ? changed : payload),
    ];
    // Without an audio session there is nothing to change yet.
    if (channelIdAt(track) == null) return true;
    switch (changed.deviceNamed(device)!.section) {
      case DeviceSection.midi:
        players.changeDevices(track, changed as Track);
      case DeviceSection.instrument:
        instruments.sync(_tracks, const {});
      case DeviceSection.effects:
        _effects.sync(_tracks, const {});
    }
    return true;
  }

  /// The value of a device parameter as it sounds, or `null` when there is none.
  double? liveDeviceParam(EntityAddress track, String device, String param) {
    final found = _deviceValues.at(track)?.deviceNamed(device);
    return found == null ? null : DeviceParams.named(found, param)?.value;
  }

  /// Plays a note on [track] until [releaseNote]. [velocity] is `0..1`.
  void playNote(
    EntityAddress track, {
    required int pitch,
    required double velocity,
  }) {
    if (_deviceValues.at(track) case final Track payload) {
      _notes.on(track, payload, pitch: pitch, velocity: velocity);
    }
  }

  /// Releases [pitch] on [track], or all notes from [playNote].
  void releaseNote(EntityAddress track, {int? pitch}) =>
      _notes.off(track, pitch: pitch);

  // The keyboard -----------------------------------------------------------------

  /// Lets [track] play from the MIDI input, or no track for `null`. Another track
  /// than before ends the recording, and keeps its notes.
  void arm(EntityAddress? track) {
    if (track == input.armed) return;
    if (track != null && _trackAt(track) == null) return;
    recorder.stop();
    input.arm(track);
  }

  /// Arms [track], or disarms it when it is armed.
  void toggleArm(EntityAddress track) =>
      arm(track == input.armed ? null : track);

  /// Arms the track of [slot] and records into it. See [TrackRecorder.record].
  bool record(
    SlotLocation slot, {
    required bool grow,
    required TakeWriter write,
  }) {
    arm(slot.track);
    return recorder.record(slot, grow: grow, write: write);
  }

  /// Lets a note be heard on [track] for a moment. [velocity] is `0..1`.
  void previewNote(
    EntityAddress track, {
    required int pitch,
    required double velocity,
  }) => _preview.play(track, pitch: pitch, velocity: velocity);

  void _onInput(MidiInputEvent event) {
    if (input.armed == null) return;
    final velocity = event.velocity / 127;
    switch (event.type) {
      case MidiInputEventType.noteOn:
        input.noteOn(event.note, velocity);
        recorder.noteOn(event.note, velocity);
      case MidiInputEventType.noteOff:
        input.noteOff(event.note);
        recorder.noteOff(event.note);
    }
  }

  Track? _trackAt(EntityAddress address) => switch (_deviceValues.at(address)) {
    final Track track => track,
    _ => null,
  };

  void _followArmed() {
    final armed = input.armed;
    final track = armed == null ? null : _trackAt(armed);
    _clickGuide.value = track == null
        ? null
        : players.clickGuideOf(track.domain);
  }

  // Frames -----------------------------------------------------------------------

  @override
  bool get needsFrames => players.needsFrames || recorder.needsFrames;

  @override
  void onFrame() {
    players.onFrame();
    recorder.onFrame();
    _stage()?.updateTicker();
  }

  // Following the project --------------------------------------------------------

  /// First half of following [registry]: the channels, their volumes and sends.
  void syncBuses(ProjectRegistry registry) {
    _registry = registry;
    final tracks = TrackTree(registry).all;
    final wanted = {for (final (address, _) in tracks) address};
    final known = _buses.addresses.toSet();
    final gone = known.difference(wanted);
    final appeared = wanted.difference(known);
    _moves = SubtreeMove.match(gone, appeared);
    if (gone.isNotEmpty || appeared.isNotEmpty) _lastMoves = _moves;
    _buses.sync(tracks, _moves);
    _tracks = _deviceValues.follow(tracks, _moves);
  }

  /// Second half, right after [syncBuses]: the instruments, the effects and what
  /// plays, and then the channels of removed tracks go.
  void syncDevices() {
    players.rekey(_moves);
    _notes.rekey(_moves);
    _preview.rekey(_moves);
    input.rekey(_moves);
    instruments.sync(_tracks, _moves);
    _effects.sync(_tracks, _moves);
    if (_registry case final registry?) players.sync(registry, _tracks);
    _moves = const {};
    _buses.destroyRetired();
    // The recording of a track that is gone ends by itself on the next frame.
    if (input.armed case final armed? when _trackAt(armed) == null) {
      input.arm(null);
    }
    _followArmed();
  }

  /// Reads the meters, and moves the `coarsePosition` of what plays along with them.
  /// The engine calls this on its telemetry tick.
  void updateMeters() {
    _buses.updateMeters();
    players.showPositions();
  }

  /// Releases every sounding note.
  void allNotesOff() {
    instruments.allNotesOff();
    _forgetNotes();
  }

  /// Stops everything now. A recording ends and keeps its notes. The armed track
  /// stays armed.
  void panic() {
    recorder.stop();
    players.stopAll();
    allNotesOff();
  }

  void _forgetNotes() {
    _notes.clear();
    _preview.clear();
    input.clear();
  }

  /// Stops what plays, for as long as the engine is away: the next sync launches it
  /// again. A recording ends and keeps its notes. Call it while the project can
  /// still be changed and the MIDI output is open.
  void suspend() {
    recorder.stop();
    players.release();
  }

  /// Frees everything in the engine but keeps the strips, for an audio restart.
  /// The next sync launches again what played. It does not save a recording:
  /// [suspend] does.
  void release() {
    recorder.abandon();
    players.release();
    _forgetNotes();
    instruments.release();
    _effects.release();
    _buses.release();
  }

  /// [release], and forgets the strips as well, for another project.
  void clear() {
    release();
    input.arm(null);
    players.clear();
    _registry = null;
    _tracks = const [];
    _deviceValues.clear();
    _lastMoves = const {};
    _buses.clear();
  }

  void dispose() {
    unawaited(_inputEvents?.cancel());
    clear();
    players.origins.removeListener(_followArmed);
    players.dispose();
    recorder.dispose();
    input.dispose();
    _clickGuide.dispose();
    instruments.dispose();
    _buses.dispose();
  }
}
