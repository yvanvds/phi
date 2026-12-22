import '../project/entity_address.dart';
import 'patch_abstraction.dart';
import 'patch_boundary.dart';

/// The one thing Phi reads and writes inside an engine dump (libYSE's
/// `dumpJson`): the names of its subpatch boxes, which can be the addresses of
/// definitions ([PatchAbstraction]).
///
/// A dump is a flat map of `object <n>` entries, those inside a subpatch
/// included, each with its `type` and its arguments under `parms`. Everything
/// else in it is the engine's own.
abstract final class PatchDump {
  static const String _type = 'type';
  static const String _args = 'parms';

  /// The definitions the boxes in [dump] name, at any depth.
  static Set<EntityAddress> definitionsIn(Map<String, Object?> dump) => {
    for (final object in dump.values) ?_definitionOf(object),
  };

  /// [dump] with every box that names [from] naming [to], and the rest as it
  /// was. The same map when no box does.
  static Map<String, Object?> withDefinitionMoved(
    Map<String, Object?> dump,
    EntityAddress from,
    EntityAddress to,
  ) {
    if (!definitionsIn(dump).contains(from)) return dump;
    return {
      for (final MapEntry(:key, value: object) in dump.entries)
        key: _definitionOf(object) == from
            ? {...(object! as Map).cast<String, Object?>(), _args: to.format()}
            : object,
    };
  }

  static EntityAddress? _definitionOf(Object? object) => switch (object) {
    {_type: final String type, _args: final String args}
        when PatchBoundary.isSubpatch(type) =>
      PatchAbstraction.referenceIn(args),
    _ => null,
  };
}
