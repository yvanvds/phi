import '../../project/entity_address.dart';
import '../../project/project_registry.dart';
import '../../project/registry_entity.dart';
import '../../project/registry_group.dart';
import '../../project/registry_kinds.dart';
import '../../project/registry_node.dart';
import 'state_document.dart';

/// The `state.` part of a [ProjectRegistry], read as [StateDocument]s.
///
/// Holds nothing but the registry, so make one whenever it is needed.
class StateTree {
  const StateTree(this.registry);

  final ProjectRegistry registry;

  /// Every state in project order, those in groups included.
  List<(EntityAddress, StateDocument)> get all {
    final result = <(EntityAddress, StateDocument)>[];
    void visit(RegistryNode node, EntityAddress address) {
      if (node is RegistryEntity) {
        if (_documentOf(node.payload) case final document?) {
          result.add((address, document));
        }
      } else if (node is RegistryGroup) {
        for (final child in node.children) {
          visit(child, address.child(child.name));
        }
      }
    }

    for (final node in registry.childrenOfKind(RegistryKinds.state)) {
      visit(
        node,
        EntityAddress(kind: RegistryKinds.state, segments: [node.name]),
      );
    }
    return result;
  }

  static StateDocument? _documentOf(Object? payload) => switch (payload) {
    final StateDocument typed => typed,
    final Map<Object?, Object?> json => StateDocument.fromJson(json.cast()),
    _ => null,
  };
}
