import 'package:flutter/widgets.dart';

/// Scroll controllers that keep the same offset, so that lists side by side
/// scroll as one. The lists must have the same length and height.
class LinkedScrollControllers {
  final List<ScrollController> _controllers = [];
  double _offset = 0;
  bool _isFollowing = false;

  /// A controller for one more list, which starts where the others are. Give it
  /// back to [remove].
  ScrollController add() {
    final controller = ScrollController(initialScrollOffset: _offset);
    controller.addListener(() => _follow(controller));
    _controllers.add(controller);
    return controller;
  }

  void remove(ScrollController controller) {
    _controllers.remove(controller);
    controller.dispose();
  }

  void _follow(ScrollController moved) {
    if (_isFollowing) return;
    _isFollowing = true;
    _offset = moved.offset;
    for (final other in _controllers) {
      if (other.hasClients && other.offset != _offset) other.jumpTo(_offset);
    }
    _isFollowing = false;
  }
}
