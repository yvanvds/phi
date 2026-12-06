import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/preset_slots.dart';

void main() {
  test('no cells is no slot active and every slot empty', () {
    final slots = PresetSlots.fromCells(const []);
    expect(slots.active, -1);
    expect(slots.stored, isEmpty);
  });

  test('cell 0 is the active slot, cell 1 + n the occupancy of slot n', () {
    final slots = PresetSlots.fromCells(const [
      '2',
      '1',
      '0',
      '1',
      '0',
      '0',
      '0',
      '0',
      '1',
    ]);
    expect(slots.active, 2);
    expect(slots.stored, {0, 2, 7});
    expect(slots.isStored(2), isTrue);
    expect(slots.isStored(1), isFalse);
  });

  test('a fresh bank is -1 and every slot empty', () {
    final slots = PresetSlots.fromCells(['-1', ...List.filled(32, '0')]);
    expect(slots.active, -1);
    expect(slots.stored, isEmpty);
  });

  test('an unreadable active cell is none, and only a 1 is stored', () {
    final slots = PresetSlots.fromCells(const ['junk', '', '1 ', 'x', '1']);
    expect(slots.active, -1);
    expect(slots.stored, {1, 3});
  });
}
