import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/listenable/stepped_listenable.dart';

void main() {
  late ValueNotifier<double> source;
  late SteppedListenable stepped;
  var calls = 0;
  void count() => calls++;

  setUp(() {
    calls = 0;
    source = ValueNotifier(0.2);
    stepped = SteppedListenable(source, () => source.value.floor());
  });
  tearDown(() => source.dispose());

  test('it notifies when the step changes, and not in between', () {
    stepped.addListener(count);
    source.value = 0.9;
    expect(calls, 0);
    source.value = 1.1;
    source.value = 1.5;
    expect(calls, 1);
    source.value = 0;
    expect(calls, 2);
  });

  test('it starts from the step at the time something listens', () {
    source.value = 3.1;
    stepped.addListener(count);
    source.value = 3.9;
    expect(calls, 0);

    stepped.removeListener(count);
    source.value = 5;
    stepped.addListener(count);
    source.value = 5.5;
    expect(calls, 0);
  });

  test('it only listens to its source while something listens to it', () {
    final source = _OpenNotifier();
    SteppedListenable(source, () => 0)
      ..addListener(count)
      ..addListener(count)
      ..removeListener(count);
    expect(source.hasListeners, isTrue);
    final other = _OpenNotifier();
    SteppedListenable(other, () => 0)
      ..addListener(count)
      ..removeListener(count);
    expect(other.hasListeners, isFalse);
  });
}

class _OpenNotifier extends ChangeNotifier {
  @override
  bool get hasListeners => super.hasListeners;
}
