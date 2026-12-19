import 'package:flutter/foundation.dart';

import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/instrument_device.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../bridge/midi_gateway.dart';
import '../../bridge/synth_gateway.dart';
import '../../bridge/synth_materialisation.dart';
import 'external_track_instrument.dart';
import 'synth_track_instrument.dart';
import 'track_instrument.dart';

/// The live instrument of each track (design `docs/design/tracks.md` §3).
///
/// A parameter edit goes to the sounding synth. A change the engine cannot make
/// in place (another kind, voice count, bank or sample) builds a new one.
///
/// Notifies when [at] gives a different answer for any track. What a track had
/// before is disposed only after the listeners ran, so a playing track can
/// disconnect from it and connect to the new one.
class TrackInstruments extends ChangeNotifier {
  TrackInstruments({
    required this._synthGateway,
    required this._midiGateway,
    required this._channelIdAt,
  });

  /// Every synth listens on this MIDI channel (`1..16`). They can all share it:
  /// no transport reaches more than one.
  static const int synthChannel = 1;

  final SynthGateway? _synthGateway;
  final MidiGateway? _midiGateway;
  final int? Function(EntityAddress track) _channelIdAt;

  final Map<EntityAddress, ({InstrumentDevice device, TrackInstrument live})>
  _instruments = {};

  /// What the track at [track] plays on, or `null`: it has no instrument, or it
  /// is switched off.
  TrackInstrument? at(EntityAddress track) {
    final instrument = _instruments[track];
    return instrument != null && instrument.device.active
        ? instrument.live
        : null;
  }

  /// Makes the instruments match [tracks]. Their channels must exist already.
  /// [moves] is old → new address for what was renamed or regrouped.
  void sync(
    List<(EntityAddress, TrackPayload)> tracks,
    Map<EntityAddress, EntityAddress> moves,
  ) {
    var changed = _rekey(moves);
    final devices = {
      for (final (address, payload) in tracks)
        if (payload case Track(:final instrument?)) address: instrument,
    };
    final retired = <TrackInstrument>[];
    for (final address in _instruments.keys.toList()) {
      if (devices.containsKey(address)) continue;
      retired.add(_instruments.remove(address)!.live);
      changed = true;
    }
    for (final MapEntry(key: address, value: device) in devices.entries) {
      final existing = _instruments[address];
      final kept = existing != null && _update(existing, device);
      final live = kept ? existing.live : _build(device);
      if (existing != null && !kept) retired.add(existing.live);
      if (live == null) {
        changed |= _instruments.remove(address) != null;
        continue;
      }
      _instruments[address] = (device: device, live: live);
      if (live is SynthTrackInstrument) _bind(live, _channelIdAt(address));
      if (!kept || existing.device.active != device.active) changed = true;
      if (kept && !device.active && existing.device.active) live.allNotesOff();
    }
    if (changed) notifyListeners();
    for (final instrument in retired) {
      instrument.dispose();
    }
  }

  void allNotesOff() {
    for (final instrument in _instruments.values) {
      instrument.live.allNotesOff();
    }
  }

  /// Frees every instrument. The next [sync] builds them again.
  void release() {
    if (_instruments.isEmpty) return;
    final retired = [for (final i in _instruments.values) i.live];
    _instruments.clear();
    notifyListeners();
    for (final instrument in retired) {
      instrument.dispose();
    }
  }

  @override
  void dispose() {
    release();
    super.dispose();
  }

  bool _rekey(Map<EntityAddress, EntityAddress> moves) {
    final moved = {
      for (final MapEntry(key: from, value: to) in moves.entries)
        to: ?_instruments.remove(from),
    };
    _instruments.addAll(moved);
    return moved.isNotEmpty;
  }

  /// Takes [device] over on the live instrument. `false` when that needs a new
  /// one.
  static bool _update(
    ({InstrumentDevice device, TrackInstrument live}) existing,
    InstrumentDevice device,
  ) {
    final live = existing.live;
    final synth = device.synth;
    if (live is! SynthTrackInstrument || synth == null) {
      return device.isExternal && device.channel == existing.device.channel;
    }
    final current = live.synth.definition;
    if (synth == current) return true;
    if (SynthMaterialisation.needsRematerialise(current, synth)) return false;
    live.synth.applyDefinition(synth);
    return true;
  }

  TrackInstrument? _build(InstrumentDevice device) {
    final synth = device.synth;
    if (synth == null) {
      final gateway = _midiGateway;
      return gateway == null
          ? null
          : ExternalTrackInstrument(gateway, channel: device.channel! - 1);
    }
    final built = _synthGateway?.materialiseSynth(synth, channel: synthChannel);
    return built == null ? null : SynthTrackInstrument(built);
  }

  /// A new synth has no bus at all, which reads the same as master: a track's
  /// channel is never master, so the two cannot be confused.
  static void _bind(SynthTrackInstrument instrument, int? channelId) {
    if (instrument.synth.boundBus != channelId) {
      instrument.synth.bindToBus(channelId);
    }
  }
}
