import 'package:flutter/foundation.dart';

/// Notifies when [_source] does, but only if what [_step] returns has changed
/// since: the pixel something is on, or the beat it shows. A value that moves all
/// the time then draws a frame only when that can be seen.
///
/// It needs no [dispose]: it listens to [_source] only while something listens
/// here. So make a new one in every build.
class SteppedListenable extends ChangeNotifier {
  SteppedListenable(this._source, this._step);

  final Listenable _source;
  final Object? Function() _step;
  Object? _last;

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      _last = _step();
      _source.addListener(_follow);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _source.removeListener(_follow);
  }

  void _follow() {
    final step = _step();
    if (step == _last) return;
    _last = step;
    notifyListeners();
  }
}
