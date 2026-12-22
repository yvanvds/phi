import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/registry_command_codec.dart';
import 'package:phi/domain/project/undo_scope.dart';
import 'package:phi/domain/state_machine/slices/slot_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/state_slices.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_tree.dart';
import 'package:phi/domain/tracks/edit/slot_commands.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/edit/state_slot_references.dart';
import 'package:phi/domain/tracks/edit/track_commands.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/domain/tracks/track_tree.dart';

import '../track_fixtures.dart';

void main() {
  final bass = addr('track.bass');
  final lead = addr('track.lead');
  final pad = addr('track.pad');
  final intro = addr('state.intro');
  final verse = addr('state.song.verse');

  SlotSliceEntry plays(Object track, String slot) =>
      SlotSliceEntry(track: addr('$track'), slotId: slot);

  final introSlots = [
    plays(pad, 's1'),
    SlotSliceEntry.stopped(lead),
    plays(bass, 's1'),
  ];
  final verseSlots = [plays(bass, 's2'), plays(lead, 's7')];

  void build(ProjectRegistry registry) {
    registry
      ..createEntity(addr('clip.a'))
      ..createEntity(addr('clip.b'));
    for (final track in [bass, lead, pad]) {
      registry.createEntity(
        track,
        payload: Track(
          slots: [
            TrackSlot(id: 's1', clip: addr('clip.a')),
            TrackSlot(id: 's2', clip: addr('clip.b')),
          ],
        ),
      );
    }
    registry
      ..createEntity(
        intro,
        payload: StateDocument(slices: StateSlices(slots: introSlots)),
      )
      ..createEntity(
        verse,
        payload: StateDocument(slices: StateSlices(slots: verseSlots)),
      )
      ..createEntity(addr('state.empty'), payload: const StateDocument());
  }

  late ProjectRegistry registry;
  late ProjectRegistry recovered;
  late UndoScope scope;

  setUp(() {
    build(registry = ProjectRegistry());
    build(recovered = ProjectRegistry());
    scope = UndoScope(
      id: 'tracks',
      // What a crash recovery makes of the journal.
      recordCommand: (ProjectCommand command) => const RegistryCommandCodec()
          .decode(
            (jsonDecode(jsonEncode(command.toJson())) as Map).cast(),
            recovered,
          )
          .apply(),
    );
  });
  tearDown(() {
    scope.dispose();
    registry.dispose();
    recovered.dispose();
  });

  Map<String, List<SlotSliceEntry>?> slotsIn(ProjectRegistry registry) => {
    for (final (address, state) in StateTree(registry).all)
      address.name: state.slices.slots,
  };

  void expectSlots(List<SlotSliceEntry> intro, List<SlotSliceEntry> verse) {
    final expected = {'intro': intro, 'verse': verse, 'empty': null};
    expect(slotsIn(registry), expected);
    expect(slotsIn(recovered), expected, reason: 'crash');
  }

  void moveToLead(String slot) => scope.run(
    SlotCommands(registry).moveSlot(SlotLocation(bass, slot), lead, 2)!,
  );

  test('a slot on another track is still the one the states name', () {
    // The entry for the other track makes way: it plays one slot at a time.
    // 's7' is gone from that track but still named, so the new id is 's8'.
    moveToLead('s1');
    expect(
      TrackTree(registry).trackAt(lead)!.slotById('s8')!.clip,
      addr('clip.a'),
    );
    expectSlots([plays(pad, 's1'), plays(lead, 's8')], verseSlots);

    scope.undo();
    expectSlots(introSlots, verseSlots);
    scope.redo();
    expectSlots([plays(pad, 's1'), plays(lead, 's8')], verseSlots);
    scope.undo();

    moveToLead('s2');
    expectSlots(introSlots, [plays(lead, 's8')]);
    scope.undo();
    expectSlots(introSlots, verseSlots);
  });

  test('undoing a move keeps what else changed in the state', () {
    moveToLead('s1');
    final moved = StateTree(registry).all.first.$2;
    registry.updateEntityPayload(
      intro,
      moved.copyWith(
        position: const Offset(32, 64),
        slices: moved.slices.withoutSlot(pad),
      ),
    );
    scope.undo();
    final state = StateTree(registry).all.first.$2;
    expect(state.position, const Offset(32, 64));
    expect(state.slices.slots, [
      plays(bass, 's1'),
      SlotSliceEntry.stopped(lead),
    ]);
  });

  test('undoing a move after a new capture leaves one entry per track', () {
    moveToLead('s2');
    registry.updateEntityPayload(
      verse,
      StateDocument(
        slices: StateSlices(slots: [plays(bass, 's1'), plays(lead, 's8')]),
      ),
    );
    scope.undo();
    expect(slotsIn(registry)['verse'], [plays(bass, 's2'), plays(lead, 's7')]);
  });

  test('a move within the track leaves the states alone', () {
    scope.run(
      SlotCommands(registry).moveSlot(SlotLocation(bass, 's1'), bass, 5)!,
    );
    expectSlots(introSlots, verseSlots);
    expect(TrackTree(registry).trackAt(bass)!.rowOf('s1'), 5);
  });

  test('a renamed track and the group around it are followed', () {
    scope
      ..run(TrackCommands(registry).addGroup())
      ..run(TrackCommands(registry).move(bass, group: addr('track.group_1'))!)
      ..run(TrackCommands(registry).rename(addr('track.group_1'), 'low')!);
    expectSlots(
      [introSlots[0], introSlots[1], plays('track.low.bass', 's1')],
      [plays('track.low.bass', 's2'), verseSlots[1]],
    );
    expect(
      registry.impactOfRemoving(addr('track.low')).referrers,
      containsAll([intro, verse]),
    );
  });

  test('a rename follows into a state that a slot move has rewritten', () {
    moveToLead('s2');
    scope.run(TrackCommands(registry).rename(lead, 'melody')!);
    expectSlots(
      [
        introSlots[0],
        SlotSliceEntry.stopped(addr('track.melody')),
        introSlots[2],
      ],
      [plays('track.melody', 's8')],
    );
  });

  test('a new slot never gets an id that a state still names', () {
    final references = StateSlotReferences(registry);
    expect(references.idsNamedOn(lead), {'s7'});
    expect(references.idsNamedOn(addr('track.none')), isEmpty);
    scope.run(SlotCommands(registry).placeClip(lead, 3, addr('clip.a')));
    expect(TrackTree(registry).trackAt(lead)!.slots[3]!.id, 's8');
  });
}
