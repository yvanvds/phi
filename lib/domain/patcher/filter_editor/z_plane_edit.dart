import '../slider_range.dart';
import 'z_plane_root_kind.dart';

/// One edit a `~zplane` editor sends its object (issue #485): move root
/// [index] of [kind] to [real] + i·[imaginary]. Sent as [message]; the object
/// keeps the section's coefficients real by taking the root's partner along
/// as its conjugate, and sends the new coefficients, zeroes, poles and gains.
class ZPlaneEdit {
  const ZPlaneEdit(this.kind, this.index, this.real, this.imaginary);

  final ZPlaneRootKind kind;
  final int index;
  final double real;
  final double imaginary;

  /// `zero <index> <real> <imaginary>` or `pole ...`.
  String get message =>
      '${kind.name} $index ${SliderRange.format(real)} '
      '${SliderRange.format(imaginary)}';

  @override
  bool operator ==(Object other) =>
      other is ZPlaneEdit &&
      other.kind == kind &&
      other.index == index &&
      other.real == real &&
      other.imaginary == imaginary;

  @override
  int get hashCode => Object.hash(kind, index, real, imaginary);

  @override
  String toString() => 'ZPlaneEdit($message)';
}
