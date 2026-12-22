import 'dart:async';

import 'package:flutter/widgets.dart';

/// Takes the focus on a pointer down, for a part of a surface.
extension PressFocus on FocusNode {
  /// Asks for the focus once every handler of the current pointer down has run.
  ///
  /// The pane around the surface takes the focus on the same event, and a text
  /// field that was in use gives it up. Both come after the handler that calls
  /// this, and the last one to ask gets the focus.
  void requestAfterPress() => scheduleMicrotask(requestFocus);
}
