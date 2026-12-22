import '../../../domain/project/entity_address.dart';

/// A clip, or a group of clips, that is being dragged from the browser. Only a
/// clip can go in a slot.
class ClipDrag {
  const ClipDrag(this.address);

  final EntityAddress address;
}
