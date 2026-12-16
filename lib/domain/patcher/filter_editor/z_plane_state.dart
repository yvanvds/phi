import 'dart:math' as math;

import 'biquad_section.dart';
import 'z_plane_root.dart';
import 'z_plane_root_kind.dart';

/// What a `~zplane` holds (issue #485), read from its GUI value: cell 0,
/// `<sections> <pconstrain>`, then one cell of thirteen numbers per section,
/// its coefficients `a0 a1 a2 b1 b2`, then its two zeroes and its two poles as
/// real and imaginary parts.
///
/// Read **whole**, like `~filtergraph`: the engine's consistent snapshot, cut
/// back into cells by counting.
class ZPlaneState {
  const ZPlaneState({
    required this.sections,
    required this.roots,
    this.constrainPoles = false,
  });

  /// How many numbers a section cell holds.
  static const int sectionWidth = 13;

  /// The whole GUI value read back, or null when it is not one: empty (the
  /// engine answers `''` while a message holds the object), or cut short.
  static ZPlaneState? parse(String value) {
    final words = value.trim().split(RegExp(r'\s+'));
    if (words.length < 2) return null;
    final numbers = <double>[];
    for (final w in words) {
      final n = double.tryParse(w);
      if (n == null) return null;
      numbers.add(n);
    }
    final count = numbers[0].round();
    if (count < 1 || numbers.length < 2 + count * sectionWidth) return null;
    final sections = <BiquadSection>[];
    final zeroes = <ZPlaneRoot>[];
    final poles = <ZPlaneRoot>[];
    for (var s = 0; s < count; s++) {
      final at = 2 + s * sectionWidth;
      sections.add(BiquadSection.fromList(numbers, at)!);
      for (var r = 0; r < 2; r++) {
        zeroes.add(
          ZPlaneRoot(
            ZPlaneRootKind.zero,
            2 * s + r,
            numbers[at + 5 + 2 * r],
            numbers[at + 6 + 2 * r],
          ),
        );
        poles.add(
          ZPlaneRoot(
            ZPlaneRootKind.pole,
            2 * s + r,
            numbers[at + 9 + 2 * r],
            numbers[at + 10 + 2 * r],
          ),
        );
      }
    }
    return ZPlaneState(
      sections: List.unmodifiable(sections),
      roots: List.unmodifiable([...zeroes, ...poles]),
      constrainPoles: numbers[1] != 0,
    );
  }

  /// The sections in use, in order.
  final List<BiquadSection> sections;

  /// Every zero, then every pole — the order they are drawn in, poles on top.
  final List<ZPlaneRoot> roots;

  /// `pconstrain`: whether a moved pole is kept inside the unit circle.
  final bool constrainPoles;

  /// The farthest any root lies from the origin.
  double get reach {
    var most = 0.0;
    for (final r in roots) {
      final d = math.sqrt(r.real * r.real + r.imaginary * r.imaginary);
      if (d.isFinite) most = math.max(most, d);
    }
    return most;
  }

  @override
  bool operator ==(Object other) {
    if (other is! ZPlaneState ||
        other.constrainPoles != constrainPoles ||
        other.sections.length != sections.length ||
        other.roots.length != roots.length) {
      return false;
    }
    for (var i = 0; i < sections.length; i++) {
      if (other.sections[i] != sections[i]) return false;
    }
    for (var i = 0; i < roots.length; i++) {
      if (other.roots[i] != roots[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    constrainPoles,
    Object.hashAll(sections),
    Object.hashAll(roots),
  );
}
