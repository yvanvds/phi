import 'z_plane_root_kind.dart';

/// One pole or zero of a `~zplane` (issue #485): [index] counts the roots of
/// its [kind] over every section, two per section, as `zero` and `pole` take
/// it; [real] and [imaginary] place it on the z plane.
class ZPlaneRoot {
  const ZPlaneRoot(this.kind, this.index, this.real, this.imaginary);

  final ZPlaneRootKind kind;
  final int index;
  final double real;
  final double imaginary;

  /// The section the root belongs to.
  int get section => index ~/ 2;

  @override
  bool operator ==(Object other) =>
      other is ZPlaneRoot &&
      other.kind == kind &&
      other.index == index &&
      other.real == real &&
      other.imaginary == imaginary;

  @override
  int get hashCode => Object.hash(kind, index, real, imaginary);

  @override
  String toString() => 'ZPlaneRoot(${kind.name} $index: $real, $imaginary)';
}
