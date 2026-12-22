import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/mix/mix_send.dart';
import 'package:phi/domain/mix/mix_strip.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/commands/create_entity_command.dart';
import 'package:phi/domain/project/commands/create_group_command.dart';
import 'package:phi/domain/project/commands/move_entity_command.dart';
import 'package:phi/domain/project/commands/reorder_child_command.dart';
import 'package:phi/domain/project/commands/update_entity_payload_command.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/recovery/command_journal.dart';
import 'package:phi/domain/project/recovery/crash_recovery.dart';
import 'package:phi/domain/project/recovery/recovery_offer.dart';
import 'package:phi/domain/project/registry_command.dart';
import 'package:phi/domain/project/store/project_manifest.dart';
import 'package:phi/domain/project/store/project_snapshot.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/shell_layout/drop_edge.dart';
import 'package:phi/domain/shell_layout/shell_layout.dart';
import 'package:phi/domain/state_machine/slices/clip_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/mix_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/slot_slice_entry.dart';
import 'package:phi/domain/state_machine/slices/state_slices.dart';
import 'package:phi/domain/state_machine/slices/tempo_slice_entry.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_transition_spec.dart';
import 'package:phi/domain/state_machine/store/state_trigger.dart';
import 'package:phi/domain/voice/voice_definition.dart';

import '../test_doubles/fake_journal_store.dart';
import '../test_doubles/fake_project_store.dart';

EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

