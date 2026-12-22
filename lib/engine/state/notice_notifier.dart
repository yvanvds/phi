import 'package:flutter/foundation.dart';

/// Holds the last notice of one kind and notifies on **every** [raise], also
/// when the notice equals the one before it (issue #720).
///
/// A notice is an event that happens to be kept: the same state entered twice
/// skips the same clip twice, and the performer has to hear it both times. A
/// [ValueNotifier] stays quiet when the new value equals the old one, so the
/// second notice would never reach the shell.
class NoticeNotifier<T extends Object> extends ChangeNotifier
    implements ValueListenable<T?> {
  T? _value;

  /// The last notice raised, or `null` when there was none yet.
  @override
  T? get value => _value;

  /// Keeps [notice] as the last one and tells every listener.
  void raise(T notice) {
    _value = notice;
    notifyListeners();
  }
}
