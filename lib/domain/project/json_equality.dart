/// Deep value equality over decoded JSON (maps, lists and primitives).
///
/// For payload parts whose objects have no `==` of their own, such as a
/// `MidiTransform`: two of them are equal when their JSON forms are. Map key
/// order does not matter, list order does.
abstract final class JsonEquality {
  /// Whether [a] and [b] hold the same JSON value.
  static bool equals(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final key in a.keys) {
        if (!b.containsKey(key) || !equals(a[key], b[key])) return false;
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!equals(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }

  /// A hash that agrees with [equals].
  static int hash(Object? value) => switch (value) {
    final Map<Object?, Object?> map => Object.hashAllUnordered([
      for (final entry in map.entries)
        Object.hash(entry.key, hash(entry.value)),
    ]),
    final List<Object?> list => Object.hashAll(list.map(hash)),
    _ => value.hashCode,
  };
}