void main() {
  late FakeProjectStore store;
  late FakeJournalStore journalStore;
  late CommandJournal journal;
  late CrashRecovery recovery;

  setUp(() {
    store = FakeProjectStore();
    journalStore = FakeJournalStore();
    journal = CommandJournal(journalStore);
    recovery = CrashRecovery(store: store, journal: journal);
  });

  // A saved project with `clip.a`, then two further edits journaled but never
  // saved — the state a crash-mid-edit leaves behind.
  Future<void> seedCrashMidEdit() async {
    final saved = ProjectRegistry();
    saved.createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: saved,
      ),
    );
    // These two are applied live and journaled, but the save above predates them.
    await journal.record(CreateEntityCommand(saved, addr('clip.b')));
    await journal.record(CreateGroupCommand(saved, addr('clip.drums')));
  }

  test('detect returns null when the journal is clean', () async {
    final saved = ProjectRegistry()..createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: saved,
      ),
    );
    expect(await recovery.detect(), isNull);
  });

  test('detect reports the unsaved command count', () async {
    await seedCrashMidEdit();
    expect(
      await recovery.detect(),
      const RecoveryOffer(entryCount: 2, crashLoop: false),
    );
  });

  test('detect flags a crash-loop when the sentinel is present', () async {
    await seedCrashMidEdit();
    await journalStore.markRecovering();
    expect(
      await recovery.detect(),
      const RecoveryOffer(entryCount: 2, crashLoop: true),
    );
  });

  test('replayAll rebuilds the exact pre-crash state', () async {
    await seedCrashMidEdit();
    final snapshot = await recovery.recover(RecoveryChoice.replayAll);

    expect(snapshot.registry.entityAt(addr('clip.a')), isNotNull);
    expect(snapshot.registry.entityAt(addr('clip.b')), isNotNull);
    expect(snapshot.registry.groupAt(addr('clip.drums')), isNotNull);
  });

  test('journaled top-level positions land where they were (#703)', () async {
    final live = ProjectRegistry();
    addTearDown(live.dispose);
    for (final name in ['m', 'z.inner', 'a', 'k']) {
      live.createEntity(addr('track.$name'));
    }
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );
    for (final command in [
      ReorderChildCommand(
        live,
        kind: 'track',
        group: null,
        childName: 'k',
        fromIndex: 3,
        toIndex: 1,
      ),
      CreateEntityCommand(live, addr('track.b'), index: 2),
      MoveEntityCommand(live, addr('track.a'), addr('track.q'), index: 0),
    ]) {
      command.apply();
      await journal.record(command);
    }

    final snapshot = await recovery.recover(RecoveryChoice.replayAll);
    addTearDown(snapshot.registry.dispose);
    List<String> names(ProjectRegistry registry) => [
      for (final node in registry.childrenOfKind('track')) node.name,
    ];
    expect(names(live), ['q', 'm', 'k', 'b', 'z']);
    expect(names(snapshot.registry), names(live));
  });

  test('a saved empty group is there for the journal (#704)', () async {
    final live = ProjectRegistry();
    addTearDown(live.dispose);
    live
      ..createGroup(addr('clip.empty'))
      ..createEntity(addr('clip.b'))
      ..createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );
    for (final command in [
      ReorderChildCommand(
        live,
        kind: 'clip',
        group: null,
        childName: 'a',
        fromIndex: 2,
        toIndex: 1,
      ),
      MoveEntityCommand(live, addr('clip.empty'), addr('clip.drums')),
    ]) {
      command.apply();
      await journal.record(command);
    }

    final snapshot = await recovery.recover(RecoveryChoice.replayAll);
    addTearDown(snapshot.registry.dispose);
    List<String> names(ProjectRegistry registry) => [
      for (final node in registry.childrenOfKind('clip')) node.name,
    ];
    expect(names(live), unorderedEquals(['drums', 'a', 'b']));
    expect(names(snapshot.registry), names(live));
    expect(snapshot.registry.groupAt(addr('clip.drums')), isNotNull);
  });

  test('a rename reaches everything a state names (#719)', () async {
    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final intro = addr('state.intro');
    StateDocument naming(Map<String, EntityAddress> at) => StateDocument(
      position: const Offset(160, 80),
      transitions: [
        StateTransitionSpec(
          to: at['state.verse']!,
          trigger: TimedTrigger(beats: 8, domain: at['domain.drum']!),
        ),
      ],
      slices: StateSlices(
        clips: [ClipSliceEntry(clip: at['clip.beat']!)],
        slots: [SlotSliceEntry(track: at['track.bass']!, slotId: 's1')],
        mix: [MixSliceEntry(bus: at['mix.pads']!, volume: 0.4)],
        tempos: [TempoSliceEntry(domain: at['domain.drum']!, bpm: 90)],
      ),
      onEnter: at['code.enter'],
    );

    // Where each thing the state names is, by where it was saved.
    final at = {
      for (final name in [
        'state.verse',
        'clip.beat',
        'track.bass',
        'mix.pads',
        'domain.drum',
        'code.enter',
      ])
        name: addr(name),
    };
    final live = ProjectRegistry();
    addTearDown(live.dispose);
    at.values.forEach(live.createEntity);
    live.createEntity(intro, payload: naming(at));
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );

    for (final name in at.keys.toList()) {
      final from = at[name]!;
      final to = addr('${from}_2');
      final rename = MoveEntityCommand(live, from, to)..apply();
      await journal.record(rename);
      at[name] = to;

      final snapshot = await CrashRecovery(
        store: store,
        journal: journal,
      ).recover(RecoveryChoice.replayAll);
      addTearDown(snapshot.registry.dispose);
      final recovered = snapshot.registry;
      expect(live.entityAt(intro)!.payload, naming(at), reason: name);
      expect(recovered.entityAt(intro)!.payload, naming(at), reason: name);
      expect(recovered.referencesOf(intro), live.referencesOf(intro));
    }
  });

  test('a rename reaches the boxes of a patch using it (#725)', () async {
    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    final song = addr('patch.song');
    PatchPayload using(List<String> definitions) => PatchPayload(
      dump: {
        for (final (id, name) in definitions.indexed)
          'object $id': {'ID': id, 'type': 'patcher', 'parms': name},
      },
    );
    final live = ProjectRegistry()
      ..createEntity(addr('patch.gain'))
      ..createEntity(addr('patch.fx.pan'))
      ..createEntity(addr('patch.fx.tone'))
      ..createEntity(song, payload: using(['patch.gain', 'patch.fx.pan']));
    addTearDown(live.dispose);
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );

    Future<void> run(RegistryCommand command) async {
      command.apply();
      await journal.record(command);
    }

    Future<void> expectBoth(List<String> definitions) async {
      final snapshot = await CrashRecovery(
        store: store,
        journal: journal,
      ).recover(RecoveryChoice.replayAll);
      addTearDown(snapshot.registry.dispose);
      for (final registry in [live, snapshot.registry]) {
        expect(registry.entityAt(song)!.payload, using(definitions));
        expect(registry.referencesOf(song), definitions.map(addr).toSet());
      }
    }

    // A definition, then a group with definitions in it. The box on `tone` is
    // newer than the save.
    await run(MoveEntityCommand(live, addr('patch.gain'), addr('patch.level')));
    await expectBoth(['patch.level', 'patch.fx.pan']);
    await run(
      UpdateEntityPayloadCommand(
        live,
        song,
        using(['patch.level', 'patch.fx.pan', 'patch.fx.tone']),
      ),
    );
    await run(MoveEntityCommand(live, addr('patch.fx'), addr('patch.kit')));
    await expectBoth(['patch.level', 'patch.kit.pan', 'patch.kit.tone']);
  });

  test('a rename reaches the effects that wrap the patch (#734)', () async {
    final store = FakeProjectStore(codecs: defaultEntityCodecs());
    FxDefinition insertOf(String patch) =>
        FxDefinition(kind: FxKind.patcherInsert, patch: addr(patch));
    final live = ProjectRegistry()
      ..createEntity(addr('patch.kit.a'))
      ..createEntity(addr('patch.kit.b'))
      ..createEntity(addr('fx.saved'), payload: insertOf('patch.kit.a'));
    addTearDown(live.dispose);
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );

    // `fx.unsaved` is only in the journal.
    for (final command in <RegistryCommand>[
      CreateEntityCommand(
        live,
        addr('fx.unsaved'),
        payload: insertOf('patch.kit.b'),
      ),
      MoveEntityCommand(live, addr('patch.kit.a'), addr('patch.kit.c')),
      MoveEntityCommand(live, addr('patch.kit'), addr('patch.rig')),
    ]) {
      command.apply();
      await journal.record(command);
    }

    final snapshot = await CrashRecovery(
      store: store,
      journal: journal,
    ).recover(RecoveryChoice.replayAll);
    addTearDown(snapshot.registry.dispose);
    for (final registry in [live, snapshot.registry]) {
      Object? payload(String at) => registry.entityAt(addr(at))!.payload;
      expect(payload('fx.saved'), insertOf('patch.rig.c'));
      expect(payload('fx.unsaved'), insertOf('patch.rig.b'));
    }
  });

  test('a rename reaches the strips and voices that use it (#743)', () async {
    final store = FakeProjectStore(
      codecs: defaultEntityCodecs(),
      groupPayloadKinds: defaultGroupPayloadKinds(),
    );
    MixStrip strip(String verb, String crush) => MixStrip(
      voice: 1,
      sends: [MixSend(to: addr(verb), level: 0.4)],
      inserts: [addr(crush)],
    );
    VoiceDefinition voice(String synth, String output) =>
        VoiceDefinition.internal(synth: addr(synth), output: addr(output));
    final oldStrip = strip('mix.verb', 'fx.crush');
    final oldVoice = voice('synth.kit.bells', 'mix.old.saved');
    final live = ProjectRegistry()
      ..createEntity(addr('synth.kit.bells'))
      ..createEntity(addr('fx.crush'))
      ..createEntity(addr('mix.verb'))
      ..createEntity(addr('mix.old.saved'), payload: oldStrip)
      ..createGroup(addr('mix.bus'), payload: oldStrip)
      ..createEntity(addr('voice.saved'), payload: oldVoice);
    addTearDown(live.dispose);
    await store.save(
      ProjectSnapshot(
        manifest: const ProjectManifest(name: 'set'),
        registry: live,
      ),
    );

    // The `unsaved` ones are only in the journal.
    for (final command in <RegistryCommand>[
      CreateEntityCommand(live, addr('mix.old.unsaved'), payload: oldStrip),
      CreateGroupCommand(live, addr('mix.unsaved'), payload: oldStrip),
      CreateEntityCommand(live, addr('voice.unsaved'), payload: oldVoice),
      MoveEntityCommand(live, addr('fx.crush'), addr('fx.kit.squash')),
      MoveEntityCommand(live, addr('mix.verb'), addr('mix.hall')),
      MoveEntityCommand(live, addr('mix.old'), addr('mix.new')),
      MoveEntityCommand(live, addr('synth.kit'), addr('synth.rig')),
    ]) {
      command.apply();
      await journal.record(command);
    }

    final snapshot = await CrashRecovery(
      store: store,
      journal: journal,
    ).recover(RecoveryChoice.replayAll);
    addTearDown(snapshot.registry.dispose);
    final newStrip = strip('mix.hall', 'fx.kit.squash');
    final newVoice = voice('synth.rig.bells', 'mix.new.saved');
    for (final registry in [live, snapshot.registry]) {
      for (final name in ['mix.new.saved', 'mix.new.unsaved']) {
        expect(registry.entityAt(addr(name))!.payload, newStrip, reason: name);
      }
      for (final name in ['mix.bus', 'mix.unsaved']) {
        expect(registry.groupAt(addr(name))!.payload, newStrip, reason: name);
      }
      for (final name in ['voice.saved', 'voice.unsaved']) {
        expect(registry.entityAt(addr(name))!.payload, newVoice, reason: name);
      }
    }
  });

  test('replayAll marks the recovering sentinel for the duration', () async {
    await seedCrashMidEdit();
    await recovery.recover(RecoveryChoice.replayAll);
    // Still set until the recovered state is saved and resolve() runs.
    expect(await journal.isRecovering(), isTrue);
  });

  test('replayToPrevious walks back over the last edit', () async {
    await seedCrashMidEdit();
    final snapshot = await recovery.recover(RecoveryChoice.replayToPrevious);

    expect(snapshot.registry.entityAt(addr('clip.b')), isNotNull);
    // The last journaled command (create clip.drums) is skipped.
    expect(snapshot.registry.groupAt(addr('clip.drums')), isNull);
  });

  test('skipJournal opens the clean save untouched, no sentinel', () async {
    await seedCrashMidEdit();
    final snapshot = await recovery.recover(RecoveryChoice.skipJournal);

    expect(snapshot.registry.entityAt(addr('clip.a')), isNotNull);
    expect(snapshot.registry.entityAt(addr('clip.b')), isNull);
    expect(await journal.isRecovering(), isFalse);
  });

  test('journal replay leaves the manifest layout untouched', () async {
    // The last clean save carries a two-pane arrangement in its manifest …
    final arranged = ShellLayout.seed().split('p1', 'midi', DropEdge.right);
    final saved = ProjectRegistry()..createEntity(addr('clip.a'));
    await store.save(
      ProjectSnapshot(
        manifest: ProjectManifest(name: 'set', layout: arranged),
        registry: saved,
      ),
    );
    // … while the journal holds only entity edits (layout is journal-free).
    await journal.record(CreateEntityCommand(saved, addr('clip.b')));

    final snapshot = await recovery.recover(RecoveryChoice.replayAll);

    // Replay rebuilt the journaled entity …
    expect(snapshot.registry.entityAt(addr('clip.b')), isNotNull);
    // … but the layout is exactly the last clean save's — replay never touches
    // it (design §3: recovery replay ignores the workspace arrangement).
    expect(snapshot.manifest.layout, arranged);
    expect(snapshot.manifest.layout.paneCount, 2);
  });

  test('resolve truncates the journal and clears the sentinel', () async {
    await seedCrashMidEdit();
    await recovery.recover(RecoveryChoice.replayAll);
    await recovery.resolve();

    expect(await journal.hasEntries(), isFalse);
    expect(await journal.isRecovering(), isFalse);
    // Nothing left to recover on the next launch.
    expect(await recovery.detect(), isNull);
  });
}
