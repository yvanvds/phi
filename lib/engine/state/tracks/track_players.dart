import 'package:flutter/foundation.dart';

import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/midi/midi_clip.dart';
import '../../../domain/midi/store/clip_document.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/project/project_registry.dart';
import '../../../domain/project/registry_entity.dart';
import '../../../domain/project/registry_group.dart';
import '../../../domain/project/registry_kinds.dart';
import '../../../domain/project/registry_node.dart';
import '../../../domain/time_domains/time_domain.dart';
import '../../../domain/tracks/bar_grid.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/launch_quantisation.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../bridge/midi_gateway.dart';
import '../../bridge/patch_clock.dart';
import '../click_guide.dart';
import '../frame_client.dart';
import '../midi_output_user.dart';
import '../playback_stage.dart';
import 'external_track_instrument.dart';
import 'track_deck.dart';
import 'track_instrument.dart';
import 'track_instruments.dart';
import 'track_player.dart';

/// Launches and stops the clips of all tracks (design `docs/design/tracks.md`
/// §6).
///
/// Every track in a time domain runs on that domain's one published clock. A
/// launch or stop waits for the next bar or beat there. When nothing plays in the
/// domain, a launch is immediate and its beat becomes the start of bar 1.
///
/// The engine does the timing, on the audio thread. What runs on the frame ticker
/// here only follows it: edits, the scene agents, and what each [TrackPlayer]
/// shows.
class TrackPlayers implements FrameClient, MidiOutputUser {
  TrackPlayers({
    required this._midiGateway,
    required this._instruments,
    required this._clockOf,
    required this._stage,
    required this._customTransforms,
    required this._bufferSeconds,
  }) {
    _instruments.addListener(_connectInstruments);
  }

  final MidiGateway? _midiGateway;
  final TrackInstruments _instruments;
  final PatchClock? Function(EntityAddress domain) _clockOf;
  final PlaybackStage? Function() _stage;
  final CustomTransformRegistry? Function() _customTransforms;

  /// How long one buffer of the audio device lasts.
  final double Function() _bufferSeconds;

  ProjectRegistry? _registry;
  final Map<EntityAddress, TrackPlayer> _players = {};

  /// The beat of bar 1 on each clock that something plays on.
  final Map<PatchClock, double> _origins = {};

  final ValueNotifier<Map<PatchClock, double>> _heardOrigins = ValueNotifier(
    const {},
  );

  /// The beat of bar 1 on the clock of each time domain that something plays in.
  /// Notifies when one starts, starts over or falls silent.
  ValueListenable<Map<PatchClock, double>> get origins => _heardOrigins;

  /// Puts what is being recorded in a clip on top of what the project has.
  MidiClip Function(EntityAddress address, MidiClip clip)? withTake;

  /// The clips decoded from the project, by their stored payload. An edit stores
  /// a new payload.
  final Expando<MidiClip> _clips = Expando();

  final ValueNotifier<bool> _isPlaying = ValueNotifier(false);

  /// Whether any track plays or is about to.
  ValueListenable<bool> get isPlaying => _isPlaying;

  /// How far ahead, in seconds, a beat must be for the engine to be told in time.
  /// The clock reads up to a buffer behind the audio thread.
  double get _margin => _bufferSeconds() + 0.005;

  /// What a launch in a silent domain waits on top of [_margin], in seconds. A
  /// launch that comes this much later still makes the same beat, so two calls in
  /// a row start together.
  static const double _silentLead = 0.02;

  /// The player of the track at [track], or `null` when no track is there.
  TrackPlayer? at(EntityAddress track) => _players[track];

  /// The bars of [domain], or `null` while nothing plays in it.
  BarGrid? gridOf(EntityAddress domain) {
    final clock = _clockOf(domain);
    final origin = clock == null ? null : _origins[clock];
    return origin == null
        ? null
        : BarGrid(origin: origin, beatsPerBar: _beatsPerBarOf(domain));
  }

  /// What a click in [domain] follows, or `null` when the domain is gone.
  ClickGuide? clickGuideOf(EntityAddress domain) {
    final clock = _clockOf(domain);
    return clock == null
        ? null
        : ClickGuide(
            domain: domain,
            clock: clock,
            beatsPerBar: _beatsPerBarOf(domain),
            origin: _origins[clock],
          );
  }

