import 'dart:convert';
import 'dart:math' as math;

/// What the `midiinfo` tutorial's list box shows for the port at [index]
/// called [name]: `<index> <name>`, the name as `.midiinfo` sends it.
///
/// `.midiinfo` cuts the name alone, at 63 bytes of UTF-8, however many digits
/// the index has (#712). A character cut in half decodes to U+FFFD, as it does
/// in the box.
String midiInfoEntry(int index, String name) {
  final bytes = utf8.encode(name);
  final sent = bytes.sublist(0, math.min(bytes.length, _nameBytes));
  return '$index ${utf8.decode(sent, allowMalformed: true)}';
}

/// libyse's `midiPortSnapshot::NAME_CAPACITY`, less the terminator.
const _nameBytes = 63;
