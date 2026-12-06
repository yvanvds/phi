import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/gain_fader_args.dart';
import 'package:phi/domain/patcher/gain_fader_state.dart';

/// The `~gain` fader's arguments and GUI value (issue #598), held the way
/// libYSE's `gainFader` holds them.
void main() {
  group('GainFaderArgs', () {
    test('defaults to 158 positions with unity at 128', () {
      final args = GainFaderArgs.parse('');
      expect(args.size, 158);
      expect(args.unityAt(158), 128);
    });

    test('reads interp size scale inc, keeping a default for a bad one', () {
      final args = GainFaderArgs.parse('50 128 x 1.122');
      expect(args.size, 128);
      expect(args.scale, GainFaderArgs.defaultScale);
      expect(args.inc, 1.122);
    });

    test('holds the size where the engine does', () {
      expect(GainFaderArgs.parse('10 1').size, 2);
      expect(GainFaderArgs.parse('10 9.7').size, 9);
      expect(GainFaderArgs.parse('10 1e9').size, GainFaderArgs.maxSize);
      expect(GainFaderArgs.sizeOf(double.nan), 158);
    });

    test('unity follows the live size, 30 steps below the top', () {
      const args = GainFaderArgs();
      expect(args.unityAt(100), 70);
      // Off the bottom: no position above 0 is unity.
      expect(args.unityAt(20), isNull);
    });

    test('a taper that never reaches unity has no mark', () {
      expect(const GainFaderArgs(inc: 1).unityAt(158), isNull);
      expect(const GainFaderArgs(scale: 0).unityAt(158), isNull);
      expect(const GainFaderArgs(inc: -2).unityAt(158), isNull);
      // A scale of 1 puts unity at the size itself, off the top.
      expect(const GainFaderArgs(scale: 1).unityAt(158), isNull);
    });
  });

  group('GainFaderState', () {
    test('reads <position> <size>', () {
      final s = GainFaderState.parse('128 158', fallbackSize: 10);
      expect(s, const GainFaderState(position: 128, size: 158));
      expect(s.fraction, closeTo(128 / 157, 1e-12));
    });

    test('falls back to the built size and to position 0', () {
      expect(
        GainFaderState.parse('', fallbackSize: 64),
        const GainFaderState(position: 0, size: 64),
      );
      expect(
        GainFaderState.parse('12', fallbackSize: 64),
        const GainFaderState(position: 12, size: 64),
      );
    });

    test('holds a position to the slider', () {
      expect(GainFaderState.parse('300 158', fallbackSize: 158).position, 157);
      expect(GainFaderState.parse('-4 158', fallbackSize: 158).position, 0);
    });

    test('a point on the throw is the nearest whole step', () {
      const s = GainFaderState(position: 0, size: 158);
      expect(s.positionAt(1), 157);
      expect(s.positionAt(0), 0);
      expect(s.positionAt(128 / 157), 128);
      expect(s.positionAt(128.4 / 157), 128);
      expect(s.positionAt(2), 157);
      expect(s.positionAt(double.nan), 0);
    });

    test('fractionOf puts a position on the throw', () {
      expect(GainFaderState.fractionOf(157, 158), 1);
      expect(GainFaderState.fractionOf(0, 158), 0);
      expect(GainFaderState.holdTo(double.infinity, 158), 157);
    });
  });
}