  /// Launches [slots], each on the next boundary of its own track's domain:
  /// that of the slot, or [quantisation]. Pass slots that belong together in one
  /// call.
  ///
  /// In a silent domain, the launch comes [countInBars] after the start of bar 1.
  ///
  /// Returns the slots it skipped: the slot, its clip or the domain is gone.
  List<SlotLocation> launch(
    Iterable<SlotLocation> slots, {
    LaunchQuantisation? quantisation,
    int countInBars = 0,
  }) {
    final skipped = <SlotLocation>[];
    final launches = <(TrackPlayer, TrackSlot, LaunchQuantisation)>[];
    for (final location in slots) {
      final player = _players[location.track];
      final slot = player?.slotById(location.slotId);
      if (player == null || slot == null || !_canPlay(player, slot)) {
        skipped.add(location);
      } else {
        launches.add((player, slot, quantisation ?? slot.launch));
      }
    }
    if (launches.isEmpty) return skipped;
    for (final player in _players.values) {
      player.slotAtLastStop = null;
    }
    _launch(launches, countInBars: countInBars);
    return skipped;
  }

  /// Lets [slot] play on when its track plays it already, or launches it. The deck
  /// that plays it, or `null` when it cannot play. [countInBars] is as in [launch].
  TrackDeck? bringIn(SlotLocation slot, {int countInBars = 0}) {
    if (!_playsOn(slot.track, slot.slotId) &&
        launch([slot], countInBars: countInBars).isNotEmpty) {
      return null;
    }
    return _players[slot.track]?.lastDeck;
  }

  /// Stops [track], or every track in it when it is a group, on the next boundary:
  /// that of the slot it plays, or [quantisation]. A queued launch is dropped.
  void stop(EntityAddress track, {LaunchQuantisation? quantisation}) {
    for (final player in _players.values) {
      if (player.address != track && !player.address.isDescendantOf(track)) {
        continue;
      }
      player
        ..settle()
        ..stop((deck) {
          final next = deck.beatIn(_margin);
          return gridOf(deck.domain)
                  ?.next(quantisation ?? deck.slot.launch, next) ??
              next;
        }, margin: _margin);
    }
    _update();
  }

  /// Brings each track in [slots] to the slot with that id, or stops it for
  /// `null`, on its next boundary: what a state asks for. A track that already
  /// plays its slot plays on, and one that is not listed is left alone.
  ///
  /// Returns the slots it skipped, like [launch]. Their tracks are left alone.
  List<SlotLocation> match(Map<EntityAddress, String?> slots) {
    // The stops come last: until then a track that stops now still holds the
    // bars that the launches wait for.
    final skipped = launch([
      for (final MapEntry(key: track, value: id) in slots.entries)
        if (id != null && !_playsOn(track, id)) SlotLocation(track, id),
    ]);
    for (final MapEntry(key: track, value: id) in slots.entries) {
      if (id == null) stop(track);
    }
    return skipped;
  }

  /// Drops the queued launch or stop of [track]. What it plays now plays on.
  void cancel(EntityAddress track) {
    _players[track]
      ?..settle()
      ..cancel(margin: _margin);
    _update();
  }

  /// Stops every track now, and remembers what played for [play]. A launch that
  /// was still waiting is forgotten.
  void stopAll() {
    if (!needsFrames) return;
    // Right after a launch in silence, nothing plays yet.
    final isHeard = _players.values.any((player) => player.playing != null);
    for (final player in _players.values) {
      player
        ..slotAtLastStop = (isHeard ? player.playing : player.queued)?.id
        ..halt();
    }
    _update();
  }

  /// Launches the slots that played at the last [stopAll], or else [selected].
  /// Does nothing while a track plays.
  void play({SlotLocation? selected}) {
    if (needsFrames) return;
    final again = [
      for (final player in _players.values)
        if (player.slotAtLastStop case final id?)
          if (player.slotById(id) != null) SlotLocation(player.address, id),
    ];
    launch(again.isEmpty ? [?selected] : again);
  }

  // Live code --------------------------------------------------------------------

  /// The payload of each clip that plays without a slot, to find it again after a
  /// rename.
  Map<EntityAddress, Object> _looseClips = {};

  /// Plays [clip] on [track], from its slot there or, when it has none, from no
  /// slot at all. Without a [transpose] it is the one of the slot. [quantisation]
  /// is as in [launch].
  ///
  /// Whether it will play: not when the track, the clip or the domain is gone.
  bool playClip(
    EntityAddress track,
    EntityAddress clip, {
    int? transpose,
    LaunchQuantisation? quantisation,
  }) {
    final player = _players[track];
    if (player == null || _clipAt(clip) == null) return false;
    final slot = player.slotFor(clip, transpose: transpose);
    _followLooseClips();
    return launch([
      SlotLocation(track, slot.id),
    ], quantisation: quantisation).isEmpty;
  }

