import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/code/completion/phi_track_members.dart';
import 'package:phi/domain/tracks/devices/device_names.dart';

/// Compares [PhiTrackMembers] and [DeviceNames.reserved] with the tables in the
/// `phi` library. `test_track.py` checks that those are complete: every public
/// name of its classes is in them.
void main() {
  final source = File('python/phi/__init__.py').readAsStringSync();

  List<String> table(String name) {
    final body = RegExp(
      '^$name = \\(([^)]*)\\)',
      multiLine: true,
    ).firstMatch(source)!.group(1)!;
    return [for (final m in RegExp("'([^']*)'").allMatches(body)) m[1]!];
  }

  const tables = {
    '_TRACK_ROOT_VERBS': PhiTrackMembers.rootVerbs,
    '_TRACK_VERBS': PhiTrackMembers.trackVerbs,
    '_GROUP_VERBS': PhiTrackMembers.groupVerbs,
    '_RETURN_VERBS': PhiTrackMembers.returnVerbs,
    '_TRACK_PROPERTIES': PhiTrackMembers.properties,
    '_DEVICE_VERBS': PhiTrackMembers.deviceVerbs,
  };

  for (final MapEntry(key: name, value: members) in tables.entries) {
    test('$name is the same in both, and reserved', () {
      expect(members, table(name));
      expect(DeviceNames.reserved, containsAll(members));
    });
  }
}
