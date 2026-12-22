import '../../project/entity_address.dart';
import '../../project/project_registry.dart';
import '../../project/registry_kinds.dart';
import '../../tracks/devices/device_params.dart';
import '../../tracks/track_group.dart';
import '../../tracks/track_payload.dart';
import '../../tracks/track_tree.dart';
import 'phi_completion_item.dart';
import 'phi_completion_item_kind.dart';
import 'phi_track_members.dart';

/// The rows for a path in the `track` namespace (design `docs/design/tracks.md`
/// §10): tracks, then their devices and verbs, then parameters.
class PhiTrackCompletion {
  PhiTrackCompletion(ProjectRegistry registry) : _tree = TrackTree(registry);

  final TrackTree _tree;

  /// Everything after `track.<path>.`; nothing when [path] leads nowhere.
  List<PhiCompletionItem> itemsAt(List<String> path) {
    if (path.isEmpty) {
      return [..._tracksIn(null), ..._methods(PhiTrackMembers.rootVerbs)];
    }
    final address = EntityAddress(kind: RegistryKinds.track, segments: path);
    final payload = _tree.payloadAt(address);
    if (payload == null) return _params(address);
    return [
      ..._tracksIn(address),
      for (final device in payload.allDevices)
        _item(device.name, PhiCompletionItemKind.device),
      ..._methods(PhiTrackMembers.verbsOf(payload.type)),
      for (final name in PhiTrackMembers.properties)
        _item(name, PhiCompletionItemKind.property),
    ];
  }

  /// The tracks, groups and returns directly in [group], or at the top.
  List<PhiCompletionItem> _tracksIn(EntityAddress? group) => [
    for (final (address, payload) in _tree.all)
      if (address.parent == group) _track(address, payload),
  ];

  /// What the device at [address] has.
  List<PhiCompletionItem> _params(EntityAddress address) {
    final track = address.parent;
    final device = track == null
        ? null
        : _tree.payloadAt(track)?.deviceNamed(address.name);
    if (device == null) return const [];
    return [
      for (final param in DeviceParams.of(device))
        _item(param.name, PhiCompletionItemKind.property),
      ..._methods(PhiTrackMembers.deviceVerbs),
    ];
  }

  static PhiCompletionItem _track(
    EntityAddress address,
    TrackPayload payload,
  ) => PhiCompletionItem(
    identifier: address.name,
    kind: payload is TrackGroup
        ? PhiCompletionItemKind.group
        : PhiCompletionItemKind.entity,
    namespace: RegistryKinds.track,
    colorToken: payload is TrackGroup ? null : payload.color,
  );

  static List<PhiCompletionItem> _methods(List<String> names) => [
    for (final name in names) _item(name, PhiCompletionItemKind.method),
  ];

  static PhiCompletionItem _item(String name, PhiCompletionItemKind kind) =>
      PhiCompletionItem(identifier: name, kind: kind);
}
