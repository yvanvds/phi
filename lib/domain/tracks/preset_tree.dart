import '../project/entity_address.dart';
import '../project/project_registry.dart';
import '../project/registry_entity.dart';
import '../project/registry_kinds.dart';
import 'device_preset.dart';

/// The `preset.` part of a [ProjectRegistry], read as [DevicePreset]s.
///
/// Holds nothing but the registry, so make one whenever it is needed.
class PresetTree {
  const PresetTree(this.registry);

  final ProjectRegistry registry;

  /// Every preset in project order.
  List<(EntityAddress, DevicePreset)> get all => [
    for (final (address, node) in registry.nodesOfKind(RegistryKinds.preset))
      if (node is RegistryEntity)
        if (_presetOf(node.payload) case final preset?) (address, preset),
  ];

  /// The preset at [address], or `null` when there is none.
  DevicePreset? presetAt(EntityAddress address) =>
      address.kind == RegistryKinds.preset
      ? _presetOf(registry.entityAt(address)?.payload)
      : null;

  static DevicePreset? _presetOf(Object? payload) => switch (payload) {
    final DevicePreset preset => preset,
    final Map<Object?, Object?> json => DevicePreset.fromJson(json.cast()),
    _ => null,
  };
}
