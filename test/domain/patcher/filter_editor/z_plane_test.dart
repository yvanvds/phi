import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/filter_editor/biquad_section.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_edit.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_gesture.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_root_kind.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_state.dart';
import 'package:phi/domain/patcher/filter_editor/z_plane_view.dart';

/// The `~zplane` editor's maths (issue #485): reading the GUI value, laying
/// the plane out and turning a drag into `pole` / `zero` moves.
void main() {
  const zero = ZPlaneRootKind.zero;
  const pole = ZPlaneRootKind.pole;
  // One section: zeroes at ±i, poles at 0.5 ± 0.5i.
  const section = '1 0 1 -1 0.5 0 1 0 -1 0.5 0.5 0.5 -0.5';

  group('ZPlaneState', () {
    test('reads the head, the coefficients and the roots', () {
      final state = ZPlaneState.parse('1 1 $section')!;
      expect(state.constrainPoles, isTrue);
      expect(state.sections, const [BiquadSection(1, 0, 1, -1, 0.5)]);
      expect(state.roots, const [
        ZPlaneRoot(zero, 0, 0, 1),
        ZPlaneRoot(zero, 1, 0, -1),
        ZPlaneRoot(pole, 0, 0.5, 0.5),
        ZPlaneRoot(pole, 1, 0.5, -0.5),
      ]);
      expect(state.reach, 1);
    });

    test('counts roots over every section, two each', () {
      final state = ZPlaneState.parse('2 0 $section $section')!;
      expect(state.sections, hasLength(2));
      expect(
        [for (final r in state.roots) (r.kind, r.index, r.section)],
        [
          (zero, 0, 0),
          (zero, 1, 0),
          (zero, 2, 1),
          (zero, 3, 1),
          (pole, 0, 0),
          (pole, 1, 0),
          (pole, 2, 1),
          (pole, 3, 1),
        ],
      );
    });

    test('an empty or cut-short value is no state', () {
      expect(ZPlaneState.parse(''), isNull);
      expect(ZPlaneState.parse('1 0'), isNull);
      expect(ZPlaneState.parse('2 0 $section'), isNull);
      expect(
        ZPlaneState.parse('1 0 ${section.replaceFirst('-1', 'nan?')}'),
        isNull,
      );
    });
  });

  group('ZPlaneView', () {
    // A 112 px square plane, ±1.25: 44.8 px per unit, centre (56, 56).
    final view = ZPlaneView(width: 112, height: 112);

    test('places the plane, imaginary part up', () {
      expect(view.side, 100);
      expect(view.scale, 40);
      expect(view.toPixel(0, 0), (56.0, 56.0));
      expect(view.toPixel(1, 0), (96.0, 56.0));
      expect(view.toPixel(0, 1), (56.0, 16.0));
      expect(view.planeAt(96, 16), (1.0, 1.0));
      expect(view.step, 0.01);
    });

    test('a pixel reads back snapped, kept on the plane, and put on the real '
        'axis near it', () {
      expect(view.snappedAt(76, 36), (0.5, 0.5));
      expect(view.snappedAt(77, 36), (0.53, 0.5));
      expect(view.snappedAt(76, 59), (0.5, 0.0), reason: '3 px off the axis');
      expect(view.snappedAt(500, -500), (1.25, 1.25));
    });

    test('the plane widens to hold a root beyond it', () {
      expect(ZPlaneView.extentFor(null), ZPlaneView.minExtent);
      final far = ZPlaneState.parse('1 0 1 0 0 0 0 0 0 0 0 2 0 0 0')!;
      expect(ZPlaneView.extentFor(far), closeTo(2.3, 1e-9));
      final wild = ZPlaneState.parse('1 0 1 0 0 0 0 0 0 0 0 99 0 0 0')!;
      expect(ZPlaneView.extentFor(wild), ZPlaneView.maxExtent);
    });

    test('a press takes the nearest root within reach, a pole over a zero '
        'on a tie', () {
      final roots = ZPlaneState.parse('1 0 $section')!.roots;
      expect(view.hit(roots, 77, 35), const ZPlaneRoot(pole, 0, 0.5, 0.5));
      expect(view.hit(roots, 56, 96), const ZPlaneRoot(zero, 1, 0, -1));
      expect(view.hit(roots, 56, 56), isNull);
      final stacked = [
        const ZPlaneRoot(zero, 0, 0.5, 0.5),
        const ZPlaneRoot(pole, 0, 0.5, 0.5),
      ];
      expect(view.hit(stacked, 76, 36)!.kind, pole);
    });
  });

  group('ZPlaneGesture', () {
    final view = ZPlaneView(width: 112, height: 112);
    final roots = ZPlaneState.parse('1 0 $section')!.roots;

    test('a drag moves the root it took, holding the grab point', () {
      final g = ZPlaneGesture(view: view, roots: roots);
      expect(g.down(78, 37), const ZPlaneRoot(pole, 0, 0.5, 0.5));
      expect(g.moveTo(78, 37), isNull, reason: 'nothing moved');
      expect(g.moveTo(66, 41), const ZPlaneEdit(pole, 0, 0.2, 0.4));
      expect(g.moveTo(66, 41), isNull, reason: 'a repeat');
      expect(g.moveTo(82, 58), const ZPlaneEdit(pole, 0, 0.6, 0));
      g.up();
      expect(g.selected, isNull);
    });

    test('a press off every root takes nothing', () {
      final g = ZPlaneGesture(view: view, roots: roots);
      expect(g.down(20, 100), isNull);
      expect(g.moveTo(30, 90), isNull);
    });

    test('an edit is the object\'s move message', () {
      expect(const ZPlaneEdit(zero, 3, -0.25, 0).message, 'zero 3 -0.25 0');
      expect(const ZPlaneEdit(pole, 0, 0.9, 0.38).message, 'pole 0 0.9 0.38');
    });
  });
}
