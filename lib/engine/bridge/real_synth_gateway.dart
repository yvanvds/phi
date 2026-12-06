import 'package:path/path.dart' as p;
import 'package:yse/yse.dart';

import '../../domain/synth/synth_definition.dart';
import 'materialised_synth.dart';
import 'real_materialised_synth.dart';
import 'synth_gateway.dart';

/// Production [SynthGateway] that materialises synths through `package:yse`.
///
/// Holds two seams (both yse-internal, so they stay in the bridge): a
/// [MixBusResolver] that turns a mix-bus channel id into a live [Channel] for
/// the `Sound.fromSynth` binding, and an [AssetPathResolver] that turns a
/// project-relative asset ref into a path the FM / sampler loaders can open.
/// The bus resolver defaults to the master bus. The asset resolver joins a
/// relative ref onto [projectFolder] (issue #576) — the engine points it at the
/// open project's `.phi` folder — so an installed Phi started from any working
/// directory still finds `<project>.phi/assets/…`.
///
/// Requires the engine library (`libyse.dll` / `libyse.so`) discoverable at runtime — see README.md. The heavy
/// lifting lives on the [RealMaterialisedSynth] handle each call mints.
class RealSynthGateway implements SynthGateway {
  RealSynthGateway({MixBusResolver? busResolver})
    : _busResolver = busResolver ?? _masterBus;

  static Channel? _masterBus(int _) => null;

  final MixBusResolver _busResolver;

  @override
  String? projectFolder;

  /// [ref] against [projectFolder]: relative refs join onto it, absolute refs
  /// and every ref of a never-saved project pass through unchanged.
  ///
  /// A project ref is POSIX (`AssetImporter` writes `/`), so it is split on
  /// `/` and rejoined with the platform's separator, the way
  /// `RealProjectStore` maps its entity paths: a Windows loader gets
  /// `<project>.phi\assets\keys.sfz`, not a mixed-separator path.
  String _resolveAsset(String ref) {
    final folder = projectFolder;
    if (folder == null || p.isAbsolute(ref)) return ref;
    return p.joinAll([folder, ...ref.split('/')]);
  }

  @override
  MaterialisedSynth materialiseSynth(
    SynthDefinition definition, {
    required int channel,
  }) => RealMaterialisedSynth(
    definition,
    channel: channel,
    busResolver: _busResolver,
    resolveAsset: _resolveAsset,
  );
}
