import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/mix/mix_send.dart';
import 'package:phi/domain/mix/mix_strip.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/create_group_command.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/remove_entity_command.dart';
import 'package:phi/domain/project/commands/remove_group_command.dart';
import 'package:phi/domain/project/commands/reorder_child_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/commands/update_group_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/command_journal.dart';
import 'package:phi/domain/project/recovery/crash_recovery.dart';
import 'package:phi/domain/project/recovery/recovery_offer.dart';
import 'package:phi/domain/project/registry_command.dart';
import 'package:phi/domain/project/registry_kinds.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/project/undo_scope.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/state_machine/slices/clip_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/state_slices.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_transition_spec.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/edit/slot_commands.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_send.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/domain/voice/voice_definition.dart';

import '../tracks/edit/edit_session.dart';
import 'test_doubles/fake_app_settings_store.dart';
import 'test_doubles/fake_journal_store.dart';
import 'test_doubles/fake_project_store.dart';

EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

/// An undo is journaled as a command of its own (issue #699), so a crash does
/// not bring the undone edit back.
void main() {
  Track sendingTo(List<String> targets) =>
      Track(sends: [for (final t in targets) TrackSend(to: addr(t))]);

  PatchPayload patchUsing(String definition) => PatchPayload(
    dump: {
      'object 0': {'ID': 0, 'type': 'patcher', 'parms': definition},
    },
  );

  FxDefinition insertOf(String patch) =>
      FxDefinition(kind: FxKind.patcherInsert, patch: addr(patch));

  MixStrip stripTo(String bus, {double volume = 1}) => MixStrip(
    voice: 1,
    volume: volume,
    sends: [MixSend(to: addr(bus))],
    inserts: [addr('fx.gain')],
  );

  VoiceDefinition voiceOf(String synth) => VoiceDefinition.internal(
    synth: addr(synth),
    output: addr('mix.drums.kick'),
  );

  // Children sit where an inverse that forgets the position would show.
  void build(ProjectRegistry registry) {
    for (final name in ['a', 'set.a', 'set.b', 'set.c', 'z']) {
      registry.createEntity(addr('clip.$name'), payload: {'name': name});
    }
    registry
      ..createGroup(addr('mix.drums'), payload: stripTo('mix.other'))
      ..createEntity(addr('mix.drums.kick'), payload: stripTo('mix.other'))
      ..createEntity(addr('mix.other'))
      ..createEntity(
        addr('domain.drum'),
        payload: const TimeDomain(name: 'Drum', tempo: 124.5, beatsPerBar: 7),
      )
      ..createEntity(
        addr('state.intro'),
        payload: StateDocument(
          position: const Offset(16, 32),
          transitions: [StateTransitionSpec(to: addr('state.verse'))],
          slices: StateSlices(clips: [ClipSliceEntry(clip: addr('clip.a'))]),
        ),
      )
      ..createEntity(addr('state.verse'), payload: const StateDocument())
      ..createEntity(addr('patch.gain'), payload: PatchPayload.empty)
      ..createEntity(addr('patch.song'), payload: patchUsing('patch.gain'))
      ..createEntity(addr('fx.gain'), payload: insertOf('patch.gain'))
      ..createEntity(addr('synth.bells'), references: {addr('clip.set.b')})
      ..createEntity(addr('voice.v'), payload: voiceOf('synth.bells'))
      ..createEntity(addr('track.a'), payload: sendingTo(['track.old']))
      ..createEntity(
        addr('track.b'),
        payload: sendingTo(['track.gone', 'track.a', 'track.gone']),
      )
      ..createGroup(
        addr('track.band'),
        payload: TrackGroup(sends: sendingTo(['track.a', 'track.gone']).sends),
      );
  }

  final commands = <String, RegistryCommand Function(ProjectRegistry)>{
    'create': (r) => CreateEntityCommand(r, addr('clip.new'), payload: 1),
    'create at a position': (r) =>
        CreateEntityCommand(r, addr('clip.set.new'), index: 1),
    'create in new groups': (r) =>
        CreateEntityCommand(r, addr('clip.x.y.new'), payload: 1),
    'remove from the middle': (r) => RemoveEntityCommand(r, addr('clip.set.b')),
    'remove with references': (r) =>
        RemoveEntityCommand(r, addr('synth.bells')),
    'remove a typed payload': (r) => RemoveEntityCommand(r, addr('track.b')),
    'create a domain': (r) => CreateEntityCommand(
      r,
      addr('domain.pad'),
      payload: const TimeDomain(name: 'Pad', tempo: 90, beatsPerBar: 3),
    ),
    'update a domain': (r) => UpdateEntityPayloadCommand(
      r,
      addr('domain.drum'),
      const TimeDomain(name: 'Drum', tempo: 124.5, beatsPerBar: 5),
    ),
    'remove a domain': (r) => RemoveEntityCommand(r, addr('domain.drum')),
    'create a state': (r) => CreateEntityCommand(
      r,
      addr('state.outro'),
      payload: StateDocument(onEnter: addr('code.enter')),
    ),
    'update a state': (r) => UpdateEntityPayloadCommand(
      r,
      addr('state.verse'),
      StateDocument(
        transitions: [StateTransitionSpec(to: addr('state.intro'))],
      ),
    ),
    'remove a state': (r) => RemoveEntityCommand(r, addr('state.intro')),
    'rename a state': (r) =>
        MoveEntityCommand(r, addr('state.verse'), addr('state.chorus')),
    'create a patch': (r) => CreateEntityCommand(
      r,
      addr('patch.new'),
      payload: patchUsing('patch.gain'),
    ),
    'update a patch': (r) => UpdateEntityPayloadCommand(
      r,
      addr('patch.song'),
      patchUsing('patch.other'),
    ),
    'remove a patch': (r) => RemoveEntityCommand(r, addr('patch.song')),
    'create an effect': (r) => CreateEntityCommand(
      r,
      addr('fx.song'),
      payload: insertOf('patch.song'),
    ),
    'update an effect': (r) => UpdateEntityPayloadCommand(
      r,
      addr('fx.gain'),
      insertOf('patch.gain').withParam('impact', 0.5),
    ),
    'remove an effect': (r) => RemoveEntityCommand(r, addr('fx.gain')),
    'rename a patch used in another and in an effect': (r) =>
        MoveEntityCommand(r, addr('patch.gain'), addr('patch.level')),
    'update': (r) => UpdateEntityPayloadCommand(r, addr('clip.a'), {'x': 1}),
    'update a group': (r) =>
        UpdateGroupPayloadCommand(r, addr('mix.drums'), stripTo('mix.x')),
    'create a strip': (r) =>
        CreateEntityCommand(r, addr('mix.new'), payload: stripTo('mix.other')),
    'update a strip': (r) => UpdateEntityPayloadCommand(
      r,
      addr('mix.drums.kick'),
      stripTo('mix.other', volume: 0.5),
    ),
    'remove a strip': (r) => RemoveEntityCommand(r, addr('mix.drums.kick')),
    'rename a return': (r) =>
        MoveEntityCommand(r, addr('mix.other'), addr('mix.verb')),
    'rename an effect on two strips': (r) =>
        MoveEntityCommand(r, addr('fx.gain'), addr('fx.level')),
    'move a bus with strips a voice plays through': (r) =>
        MoveEntityCommand(r, addr('mix.drums'), addr('mix.all.drums')),
    'create a voice': (r) => CreateEntityCommand(
      r,
      addr('voice.w'),
      payload: voiceOf('synth.bells'),
    ),
    'update a voice': (r) =>
        UpdateEntityPayloadCommand(r, addr('voice.v'), voiceOf('synth.pad')),
    'remove a voice': (r) => RemoveEntityCommand(r, addr('voice.v')),
    'rename a synth a voice plays': (r) =>
        MoveEntityCommand(r, addr('synth.bells'), addr('synth.chimes')),
    'move out of a group': (r) =>
        MoveEntityCommand(r, addr('clip.set.b'), addr('clip.b')),
    'move into new groups': (r) =>
        MoveEntityCommand(r, addr('clip.a'), addr('clip.x.y.a')),
    'move a group': (r) =>
        MoveEntityCommand(r, addr('clip.set'), addr('clip.x.set')),
    'rename onto dangling references': (r) =>
        MoveEntityCommand(r, addr('track.a'), addr('track.gone')),
    'reorder': (r) => ReorderChildCommand(
      r,
      kind: RegistryKinds.clip,
      group: addr('clip.set'),
      childName: 'a',
      fromIndex: 0,
      toIndex: 2,
    ),
    'create a group': (r) =>
        CreateGroupCommand(r, addr('mix.x.y'), payload: stripTo('mix.other')),
    'remove a group': (r) => RemoveGroupCommand(r, addr('clip.set')),
    'remove a group with a payload': (r) =>
        RemoveGroupCommand(r, addr('mix.drums')),
  };

  commands.forEach((name, make) {
    test('$name: undo and redo replay from the journal', () {
      final session = EditSession(build);
      addTearDown(session.dispose);
      session.run(make(session.registry));
    });

    test('$name: the inverse can itself be undone', () {
      final registry = ProjectRegistry();
      addTearDown(registry.dispose);
      build(registry);
      final before = EditSession.dump(registry);
      final command = make(registry)..apply();
      final after = EditSession.dump(registry);
      final inverse = command.revert();
      expect(EditSession.dump(registry), before);
      final again = inverse.revert();
      expect(EditSession.dump(registry), after);
      again.revert();
      expect(EditSession.dump(registry), before);
    });
  });

  group('undoing a create', () {
    late ProjectRegistry registry;
    setUp(() => registry = ProjectRegistry());
    tearDown(() => registry.dispose());

    test('keeps a new group that something else now uses', () {
      final command = CreateEntityCommand(registry, addr('clip.x.y.a'))
        ..apply();
      registry.createEntity(addr('clip.x.b'));
      command.revert();
      expect(registry.contains(addr('clip.x.b')), isTrue);
      expect(registry.contains(addr('clip.x.y')), isFalse);
    });

    test('of a group that was already there touches nothing', () {
      registry.createGroup(addr('clip.x'));
      final inverse = (CreateGroupCommand(
        registry,
        addr('clip.x'),
      )..apply()).revert();
      expect(inverse.entitiesTouched, isEmpty);
      expect(registry.contains(addr('clip.x')), isTrue);
    });
  });

  test('a crash after undos gives the project as it was, also when the edit '
      'was saved before its undo', () async {
    const dir = '/projects/set.phi';
    final store = FakeProjectStore(
      codecs: defaultEntityCodecs(),
      groupPayloadKinds: defaultGroupPayloadKinds(),
    );
    final journal = FakeJournalStore();
    final session = SessionState();
    final settings = AppSettingsController(FakeAppSettingsStore());
    final controller = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (_) => store,
      journalStoreFactory: (_) => journal,
    );
    addTearDown(() {
      controller.dispose();
      settings.dispose();
      session.dispose();
    });

    final bass = addr('track.bass');
    final registry = controller.registry
      ..createEntity(addr('clip.z_loop'))
      ..createEntity(addr('clip.a_loop'))
      ..createEntity(addr('track.lead'))
      ..createEntity(
        bass,
        payload: Track(
          slots: [TrackSlot(id: 's1', clip: addr('clip.a_loop'))],
        ),
      );
    final slots = SlotCommands(registry);
    final s1 = SlotLocation(bass, 's1');
    final scope = UndoScope(
      id: 'tracks',
      recordCommand: controller.recordCommand,
    );
    addTearDown(scope.dispose);

    Future<void> expectRecovered() async {
      await pumpEventQueue(); // the journal is written fire-and-forget
      final recovered = await CrashRecovery(
        store: store,
        journal: CommandJournal(journal),
      ).recover(RecoveryChoice.replayAll);
      expect(EditSession.dump(recovered.registry), EditSession.dump(registry));
      recovered.registry.dispose();
    }

    await controller.saveAs(dir);
    scope
      ..run(slots.createClip(bass, 1))
      ..run(slots.changeSlot(s1, transpose: 3)!)
      ..undo();
    await expectRecovered();
    scope.redo();
    await expectRecovered();

    // The save empties the journal; the undos after it must stand alone.
    await controller.save();
    expect(journal.lines, isEmpty);
    scope.undo();
    expect(controller.isDirty.value, isTrue);
    await expectRecovered();
    scope.undo();
    expect(registry.contains(addr('clip.bass_1')), isFalse);
    await expectRecovered();
    expect(journal.lines, hasLength(2));

    // An autosave writes what the undos touched.
    await controller.autosaveNow();
    expect(journal.lines, isEmpty);
    await expectRecovered();
  });
}
