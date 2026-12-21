import '../../project/entity_address.dart';

/// A row of a track, with or without a slot in it.
class SlotCell {
  const SlotCell(this.track, this.row);

  final EntityAddress track;

  /// The row, from 0.
  final int row;

  @override
  bool operator ==(Object other) =>
      other is SlotCell && other.track == track && other.row == row;

  @override
  int get hashCode => Object.hash(track, row);

  @override
  String toString() => '$track[$row]';
}
