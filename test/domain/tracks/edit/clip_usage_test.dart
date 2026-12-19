import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/tracks/edit/clip_usage.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';

import '../track_fixtures.dart';

void main() {
  test('counts slots on every track, and lists clips nothing points at', () {
    final registry = ProjectRegistry();
    addTearDown(registry.dispose);
    final shared = addr('clip.shared');
    for (final clip in ['shared', 'loose', 'set.single', 'set.lost', 'kept']) {
      registry.createEntity(addr('clip.$clip'));
    }
    registry
      ..createEntity(
        addr('track.bass'),
        payload: Track(
          slots: [
            TrackSlot(id: 's1', clip: shared),
            null,
            TrackSlot(id: 's2', clip: shared),
          ],
        ),
      )
      ..createEntity(
        addr('track.drums.kick'),
        payload: Track(
          slots: [
            TrackSlot(id: 's1', clip: addr('clip.set.single')),
            TrackSlot(id: 's2', clip: shared),
          ],
        ),
      )
      // A state that plays a clip keeps it, though no slot does.
      ..createEntity(addr('state.verse'), references: {addr('clip.kept')});

    final usage = ClipUsage(registry);
    expect(usage.countOf(shared), 3);
    expect(usage.slotsOf(shared), [
      SlotLocation(addr('track.bass'), 's1'),
      SlotLocation(addr('track.bass'), 's2'),
      SlotLocation(addr('track.drums.kick'), 's2'),
    ]);
    expect(usage.isGhost(shared), isTrue);
    expect(usage.isGhost(addr('clip.set.single')), isFalse);
    expect(usage.countOf(addr('clip.kept')), 0);
    expect(usage.unused, [addr('clip.loose'), addr('clip.set.lost')]);
  });
}