  /// Plays the track at [address] with the devices of [track] from now on: live
  /// code changed a parameter.
  void changeDevices(EntityAddress address, Track track) =>
      _players[address]?.applyTrack(address, track);

  /// The registry renames clips in slots, but knows nothing of a clip that plays
  /// without one. A clip that moved still has the same payload object.
  void _followLooseClips() {
    final registry = _registry;
    if (registry == null) return;
    final clips = {for (final p in _players.values) ...p.looseClips};
    final moves = <EntityAddress, EntityAddress>{};
    final payloads = <EntityAddress, Object>{};
    for (final clip in clips) {
      final entity = registry.entityAt(clip);
      final payload = entity == null ? _looseClips[clip] : entity.payload;
      final address = entity == null ? _clipHolding(payload) : clip;
      if (payload == null || address == null) continue;
      payloads[address] = payload;
      if (address != clip) moves[clip] = address;
    }
    _looseClips = payloads;
    if (moves.isEmpty) return;
    for (final player in _players.values) {
      player.moveLooseClips(moves);
    }
  }

  EntityAddress? _clipHolding(Object? payload) {
    EntityAddress? find(RegistryNode node, EntityAddress address) {
      if (node is RegistryEntity) {
        return identical(node.payload, payload) ? address : null;
      }
      for (final child in (node as RegistryGroup).children) {
        if (find(child, address.child(child.name)) case final found?) {
          return found;
        }
      }
      return null;
    }

    if (payload == null) return null;
    const kind = RegistryKinds.clip;
    for (final node in _registry!.childrenOfKind(kind)) {
      final address = EntityAddress(kind: kind, segments: [node.name]);
      if (find(node, address) case final found?) return found;
    }
    return null;
  }

  // Following the project ------------------------------------------------------

  /// Takes over the new addresses of tracks that were renamed or regrouped.
  /// [moves] is old → new. Call it before the instruments follow.
  void rekey(Map<EntityAddress, EntityAddress> moves) {
    final moved = {
      for (final MapEntry(key: from, value: to) in moves.entries)
        to: ?_players.remove(from),
    };
    for (final MapEntry(key: address, value: player) in moved.entries) {
      _players[address] = player..applyTrack(address, player.track);
    }
  }

  /// Follows [registry] and its [tracks]. The clocks and the instruments must be
  /// up to date.
  ///
  /// A track whose domain changed while it plays, launches its slot again on the
  /// next bar of the new one. So does everything [release] interrupted.
  void sync(
    ProjectRegistry registry,
    List<(EntityAddress, TrackPayload)> tracks,
  ) {
    _registry = registry;
    _followLooseClips();
    final payloads = {
      for (final (address, payload) in tracks)
        if (payload is Track) address: payload,
    };
    for (final address in _players.keys.toList()) {
      if (!payloads.containsKey(address)) _players.remove(address)!.dispose();
    }
    for (final MapEntry(key: address, value: track) in payloads.entries) {
      (_players[address] ??= TrackPlayer(
        address,
        track,
      )).applyTrack(address, track);
    }
    final again = [
      for (final player in _players.values)
        if (_slotToRelaunch(player..settle()) case final slot?)
          if (_canPlay(player, slot)) (player, slot, LaunchQuantisation.bar),
    ];
    _follow();
    if (again.isNotEmpty) _launch(again);
    _update();
  }

  /// Frees everything in the engine, for an audio restart. The next [sync]
  /// launches what played again.
  void release() {
    for (final player in _players.values) {
      player.release();
    }
    _update();
  }

  /// [release], and forgets the tracks: another project.
  void clear() {
    release();
    final players = _players.values.toList();
    _players.clear();
    for (final player in players) {
      player.dispose();
    }
    _registry = null;
    _looseClips = {};
  }

  void dispose() {
    clear();
    _instruments.removeListener(_connectInstruments);
    _isPlaying.dispose();
    _heardOrigins.dispose();
  }

  // Frames ---------------------------------------------------------------------

  @override
  bool get needsFrames => _players.values.any((player) => player.isActive);

  @override
  void onFrame() {
    _follow();
    _update();
  }

  /// Moves the `coarsePosition` of every player.
  void showPositions() {
    for (final player in _players.values) {
      player.showPosition();
    }
  }

  // The MIDI output -------------------------------------------------------------

  @override
  void disconnectOutput() {
    for (final player in _players.values) {
      final instrument = _instruments.at(player.address);
      if (instrument is! ExternalTrackInstrument) continue;
      player.connect(null);
      instrument.allNotesOff();
    }
  }

  @override
  void connectOutput() => _connectInstruments();

  // Helpers --------------------------------------------------------------------

