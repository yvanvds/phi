import '../../domain/project/entity_address.dart';

/// One placeable bus offered in the patcher's source-placement picker
/// (issue #224, design `docs/design/patcher.md` §4 role 1).
///
/// The patcher entity strip renders a `PhiSelect` over these so a patch can be
/// mounted as a `Sound` on any bus: the master bus, a track, a group, a return,
/// or a strip of the old mix. The [address] is what `PatchPayload.placement`
/// stores and what the reconciler resolves to a live channel id; the [label] is
/// the readable name shown in the picker.
class PatchBusOption {
  const PatchBusOption({
    required this.address,
    required this.label,
    this.group,
  });

  /// The `mix.` or `track.` address this option places a patch onto.
  final EntityAddress address;

  /// The human-readable bus name shown in the picker.
  final String label;

  /// The heading it goes under, or `null` for none.
  final String? group;

  @override
  bool operator ==(Object other) =>
      other is PatchBusOption &&
      other.address == address &&
      other.label == label &&
      other.group == group;

  @override
  int get hashCode => Object.hash(address, label, group);
}
