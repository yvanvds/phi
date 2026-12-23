import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/incdec_args.dart';

/// [IncdecArgs] restates `gIncDec`'s step (issue #754).
void main() {
  test('no arguments steps by 1 over the whole int range', () {
    final args = IncdecArgs.parse('');
    expect(args.stepped(0, 1), 1);
    expect(args.stepped(0, -1), -1);
    expect(args.stepped(2147483647, 1), 2147483647);
    expect(args.stepped(-2147483648, -1), -2147483648);
  });

  test('stops at the ends of its range', () {
    final args = IncdecArgs.parse('2 0 5');
    expect(args.stepped(4, 1), 5);
    expect(args.stepped(5, 1), 5);
    expect(args.stepped(1, -1), 0);
  });

  test('wraps to the other end, both ends included', () {
    final args = IncdecArgs.parse('1 0 2 1');
    expect(args.stepped(2, 1), 0);
    expect(args.stepped(0, -1), 2);
  });

  test('takes a range the wrong way round', () {
    final args = IncdecArgs.parse('3 5 0');
    expect(args.stepped(4, 1), 5);
    expect(args.stepped(1, -1), 0);
  });

  test('a negative step goes the other way', () {
    final args = IncdecArgs.parse('-2');
    expect(args.stepped(10, 1), 8);
    expect(args.stepped(10, -1), 12);
  });

  test('truncates a float, and keeps the default for anything else', () {
    expect(IncdecArgs.parse('2.9').step, 2);
    expect(IncdecArgs.parse('x 0').step, 1);
  });
}