  /// Lets [track] play on when it plays the slot [id]. Whether it does: not when
  /// it is about to stop and that can no longer be taken back.
  bool _playsOn(EntityAddress track, String id) {
    final player = _players[track];
    if (player?.playing?.id != id || player?.track.slotById(id) == null) {
      return false;
    }
    cancel(track);
    return player!.playing?.id == id &&
        player.queued == null &&
        !player.isStopping;
  }

  void _launch(
    List<(TrackPlayer, TrackSlot, LaunchQuantisation)> launches, {
    int countInBars = 0,
  }) {
    final stage = _stage()!;
    for (final player in _players.values) {
      player.settle();
    }
    // First everything that takes time. The beats are worked out after it.
    final ready = [
      for (final (player, slot, quantisation) in launches)
        (player, _load(player, slot, stage), quantisation),
    ];
    for (final (player, deck, quantisation) in ready) {
      final beat = _launchBeat(deck, quantisation, countInBars);
      player.launch(deck, beat, margin: _margin);
    }
    _update();
  }

  bool _canPlay(TrackPlayer player, TrackSlot slot) =>
      _midiGateway != null &&
      _stage() != null &&
      _clockOf(player.track.domain) != null &&
      _clipAt(slot.clip) != null;

  TrackDeck _load(TrackPlayer player, TrackSlot slot, PlaybackStage stage) {
    final track = player.track;
    final clock = _clockOf(track.domain)!;
    final deck =
        player.takeSpare(clock) ??
        TrackDeck(
          domain: track.domain,
          clock: clock,
          transport: _midiGateway!.createTransportOn(clock),
          stage: stage,
          customTransforms: _customTransforms(),
        );
    return deck
      ..load(slot, _clipAt(slot.clip)!, track, _instrumentOf(player, stage));
  }

  double _launchBeat(
    TrackDeck deck,
    LaunchQuantisation quantisation,
    int countInBars,
  ) {
    if (!_players.values.any((player) => player.isActiveOn(deck.clock))) {
      final origin = deck.beatIn(_margin + _silentLead);
      _origins[deck.clock] = origin;
      return origin + countInBars * _beatsPerBarOf(deck.domain);
    }
    return gridOf(deck.domain)!.next(quantisation, deck.beatIn(_margin));
  }

  TrackInstrument? _instrumentOf(TrackPlayer player, PlaybackStage stage) {
    final instrument = _instruments.at(player.address);
    if (instrument is ExternalTrackInstrument) stage.openOutput();
    return instrument;
  }

  void _connectInstruments() {
    final stage = _stage();
    if (stage == null) return;
    for (final player in _players.values) {
      if (player.isActive) player.connect(_instrumentOf(player, stage));
    }
  }

  void _follow() {
    final context = _stage()?.liveContext();
    if (context == null) return;
    for (final player in _players.values.toList()) {
      if (!player.isActive) continue;
      player
        ..settle()
        ..follow(_clipAt, context, margin: _margin);
    }
  }

  /// What [player] has to launch again, or `null`: its slot when the audio
  /// restarted, or when it plays in another domain than its track is in now.
  TrackSlot? _slotToRelaunch(TrackPlayer player) {
    if (player.interruptedSlot case final id?) {
      player.interruptedSlot = null;
      return player.slotById(id);
    }
    final deck = player.lastDeck;
    if (deck == null) return null;
    final isLost = !identical(_clockOf(deck.domain), deck.clock);
    if (!isLost && deck.domain == player.track.domain) return null;
    final slot = deck.stop == null ? player.slotById(deck.slot.id) : null;
    // Without its clock it cannot play on until the new beat.
    if (isLost) player.halt();
    return slot;
  }

  void _update() {
    _origins.removeWhere(
      (clock, _) => !_players.values.any((player) => player.isActiveOn(clock)),
    );
    if (!mapEquals(_origins, _heardOrigins.value)) {
      _heardOrigins.value = Map.unmodifiable(_origins);
    }
    _isPlaying.value = needsFrames;
    _stage()?.updateTicker();
  }

  int _beatsPerBarOf(EntityAddress domain) =>
      switch (_registry?.entityAt(domain)?.payload) {
        final TimeDomain timeDomain => timeDomain.beatsPerBar,
        _ => TimeDomain.defaultBeatsPerBar,
      };

  MidiClip? _clipAt(EntityAddress address) {
    final clip = switch (_registry?.entityAt(address)?.payload) {
      final ClipDocument document => document.source,
      final Map<Object?, Object?> json =>
        _clips[json] ??= ClipDocument.sourceOf(json),
      _ => null,
    };
    return clip == null ? null : withTake?.call(address, clip) ?? clip;
  }
}
