import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_containers.dart';
import 'package:phi/domain/patcher/patch_object_types.dart';

/// Which types hold objects, and what may go inside them (issue #608).
void main() {
  const patcher = PatchObjectTypes.patcher;
  const pfft = PatchObjectTypes.dPfft;

  test('a patcher and a ~pfft hold objects; nothing else does', () {
    expect(PatchContainers.isContainer(patcher), isTrue);
    expect(PatchContainers.isContainer(pfft), isTrue);
    expect(PatchContainers.isContainer(PatchObjectTypes.dSine), isFalse);
    expect(PatchContainers.isContainer(PatchObjectTypes.dInlet), isFalse);
  });

  test('only a patcher takes its pins from what is inside it', () {
    expect(PatchContainers.pinsFromInside(patcher), isTrue);
    expect(PatchContainers.pinsFromInside(pfft), isFalse);
  });

  test('a patcher is named by all its arguments, a ~pfft by its first', () {
    expect(PatchContainers.nameOf(patcher, ' warm pad '), 'warm pad');
    expect(PatchContainers.nameOf(pfft, 'fx 1024 4'), 'fx');
    expect(PatchContainers.nameOf(pfft, ''), '');
  });

  group('placementProblem', () {
    test('anything goes at the top level and inside a patcher', () {
      for (final type in [
        PatchObjectTypes.dInlet,
        PatchObjectTypes.gOutlet,
        PatchObjectTypes.dPoly,
        pfft,
      ]) {
        expect(PatchContainers.placementProblem(type, const []), isNull);
        expect(PatchContainers.placementProblem(type, [patcher]), isNull);
      }
    });

    test('a boundary object directly in a ~pfft is refused, '
        'pointing at ~fftin / ~fftout', () {
      for (final type in [
        PatchObjectTypes.gInlet,
        PatchObjectTypes.dInlet,
        PatchObjectTypes.gOutlet,
        PatchObjectTypes.dOutlet,
      ]) {
        expect(
          PatchContainers.placementProblem(type, [pfft]),
          '$type does nothing in a ~pfft · use ~fftin / ~fftout',
        );
      }
    });

    test('a boundary object in a patcher inside a ~pfft is that '
        "patcher's pin", () {
      expect(
        PatchContainers.placementProblem(PatchObjectTypes.dInlet, [
          patcher,
          pfft,
        ]),
        isNull,
      );
    });

    test('a ~poly is refused in a ~pfft at any depth', () {
      const poly = PatchObjectTypes.dPoly;
      expect(
        PatchContainers.placementProblem(poly, [pfft]),
        'a ~poly cannot go inside a ~pfft',
      );
      expect(
        PatchContainers.placementProblem(poly, [patcher, pfft]),
        isNotNull,
      );
    });

    test('a ~pfft and its own objects go in a ~pfft', () {
      expect(PatchContainers.placementProblem(pfft, [pfft]), isNull);
      expect(PatchContainers.placementProblem('~fftin', [pfft]), isNull);
      expect(PatchContainers.placementProblem(patcher, [pfft]), isNull);
    });
  });
}
