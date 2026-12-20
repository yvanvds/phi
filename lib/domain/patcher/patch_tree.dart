import '../project/entity_address.dart';
import '../project/project_registry.dart';
import '../project/registry_entity.dart';
import '../project/registry_group.dart';
import '../project/registry_kinds.dart';
import '../project/registry_node.dart';
import 'patch_payload.dart';

/// The `patch.` part of a [ProjectRegistry], read as [PatchPayload]s.
///
/// Holds nothing but the registry, so make one whenever it is needed.
class PatchTree {
  const PatchTree(this.registry);

  final ProjectRegistry registry;

  /// Every patch in project order, those in groups included.
  List<(EntityAddress, PatchPayload)> get all {
    final result = <(EntityAddress, PatchPayload)>[];
    void visit(RegistryNode node, EntityAddress address) {
      if (node is RegistryEntity) {
        result.add((address, _payloadOf(node.payload)));
      } else if (node is RegistryGroup) {
        for (final child in node.children) {
          visit(child, address.child(child.name));
        }
      }
    }

    for (final node in registry.childrenOfKind(RegistryKinds.patch)) {
      visit(
        node,
        EntityAddress(kind: RegistryKinds.patch, segments: [node.name]),
      );
    }
    return result;
  }

  static PatchPayload _payloadOf(Object? payload) => switch (payload) {
    final PatchPayload typed => typed,
    final Map<Object?, Object?> json => PatchPayload.fromJson(json.cast()),
    _ => PatchPayload.empty,
  };
}
