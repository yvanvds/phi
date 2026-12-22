import 'package:flutter/widgets.dart';

/// What makes the changes typed in one text field a single undo step: pass it as
/// the `gesture` of a `TracksController` change.
abstract final class FieldInUse {
  /// The text field being typed in, or `null`.
  static Object? get current {
    final focus = FocusManager.instance.primaryFocus;
    final context = focus?.context;
    if (context == null || !context.mounted) return null;
    return context.findAncestorWidgetOfExactType<EditableText>() == null
        ? null
        : focus;
  }
}
