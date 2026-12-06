import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_containers.dart';
import 'package:phi/domain/patcher/patch_object_types.dart';

/// Which types hold objects, and what may go inside them (issues #608, #622).
void main() {
  const patcher = PatchObjectTypes.patcher;
  const pfft = PatchObjectTypes.dPfft;
  const poly = PatchObjectTypes.dPoly;

  test('a patcher, a ~pfft and a ~poly hold objects; nothing else does', () {
    expect(PatchContainers.isContainer(patcher), isTrue);
    expect(PatchContainers.isContainer(pfft), isTrue);
    expect(PatchContainers.isContainer(poly), isTrue);
    expect(PatchContainers.isContainer(PatchObjectTypes.dSine), isFalse);
    expect(PatchContainers.isContainer(PatchObjectTypes.dInlet), isFalse);
  });

  test('only a patcher takes its pins from what is inside it', () {
    expect(PatchContainers.pinsFromInside(patcher), isTrue);
    expect(PatchContainers.pinsFromInside(pfft), isFalse);
    expect(PatchContainers.pinsFromInside(poly), isFalse);
  });

  test('a patcher is named by all its arguments, a ~pfft and a ~poly by '
      'their first', () {
    expect(PatchContainers.nameOf(patcher, ' warm pad '), 'warm pad');
    expect(PatchContainers.nameOf(pfft, 'fx 1024 4'), 'fx');
    expect(PatchContainers.nameOf(poly, 'synth 8 1 1'), 'synth');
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

    test('a boundary object directly in a ~poly is refused, pointing at '
        'what reads and feeds its pins', () {
      for (final type in [
        PatchObjectTypes.gInlet,
        PatchObjectTypes.dInlet,
        PatchObjectTypes.gOutlet,
        PatchObjectTypes.dOutlet,
      ]) {
        expect(
          PatchContainers.placementProblem(type, [poly]),
          '$type does nothing in a ~poly · use ~in / ~out / .in / .out',
        );
        expect(
          PatchContainers.placementProblem(type, [patcher, poly]),
          isNull,
          reason: "a patcher's pin inside a voice",
        );
      }
    });

    test('a ~poly is refused in a ~poly at any depth', () {
      expect(
        PatchContainers.placementProblem(poly, [poly]),
        'a ~poly cannot go inside a ~poly',
      );
      expect(
        PatchContainers.placementProblem(poly, [patcher, poly, patcher]),
        'a ~poly cannot go inside a ~poly',
      );
    });

    test('a ~dac or ~adc is refused in a ~poly or a ~pfft at any depth, '
        'and fine in a patcher', () {
      for (final type in [PatchObjectTypes.dDac, PatchObjectTypes.dAdc]) {
        expect(
          PatchContainers.placementProblem(type, [poly]),
          '$type does nothing in a ~poly · use ~in / ~out / .in / .out',
        );
        expect(
          PatchContainers.placementProblem(type, [patcher, pfft]),
          '$type does nothing in a ~pfft · use ~fftin / ~fftout',
        );
        expect(PatchContainers.placementProblem(type, [patcher]), isNull);
      }
    });

    test('a patcher, a ~pfft and the voice objects go in a ~poly', () {
      for (final type in [patcher, pfft, '~in', '~out', '.in', '.out']) {
        expect(PatchContainers.placementProblem(type, [poly]), isNull);
      }
    });
  });
}
