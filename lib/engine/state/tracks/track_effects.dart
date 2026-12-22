import '../../../domain/fx/fx_definition.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/devices/effect_device.dart';
import '../../../domain/tracks/edit/patch_effects.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../bridge/fx_gateway.dart';
import '../../bridge/materialised_fx.dart';
import '../insert_chain.dart';

/// One live effect: its device's name, the handle, and the patch instance it
/// borrows (for a patch used as an effect).
typedef _LiveEffect = ({String name, MaterialisedFx handle, int? patch});

/// The audio effects of each track, group and return, as the insert chain of its
/// channel: in order, before the fader (design `docs/design/tracks.md` §4).
///
/// A parameter edit, a reorder, a rename and the on/off switch keep the live
/// effect, its delay tail included. Another kind builds only that one again.
class TrackEffects {
  TrackEffects({
    required this._gateway,
    required this._channelIdAt,
    required this._patchInstanceId,
  });

  final FxGateway? _gateway;
  final int? Function(EntityAddress track) _channelIdAt;

  /// The live instance of a patch, or `null` when a track cannot use it.
  final int? Function(EntityAddress patch) _patchInstanceId;

  final Map<EntityAddress, ({InsertChain chain, List<_LiveEffect> effects})>
  _lines = {};

  /// Makes the chains match [tracks]. The channels and patches must exist
  /// already. [moves] is old → new address for what was renamed or regrouped.
  void sync(
    List<(EntityAddress, TrackPayload)> tracks,
    Map<EntityAddress, EntityAddress> moves,
  ) {
    final gateway = _gateway;
    if (gateway == null) return;
    final moved = {
      for (final MapEntry(key: from, value: to) in moves.entries)
        to: ?_lines.remove(from),
    };
    _lines.addAll(moved);

    final wanted = {
      for (final (address, payload) in tracks)
        if (payload.effects.isNotEmpty) address: payload.effects,
    };
    for (final address in _lines.keys.toList()) {
      if (!wanted.containsKey(address)) _remove(address);
    }
    final borrowed = <EntityAddress>{};
    for (final MapEntry(key: address, value: devices) in wanted.entries) {
      final channelId = _channelIdAt(address);
      if (channelId != null) {
        _syncLine(gateway, address, channelId, devices, borrowed);
      }
    }
  }

  /// Frees every effect. The next [sync] builds them again.
  void release() => _lines.keys.toList().forEach(_remove);

  /// [borrowed] collects the patches in use. One patch cannot process two
  /// tracks, so a second device with the same patch stays silent.
  void _syncLine(
    FxGateway gateway,
    EntityAddress address,
    int channelId,
    List<EffectDevice> devices,
    Set<EntityAddress> borrowed,
  ) {
    final line = _lines[address];
    final chain = line?.chain ?? InsertChain(gateway);
    final unused = [...?line?.effects];

    // By name first, so a renamed device cannot take another one's effect.
    final matches = <EffectDevice, _LiveEffect>{
      for (final device in devices)
        device: ?_take(unused, (e) => e.name == device.name),
    };
    final effects = <_LiveEffect>[];
    for (final device in devices) {
      final match =
          matches[device] ?? _take(unused, (e) => e.handle.kind == device.kind);
      final definition = _definitionOf(device);
      final source = PatchEffects.patchOf(device);
      final patch = source != null && borrowed.add(source)
          ? _patchInstanceId(source)
          : null;
      final kept = match != null && _update(match, definition, patch);
      if (match != null && !kept) unused.add(match);
      effects.add((
        name: device.name,
        handle: kept
            ? match.handle
            : gateway.materialiseFx(definition, patchInstanceId: patch),
        patch: patch,
      ));
    }

    chain.place(channelId, [for (final effect in effects) effect.handle]);
    // Only now is nothing linked to these any more.
    for (final effect in unused) {
      effect.handle.dispose();
    }
    _lines[address] = (chain: chain, effects: effects);
  }

  void _remove(EntityAddress address) {
    final line = _lines.remove(address);
    if (line == null) return;
    line.chain.remove();
    for (final effect in line.effects) {
      effect.handle.dispose();
    }
  }

  static _LiveEffect? _take(
    List<_LiveEffect> effects,
    bool Function(_LiveEffect effect) test,
  ) {
    final index = effects.indexWhere(test);
    return index < 0 ? null : effects.removeAt(index);
  }

  /// Takes [next] over on the live effect. `false` when that needs a new one:
  /// another kind or patch instance, or a parameter that went back to the engine's
  /// default, which only a new effect has. A renamed patch keeps its instance,
  /// so it keeps its effect too (issue #731).
  static bool _update(_LiveEffect effect, FxDefinition next, int? patch) {
    final current = effect.handle.definition;
    if (current.kind != next.kind ||
        effect.patch != patch ||
        !current.params.keys.every(next.params.containsKey)) {
      return false;
    }
    if (current != next) effect.handle.applyDefinition(next);
    return true;
  }

  /// [device]'s settings, with its on/off switch as the engine's bypass. Always
  /// set: the engine keeps its old value for a parameter that is left out.
  static FxDefinition _definitionOf(EffectDevice device) {
    final bypassed = !device.active || (device.fx.params['bypass'] ?? 0) != 0;
    return device.fx.withParam('bypass', bypassed ? 1 : 0);
  }
}
