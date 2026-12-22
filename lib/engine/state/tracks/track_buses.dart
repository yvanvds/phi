import 'package:flutter/foundation.dart';

import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/return_track.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../bridge/yse_gateway.dart';
import '../bus_audibility.dart';
import 'track_bus.dart';
import 'track_strip.dart';
import 'track_strip_node.dart';

/// One engine channel per track, group and return (design
/// `docs/design/tracks.md` §3), with its place in the mix, its volume after mute
/// and solo, its sends and its meter.
///
/// A group is the parent of what is in it. A return has no parent.
///
/// A channel that sounds is called by its track's address on the engine's bus, so
/// that live code sets its volume directly. A silenced one has no name there: code
/// moves its fader, but cannot open it.
class TrackBuses {
  TrackBuses(this._gateway);

  /// How many sends a strip can have. The engine fixes the number when it makes
  /// a channel; sends past it are not wired.
  static const int sendSlots = 16;

  final YseGateway _gateway;
  final Map<EntityAddress, TrackBus> _buses = {};

  /// Buses whose track is gone. Their channels stay until [destroyRetired], so
  /// the instruments and effects on them can go first.
  final List<TrackBus> _retired = [];

  final ValueNotifier<List<TrackStripNode>> _tree = ValueNotifier(const []);
  final ValueNotifier<List<TrackStrip>> _returns = ValueNotifier(const []);

  /// The tracks and groups as a tree, in project order. Notifies only when the
  /// structure changes.
  ValueListenable<List<TrackStripNode>> get tree => _tree;

  /// The returns, in project order.
  ValueListenable<List<TrackStrip>> get returns => _returns;

  Iterable<EntityAddress> get addresses => _buses.keys;

  TrackStrip? stripAt(EntityAddress address) => _buses[address]?.strip;

  /// The engine channel of the strip at [address], or `null`.
  int? channelIdAt(EntityAddress address) => _buses[address]?.channelId;

  /// Makes the channels match [tracks], which lists each group before its
  /// children. [moves] is old → new address for what was renamed or regrouped.
  void sync(
    List<(EntityAddress, TrackPayload)> tracks,
    Map<EntityAddress, EntityAddress> moves,
  ) {
    _rekey(moves);
    _retireMissing({for (final (address, payload) in tracks) address: payload});
    for (final (address, payload) in tracks) {
      final bus = _buses[address] ??= TrackBus(TrackStrip(address, payload));
      bus.strip.applyPayload(payload);
      _placeChannel(bus);
    }
    final ordered = [for (final (address, _) in tracks) _buses[address]!];
    _wireSends(ordered);
    pushVolumes();
    _publish([for (final bus in ordered) bus.strip]);
  }

  /// Sets the fader at [address] without changing the project.
  void setLiveVolume(EntityAddress address, double volume) {
    final bus = _buses[address];
    if (bus == null) return;
    bus.strip.applyVolume(volume.clamp(0.0, 1.0));
    pushVolumes();
  }

  /// Mutes or unmutes the strip at [address] without changing the project.
  void setLiveMuted(EntityAddress address, {required bool muted}) {
    final bus = _buses[address];
    if (bus == null) return;
    bus.strip.applyMuted(muted);
    pushVolumes();
  }

  /// Follows a [volume] that live code sent to the channel of [address] directly.
  void volumeArrived(EntityAddress address, double volume) {
    final bus = _buses[address];
    if (bus == null) return;
    if (bus.busName != null) bus.pushedVolume = volume;
    setLiveVolume(address, volume);
  }

  /// Sets the level of send [slot] at [address] without changing the project.
  void setLiveSendLevel(EntityAddress address, int slot, double level) {
    final bus = _buses[address];
    if (bus == null || slot < 0 || slot >= bus.strip.sends.length) return;
    bus.strip.applySendLevel(slot, level.clamp(0.0, 1.0));
    final channelId = bus.channelId;
    if (channelId == null) return;
    bus.sends.setLevel(_gateway, channelId, slot, bus.strip.sends[slot].level);
  }

  /// Sends every volume that changed to the engine, after mute and solo.
  void pushVolumes() {
    final audible = BusAudibility.audible({
      for (final MapEntry(key: address, value: bus) in _buses.entries)
        if (!bus.strip.isReturn)
          address: (muted: bus.strip.muted, soloed: bus.strip.soloed),
    });
    for (final MapEntry(key: address, value: bus) in _buses.entries) {
      final channelId = bus.channelId;
      if (channelId == null) continue;
      final strip = bus.strip;
      final sounds = strip.isReturn ? !strip.muted : audible.contains(address);
      final volume = sounds ? strip.volume : 0.0;
      if (volume == bus.pushedVolume) continue;
      _gateway.setChannelVolume(channelId, volume);
      bus.pushedVolume = volume;
    }
    _nameChannels(audible);
  }

  /// Gives each channel its name on the bus, or takes it off. [audible] holds the
  /// tracks and groups that sound.
  void _nameChannels(Set<EntityAddress> audible) {
    final wanted = {
      for (final MapEntry(key: address, value: bus) in _buses.entries)
        if (bus.strip.isReturn ? !bus.strip.muted : audible.contains(address))
          bus: address.format(),
    };
    // First the old names go: after a rename another channel may want one.
    for (final bus in _buses.values) {
      if (bus.busName != wanted[bus]) _setBusName(bus, null);
    }
    for (final MapEntry(key: bus, value: name) in wanted.entries) {
      _setBusName(bus, name);
    }
  }

