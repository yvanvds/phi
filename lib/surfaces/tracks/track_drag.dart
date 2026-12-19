import '../../domain/project/entity_address.dart';

/// What is being dragged by the handle of a column.
class TrackDrag {
  const TrackDrag(this.address, {required this.isReturn});

  final EntityAddress address;
  final bool isReturn;
}
