import 'package:flutter/foundation.dart';

import '../../../domain/midi/custom_transform_registry.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/project/project_registry.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_tree.dart';
import '../../bridge/fx_gateway.dart';
import '../../bridge/midi_gateway.dart';
import '../../bridge/patch_clock.dart';
import '../../bridge/synth_gateway.dart';
import '../../bridge/yse_gateway.dart';
import '../playback_stage.dart';
import 'subtree_move.dart';
import 'track_buses.dart';
import 'track_effects.dart';
import 'track_instruments.dart';
import 'track_players.dart';
import 'track_strip.dart';
import 'track_strip_node.dart';

/// The project's `track.` entities as they sound (design
/// `docs/design/tracks.md` §3–§4): per track an engine channel, its own
/// instrument, its effects on that channel, and what it plays.
///
/// It follows the project and never writes to it. To change a track, run a
/// registry command. [setLiveVolume], [setLiveMuted] and [setLiveSendLevel] are
/// for what must be heard without being saved: each step of a drag, before the
/// one command at its end, a state's mix levels, and later live code.
///
/// The engine calls [syncBuses] and [syncDevices] on every project change, and
/// creates patches in between, since an effect can borrow one.
class LiveTracks {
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
  }) : _buses = TrackBuses(gateway) {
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
      stage: stage ?? () => null,
      customTransforms: customTransforms ?? () => null,
      bufferSeconds: bufferSeconds ?? () => 0,
    );
  }

  final TrackBuses _buses;
  late final TrackEffects _effects;

  /// The instrument of each track, for playback and for trying notes.
  late final TrackInstruments instruments;

  /// Launches and stops the clips. Without a `clockOf` and a `stage` nothing
  /// plays.
  late final TrackPlayers players;

  ProjectRegistry? _registry;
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

  /// First half of following [registry]: the channels, their volumes and sends.
  void syncBuses(ProjectRegistry registry) {
    _registry = registry;
    _tracks = TrackTree(registry).all;
    final wanted = {for (final (address, _) in _tracks) address};
    final known = _buses.addresses.toSet();
    final gone = known.difference(wanted);
    final appeared = wanted.difference(known);
    _moves = SubtreeMove.match(gone, appeared);
    if (gone.isNotEmpty || appeared.isNotEmpty) _lastMoves = _moves;
    _buses.sync(_tracks, _moves);
  }

  /// Second half, right after [syncBuses]: the instruments, the effects and what
  /// plays, and then the channels of removed tracks go.
  void syncDevices() {
    players.rekey(_moves);
    instruments.sync(_tracks, _moves);
    _effects.sync(_tracks, _moves);
    if (_registry case final registry?) players.sync(registry, _tracks);
    _moves = const {};
    _buses.destroyRetired();
  }

  /// Reads the meters. The engine calls this on its telemetry tick.
  void updateMeters() => _buses.updateMeters();

  /// Releases every sounding note.
  void allNotesOff() => instruments.allNotesOff();

  /// Frees everything in the engine but keeps the strips, for an audio restart.
  /// The next sync launches again what played.
  void release() {
    players.release();
    instruments.release();
    _effects.release();
    _buses.release();
  }

  /// [release], and forgets the strips as well, for another project.
  void clear() {
    release();
    players.clear();
    _registry = null;
    _tracks = const [];
    _lastMoves = const {};
    _buses.clear();
  }

  void dispose() {
    clear();
    players.dispose();
    instruments.dispose();
    _buses.dispose();
  }
}