  void _setBusName(TrackBus bus, String? name) {
    final channelId = bus.channelId;
    if (channelId == null || name == bus.busName) return;
    _gateway.setChannelBusName(channelId, name);
    bus.busName = name;
  }

  void updateMeters() {
    for (final bus in _buses.values) {
      final channelId = bus.channelId;
      if (channelId != null) {
        bus.strip.applyPeak(_gateway.channelPeak(channelId));
      }
    }
  }

  /// Destroys the channels of removed tracks, innermost first.
  void destroyRetired() {
    for (final bus in _retired.reversed) {
      _destroyChannel(bus);
      bus.strip.dispose();
    }
    _retired.clear();
  }

  /// Destroys every channel but keeps the strips and their live levels. The next
  /// [sync] builds the channels again: an audio restart.
  void release() {
    destroyRetired();
    for (final bus in _buses.values.toList().reversed) {
      _destroyChannel(bus);
      bus.strip.applyPeak(0);
    }
  }

  /// [release], and forgets the strips too: another project.
  void clear() {
    release();
    final strips = [for (final bus in _buses.values) bus.strip];
    _buses.clear();
    _tree.value = const [];
    _returns.value = const [];
    for (final strip in strips) {
      strip.dispose();
    }
  }

  void dispose() {
    clear();
    _tree.dispose();
    _returns.dispose();
  }

  void _rekey(Map<EntityAddress, EntityAddress> moves) {
    final moved = {
      for (final MapEntry(key: from, value: to) in moves.entries)
        to: ?_buses.remove(from),
    };
    for (final MapEntry(key: address, value: bus) in moved.entries) {
      bus.strip.applyAddress(address);
      _buses[address] = bus;
    }
  }

  /// Retires the buses with no track, and those that turned into a return or
  /// back: the engine cannot convert a channel.
  void _retireMissing(Map<EntityAddress, TrackPayload> tracks) {
    for (final address in _buses.keys.toList()) {
      final payload = tracks[address];
      if (payload != null &&
          payload is ReturnTrack == _buses[address]!.strip.isReturn) {
        continue;
      }
      final bus = _buses.remove(address)!;
      _setBusName(bus, null);
      _retired.add(bus);
    }
  }

  void _placeChannel(TrackBus bus) {
    final address = bus.strip.address;
    final channelId = bus.channelId;
    if (bus.strip.isReturn) {
      bus.channelId ??= _gateway.createReturnChannel(
        address.format(),
        sendSlots: sendSlots,
      );
      return;
    }
    final parentId = _buses[address.parent]?.channelId;
    if (channelId == null) {
      bus.channelId = _gateway.createChannel(
        address.format(),
        parentId: parentId,
        sendSlots: sendSlots,
      );
    } else if (bus.parentId != parentId) {
      _gateway.moveChannel(channelId, parentId);
    }
    bus.parentId = parentId;
  }

  void _wireSends(List<TrackBus> buses) {
    final onward = <EntityAddress, Set<EntityAddress>>{};
    final targets = [
      for (final bus in buses)
        [
          for (final (slot, send) in bus.strip.sends.indexed)
            slot < sendSlots ? _sendTarget(bus.strip, send.to, onward) : null,
        ],
    ];
    for (final (i, bus) in buses.indexed) {
      bus.sends.clearStale(_gateway, bus.channelId!, targets[i]);
    }
    for (final (i, bus) in buses.indexed) {
      bus.sends.wire(_gateway, bus.channelId!, bus.strip.sends, targets[i]);
    }
  }

  /// The channel of the return at [to], or `null` when [from] cannot send there:
  /// it is no return, or it already sends back to [from]. [onward] collects what
  /// each return sends to.
  int? _sendTarget(
    TrackStrip from,
    EntityAddress to,
    Map<EntityAddress, Set<EntityAddress>> onward,
  ) {
    final target = _buses[to];
    if (target == null || !target.strip.isReturn) return null;
    if (from.isReturn) {
      if (_reaches(to, from.address, onward)) return null;
      onward.putIfAbsent(from.address, () => {}).add(to);
    }
    return target.channelId;
  }

  static bool _reaches(
    EntityAddress from,
    EntityAddress goal,
    Map<EntityAddress, Set<EntityAddress>> onward,
  ) =>
      from == goal ||
      (onward[from] ?? const {}).any((next) => _reaches(next, goal, onward));

  void _destroyChannel(TrackBus bus) {
    final channelId = bus.channelId;
    if (channelId != null) _gateway.destroyChannel(channelId);
    bus.detach();
  }

  void _publish(List<TrackStrip> strips) {
    final returns = [
      for (final strip in strips)
        if (strip.isReturn) strip,
    ];
    if (!listEquals(returns, _returns.value)) {
      _returns.value = List.unmodifiable(returns);
    }
    final children = <EntityAddress?, List<TrackStrip>>{};
    for (final strip in strips) {
      if (strip.isReturn) continue;
      children.putIfAbsent(strip.address.parent, () => []).add(strip);
    }
    List<TrackStripNode> nodesIn(EntityAddress? group) => List.unmodifiable([
      for (final strip in children[group] ?? const <TrackStrip>[])
        TrackStripNode(strip, children: nodesIn(strip.address)),
    ]);
    final tree = nodesIn(null);
    if (!_sameTree(tree, _tree.value)) _tree.value = tree;
  }

  static bool _sameTree(List<TrackStripNode> a, List<TrackStripNode> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i].strip, b[i].strip)) return false;
      if (!_sameTree(a[i].children, b[i].children)) return false;
    }
    return true;
  }
}
