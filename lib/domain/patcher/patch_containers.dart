import 'patch_boundary.dart';
import 'patch_object_types.dart';

/// The object types that **hold** other objects (issues #481, #608, #622): a
/// box whose contents are ordinary objects of the same native patcher, marked
/// as inside it, and which the editor opens in a window of its own.
///
/// The kinds of container differ in where their pins come from:
/// - a `patcher` groups. Its pins are the boundary objects inside it
///   (`.inlet`, `~inlet`, `.outlet`, `~outlet`, see [PatchBoundary]), its one
///   argument is a free-text name, and it is what encapsulate makes and an
///   abstraction is an instance of;
/// - a `~pfft` runs its contents once per spectral frame. Its pins come from
///   its own arguments, like any other object's, so a boundary object inside
///   it claims nothing: the engine never resolves a pin through one. Inside,
///   `~fftin` and `~fftout` are what read its inlets and feed its outlets;
/// - a `~poly` plays its contents as voices: what it holds is the definition
///   of one voice, copied as many times as it has voices. Its pins come from
///   its arguments too, which are
///   `<name> <voices> <inlets> <outlets> <messages> <steal>`; inside, `~in`
///   and `.in` read its inlets, `~out` and `.out` feed its outlets. No cord
///   crosses it, not even a message cord.
///
/// Everything else the editor does with a box — open it, put objects in it,
/// delete, copy, paste and undo it with its contents — is the same for all,
/// and asks [isContainer]. What only a `patcher` does asks
/// [PatchBoundary.isSubpatch].
abstract final class PatchContainers {
  /// Every container type.
  static const Set<String> types = {
    PatchObjectTypes.patcher,
    PatchObjectTypes.dPfft,
    PatchObjectTypes.dPoly,
  };

  /// Whether [type] holds objects and opens in a window of its own.
  static bool isContainer(String type) => types.contains(type);

  /// Whether a [type] box takes its pins from the boundary objects inside it,
  /// rather than from its own arguments.
  static bool pinsFromInside(String type) => PatchBoundary.isSubpatch(type);

  /// The name a container of [type] made with [args] was given, or `''` for an
  /// unnamed one. A `patcher`'s whole argument string is its name, the way
  /// Max reads `p gain`; a `~pfft`'s or a `~poly`'s name is its first
  /// argument, followed by its size and overlap, or its voices and pins.
  static String nameOf(String type, String args) {
    final trimmed = args.trim();
    if (pinsFromInside(type) || trimmed.isEmpty) return trimmed;
    return trimmed.split(RegExp(r'\s+')).first;
  }

  /// What reads a container's inlets and feeds its outlets, keyed by the
  /// container type, for a refusal to point at.
  static const Map<String, String> _pinObjects = {
    PatchObjectTypes.dPfft: '~fftin / ~fftout',
    PatchObjectTypes.dPoly: '~in / ~out / .in / .out',
  };

  /// The containers a `~poly` cannot sit in, at any depth: the engine refuses
  /// the move.
  static const Set<String> _refusePoly = {
    PatchObjectTypes.dPoly,
    PatchObjectTypes.dPfft,
  };

  /// The patch's own audio output and input: anywhere inside a `~poly` voice
  /// or a `~pfft`, the engine makes them do nothing.
  static const Set<String> _patchIo = {
    PatchObjectTypes.dDac,
    PatchObjectTypes.dAdc,
  };

  /// Why an object of [type] cannot be put where [enclosing] says — the types
  /// of the containers around the place, **innermost first**, empty for the
  /// top level of a patch — or null when it can. A short lowercase line, like
  /// the object box's other refusals.
  ///
  /// - A boundary object directly inside a container whose pins are its
  ///   arguments (a `~pfft`, a `~poly`) would claim a pin the engine never
  ///   resolves.
  /// - A `~poly` cannot sit inside a `~pfft` or another `~poly` at any
  ///   depth: the engine refuses the move, and the editor would show it
  ///   inside a box it is not in.
  /// - A `~dac` or `~adc` anywhere inside a `~pfft` or a `~poly` does nothing
  ///   (issue #622): sound leaves through the box's outlets instead.
  static String? placementProblem(String type, List<String> enclosing) {
    if (enclosing.isEmpty) return null;
    final host = enclosing.first;
    if (PatchBoundary.isBoundary(type) && !pinsFromInside(host)) {
      return _doesNothing(type, host);
    }
    if (type == PatchObjectTypes.dPoly) {
      for (final around in enclosing) {
        if (_refusePoly.contains(around)) {
          return 'a $type cannot go inside a $around';
        }
      }
    }
    if (_patchIo.contains(type)) {
      for (final around in enclosing) {
        if (_pinObjects.containsKey(around)) return _doesNothing(type, around);
      }
    }
    return null;
  }

  /// The refusal of a [type] that would do nothing in a [host].
  static String _doesNothing(String type, String host) {
    final instead = _pinObjects[host];
    return instead == null
        ? '$type does nothing in a $host'
        : '$type does nothing in a $host · use $instead';
  }
}
