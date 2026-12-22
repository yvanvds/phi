import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/devices/device_name_problem.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/devices/track_device.dart';
import 'package:phi/domain/tracks/edit/rack_chain_location.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/edit/slot_gesture.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_send.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/track_buses.dart';
import 'package:phi/engine/state/tracks/track_strip.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:phi/engine/state/tracks/tracks_detail.dart';

import '../../test_doubles/fake_yse_gateway.dart';

void main() {
  late FakeYseGateway gateway;
  late PhiEngine engine;
  late ProjectRegistry registry;
  late TracksController controller;
  late List<ProjectCommand> journal;

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  setUp(() {
    gateway = FakeYseGateway();
    engine = PhiEngine(gateway)..start();
    registry = ProjectRegistry()
      ..createEntity(
        addr('domain.main'),
        payload: const TimeDomain(name: 'main', tempo: 120),
      )
      ..createEntity(
        addr('track.bass'),
        payload: Track(volume: 0.8, sends: [TrackSend(to: addr('track.verb'))]),
      )
      ..createEntity(addr('track.verb'), payload: ReturnTrack());
    engine.bindProject(registry);
    journal = [];
    controller = TracksController(
      registry: registry,
      live: engine.tracks,
      recordCommand: journal.add,
    );
  });

  tearDown(() async {
    controller.dispose();
    await engine.dispose();
    await gateway.dispose();
    registry.dispose();
  });

  TrackStrip strip(String address) => engine.tracks.stripAt(addr(address))!;
  Track track(String address) => TrackTree(registry).trackAt(addr(address))!;

  test('the selected slot follows its track, until the slot is empty', () {
    final slot = TrackSlot(id: 's1', clip: addr('clip.a'));
    registry.updateEntityPayload(addr('track.bass'), Track(slots: [slot]));
    expect(controller.selectedSlot, isNull);
    var changes = 0;
    controller.addListener(() => changes++);

    controller
      ..selectSlot(SlotLocation(addr('track.bass'), 's1'))
      ..selectSlot(SlotLocation(addr('track.bass'), 's1'));
    expect(changes, 1);
    controller.rename(addr('track.bass'), 'sub');
    expect(controller.selectedSlot, SlotLocation(addr('track.sub'), 's1'));

    registry.updateEntityPayload(addr('track.sub'), Track());
    expect(controller.selectedSlot, isNull);
  });

  group('slots', () {
    late EntityAddress bass;
    late EntityAddress keys;

    TrackSlot slot(String id, String clip) =>
        TrackSlot(id: id, clip: addr('clip.$clip'));
    void addClip(String name, {int bars = 1}) => registry.createEntity(
      addr('clip.$name'),
      payload: ClipDocument(
        source: MidiClip(notes: const [], bars: bars),
      ).toJson(),
    );
    List<String?> clips(EntityAddress track) => [
      for (final slot in TrackTree(registry).trackAt(track)!.slots)
        slot?.clip.name,
    ];

    setUp(() {
      bass = addr('track.bass');
      keys = addr('track.keys');
      addClip('a');
      addClip('b');
      registry
        ..updateEntityPayload(
          bass,
          Track(slots: [slot('s1', 'a'), null, slot('s2', 'b')]),
        )
        ..createEntity(keys, payload: Track());
    });

    test('there is always an empty row at the end', () {
      expect(controller.slotRows, TracksController.minSlotRows);
      registry.updateEntityPayload(
        keys,
        Track(slots: [for (var i = 1; i <= 8; i++) slot('s$i', 'a'), null]),
      );
      expect(controller.slotRows, 9);
    });

    test('a drop moves, copies or ghosts, and selects it there', () {
      final a = SlotLocation(bass, 's1');
      expect(controller.canDropSlot(a, SlotCell(bass, 0)), isFalse);
      expect(
        controller.canDropSlot(a, SlotCell(addr('track.verb'), 0)),
        isFalse,
      );

      controller.dropSlot(a, SlotCell(keys, 1), SlotGesture.ghost);
      expect(clips(keys), [null, 'a']);
      expect(controller.slotCountOf(addr('clip.a')), 2);
      expect(controller.selectedCell, SlotCell(keys, 1));

      controller.dropSlot(a, SlotCell(keys, 0), SlotGesture.copy);
      expect(clips(keys), ['keys_1', 'a']);

      controller.dropSlot(a, SlotCell(bass, 2), SlotGesture.move);
      expect(clips(bass), [null, null, 'a']);
      expect(journal, hasLength(3));

      controller.undoScope
        ..undo()
        ..undo()
        ..undo();
      expect(clips(bass), ['a', null, 'b']);
      expect(clips(keys), isEmpty);
      expect(controller.slotCountOf(addr('clip.a')), 1);
    });

    test('selecting a slot selects its track and shows the clip', () {
      var changes = 0;
      controller.addListener(() => changes++);
      controller.selectCell(SlotCell(bass, 0));
      expect(changes, 1);
      expect(controller.selected, strip('track.bass'));
      expect(controller.detail, TracksDetail.clip);

      controller.select(strip('track.bass'));
      expect(controller.detail, TracksDetail.devices);
      expect(controller.selectedCell, SlotCell(bass, 0));
      controller.selectCell(SlotCell(bass, 0));
      expect(controller.detail, TracksDetail.clip);
      expect(changes, 3);
    });

    test('the clip editor follows the selected slot', () {
      const note = MidiNote(pitch: 60, start: 0, duration: 1, velocity: 0.8);
      controller.dropSlot(
        SlotLocation(bass, 's1'),
        SlotCell(keys, 0),
        SlotGesture.ghost,
      );
      final editor = controller.clipEditor!
        ..gridDivision = 1
        ..autoExtend = false;
      controller.selectCell(SlotCell(bass, 0));
      expect(controller.clipEditor, same(editor), reason: 'the same clip');

      editor.addNote(note);
      expect(controller.clipAt(addr('clip.a'))!.notes, [note]);
      controller.selectCell(SlotCell(bass, 2));
      expect(controller.clipEditor!.address, addr('clip.b'));
      expect(controller.clipEditor!.gridDivision, 1);
      expect(controller.clipEditor!.autoExtend, isFalse);
      controller.undoScope.undo();
      expect(controller.clipAt(addr('clip.a'))!.notes, isEmpty);

      controller.selectCell(SlotCell(bass, 1));
      expect(controller.clipEditor, isNull);
      controller.createClip(SlotCell(bass, 1));
      expect(controller.clipEditor!.address, addr('clip.bass_1'));
      expect(controller.clipEditor!.gridDivision, 1);
    });

    test('the clip editor follows a rename and make unique', () {
      controller
        ..duplicateSlot(SlotLocation(bass, 's1'))
        ..dropSlot(
          SlotLocation(bass, 's1'),
          SlotCell(keys, 0),
          SlotGesture.ghost,
        )
        ..library.rename(addr('clip.a'), 'verse');
      expect(controller.clipEditor!.address, addr('clip.verse'));
      controller.rename(keys, 'pads');
      expect(controller.clipEditor!.address, addr('clip.verse'));
      controller.makeUnique(controller.selectedSlot!);
      expect(controller.clipEditor!.address, isNot(addr('clip.verse')));
      controller.delete(addr('track.pads'));
      expect(controller.clipEditor, isNull);
    });

    test('typing in one field is one undo step', () {
      final a = SlotLocation(bass, 's1');
      final field = Object();
      controller
        ..changeSlot(a, transpose: 1, gesture: field)
        ..changeSlot(a, transpose: 12, gesture: field)
        ..changeSlot(a, offset: 2, gesture: Object());
      TrackSlot slot() => TrackTree(registry).trackAt(bass)!.slots.first!;
      expect((slot().transpose, slot().offset), (12, 2));
      controller.undoScope.undo();
      expect((slot().transpose, slot().offset), (12, 0));
      controller.undoScope.undo();
      expect(slot().transpose, 0);
    });

    test('a slot that is gone changes nothing', () {
      final gone = SlotLocation(bass, 's9');
      controller
        ..dropSlot(gone, SlotCell(keys, 0), SlotGesture.move)
        ..duplicateSlot(gone)
        ..makeUnique(gone)
        ..emptySlot(gone)
        ..changeSlot(gone, loop: false)
        ..selectSlot(gone)
        ..createClip(SlotCell(addr('track.verb'), 0))
        ..library.rename(addr('clip.gone'), 'x');
      expect(journal, isEmpty);
      expect(controller.selectedCell, isNull);
    });

    test('a slot whose clip is gone can be moved, not copied', () {
      controller.dropSlot(
        SlotLocation(bass, 's1'),
        SlotCell(keys, 0),
        SlotGesture.ghost,
      );
      registry.remove(addr('clip.a'));
      journal.clear();
      final a = SlotLocation(bass, 's1');
      controller
        ..dropSlot(a, SlotCell(keys, 1), SlotGesture.copy)
        ..duplicateSlot(a)
        ..makeUnique(a);
      expect(journal, isEmpty);
      controller.dropSlot(a, SlotCell(keys, 1), SlotGesture.move);
      expect(clips(keys), ['a', 'a']);
    });

    test('a duplicate goes to the first empty row below', () {
      controller.duplicateSlot(SlotLocation(bass, 's1'));
      expect(clips(bass), ['a', 'bass_1', 'b']);
      controller.duplicateSlot(SlotLocation(bass, 's1'));
      expect(clips(bass), ['a', 'bass_1', 'b', 'bass_2']);
      expect(controller.selectedCell, SlotCell(bass, 3));
    });

    test(
      'renaming a clip changes every slot on it, and avoids taken names',
      () {
        controller
          ..dropSlot(
            SlotLocation(bass, 's1'),
            SlotCell(keys, 0),
            SlotGesture.ghost,
          )
          ..library.rename(addr('clip.a'), 'B');
        expect(clips(bass), ['b_2', null, 'b']);
        expect(clips(keys), ['b_2']);
        controller
          ..library.rename(addr('clip.b_2'), ' ')
          ..library.rename(addr('clip.b_2'), 'b 2');
        expect(journal, hasLength(2));
      },
    );

    test('the selection moves within the tracks, also over empty rows', () {
      controller.moveSelection(rows: 1);
      expect(controller.selectedCell, SlotCell(bass, 0));
      controller.moveSelection(rows: -1);
      expect(controller.selectedCell, SlotCell(bass, 0));
      controller.moveSelection(rows: 1);
      expect(controller.selectedCell, SlotCell(bass, 1));
      expect(controller.selectedSlot, isNull);
      controller.moveSelection(tracks: 1);
      expect(controller.selectedCell, SlotCell(keys, 1));
      controller.moveSelection(tracks: 1);
      expect(controller.selectedCell, SlotCell(keys, 1), reason: 'no return');
      controller.moveSelection(rows: 100);
      expect(controller.selectedCell!.row, controller.slotRows - 1);
    });

    test('it notifies when the length of a clip changes', () {
      var changes = 0;
      controller.addListener(() => changes++);
      registry.updateEntityPayload(
        addr('clip.a'),
        ClipDocument(source: MidiClip(notes: const [], bars: 3)).toJson(),
      );
      expect(changes, 1);
      expect(controller.clipAt(addr('clip.a'))!.bars, 3);
      expect(controller.clipAt(addr('clip.gone')), isNull);
    });
  });

  test('a fader drag sounds at once and is one step at the end', () {
    final bass = strip('track.bass');
    controller
      ..beginVolumeDrag(bass)
      ..dragVolume(bass, 0.6)
      ..dragVolume(bass, 0.4);
    expect(bass.volume, 0.4);
    expect(track('track.bass').volume, 0.8);
    expect(journal, isEmpty);

    controller.endVolumeDrag(bass);
    expect(track('track.bass').volume, 0.4);
    expect(journal, hasLength(1));

    controller.undoScope.undo();
    expect(track('track.bass').volume, 0.8);
    expect(bass.volume, 0.8);
    expect(controller.undoScope.canUndo, isFalse);
  });

  test('a cancelled drag goes back to the level from before it', () {
    final bass = strip('track.bass');
    engine.tracks.setLiveVolume(bass.address, 0.5);
    controller
      ..beginVolumeDrag(bass)
      ..dragVolume(bass, 0.1)
      ..cancelVolumeDrag(bass);
    expect(bass.volume, 0.5);
    expect(journal, isEmpty);
  });

  test('the mute button turns off a mute that was only live', () {
    final bass = strip('track.bass');
    engine.tracks.setLiveMuted(bass.address, muted: true);
    controller.toggleMute(bass);
    expect(bass.muted, isFalse);
    expect(journal, isEmpty);

    controller.toggleMute(bass);
    expect(bass.muted, isTrue);
    expect(track('track.bass').muted, isTrue);
    expect(journal, hasLength(1));
    controller.undoScope.undo();
    expect(bass.muted, isFalse);
  });

  test('a send drag is one step too', () {
    final bass = strip('track.bass');
    controller
      ..dragSendLevel(bass, 0, 0.7)
      ..dragSendLevel(bass, 0, 0.3);
    expect(track('track.bass').sends.single.level, 1);
    controller.endSendLevelDrag(bass, 0);
    expect(track('track.bass').sends.single.level, 0.3);
    expect(journal, hasLength(1));
  });

  test('ending a drag on a track that was deleted meanwhile does nothing', () {
    final bass = strip('track.bass');
    controller.beginVolumeDrag(bass);
    registry.remove(addr('track.bass'));
    controller
      ..endVolumeDrag(bass)
      ..endSendLevelDrag(bass, 0);
    expect(journal, isEmpty);
  });

  test('a full strip is offered no more sends', () {
    final targets = [
      for (var n = 0; n < TrackBuses.sendSlots + 1; n++) addr('track.r_$n'),
    ];
    for (final target in targets) {
      registry.createEntity(target, payload: ReturnTrack());
    }
    for (final target in targets.take(TrackBuses.sendSlots - 1)) {
      expect(controller.sendTargets(addr('track.bass')), isNotEmpty);
      controller.addSend(addr('track.bass'), target);
    }
    expect(controller.sendTargets(addr('track.bass')), isEmpty);
    expect(controller.sendTargets(addr('track.bass'), slot: 0), isNotEmpty);
  });

  test('notifies for tracks, domains and clips, not for the rest', () {
    var notified = 0;
    controller.addListener(() => notified++);

    registry.createEntity(addr('code.setup'), payload: 'x = 1');
    expect(notified, 0);
    registry.createEntity(
      addr('domain.slow'),
      payload: const TimeDomain(name: 'slow', tempo: 60),
    );
    expect(notified, 1);
    expect(controller.domains, [addr('domain.main'), addr('domain.slow')]);
    controller.addTrack();
    expect(notified, 2);
    registry.createEntity(
      addr('clip.a'),
      payload: MidiClip(notes: const [], bars: 1),
    );
    expect(notified, 3);
  });

  test('another project: its tracks, and no undo into the old one', () {
    controller.addTrack();
    final other = ProjectRegistry()
      ..createEntity(addr('track.keys'), payload: Track());
    addTearDown(other.dispose);
    engine.bindProject(other);
    controller.rebind(other);

    expect(controller.undoScope.canUndo, isFalse);
    expect(controller.domains, isEmpty);
    controller.rename(addr('track.keys'), 'piano');
    expect(other.contains(addr('track.piano')), isTrue);
  });

  group('selection', () {
    test('follows a rename, and is gone with the track', () {
      final bass = strip('track.bass');
      var notified = 0;
      controller
        ..addListener(() => notified++)
        ..select(bass)
        ..select(bass);
      expect(notified, 1);
      controller.rename(addr('track.bass'), 'sub');
      expect(controller.selected, same(bass));
      controller.delete(addr('track.sub'));
      expect(controller.selected, isNull);
    });
  });

  group('devices', () {
    final bass = addr('track.bass');

    MidiTransformDevice transpose(String name) => MidiTransformDevice(
      const TransposeTransform(semitones: 1, label: ''),
      name: name,
    );
    TrackDevice to(TrackDevice device, int semitones) =>
        (device as MidiTransformDevice).withTransform(
          device.transform.withParam('semitones', semitones),
        );
    List<String> names() => [for (final d in track('track.bass').midi) d.name];

    setUp(() {
      for (final name in ['a', 'b', 'c']) {
        controller.addDevice(bass, transpose(name));
      }
      controller.addDevice(bass, MidiRackDevice(chains: [MidiRackChain()]));
    });

    test('move in front of another, or last', () {
      controller.moveDevice(bass, 'c', before: 'a');
      expect(names(), ['c', 'a', 'b', 'rack']);
      controller.moveDevice(bass, 'c');
      expect(names(), ['a', 'b', 'rack', 'c']);
      // Where it already is.
      expect(controller.canMoveDevice(bass, 'a', before: 'a'), isFalse);
      expect(controller.canMoveDevice(bass, 'a', before: 'b'), isFalse);
      expect(controller.canMoveDevice(bass, 'a', before: 'rack'), isTrue);
    });

    test('move into a rack chain and out, but no rack into itself', () {
      const chain = RackChainLocation('rack', 0);
      controller.moveDevice(bass, 'b', chain: chain);
      expect(names(), ['a', 'c', 'rack']);
      final rack = track('track.bass').deviceNamed('rack')! as MidiRackDevice;
      expect(rack.chains.single.devices.single.name, 'b');
      expect(controller.canMoveDevice(bass, 'rack', chain: chain), isFalse);

      controller.moveDevice(bass, 'b', before: 'a');
      expect(names(), ['b', 'a', 'c', 'rack']);
    });

    test('changes by one gesture are one step, all of them journaled', () {
      final field = Object();
      journal.clear();
      for (final semitones in [2, 24]) {
        controller.changeDevice(
          bass,
          'a',
          (device) => to(device, semitones),
          gesture: field,
        );
      }
      controller.changeDevice(bass, 'a', (device) => to(device, 5));
      expect(journal, hasLength(3));

      int semitones() =>
          ((track('track.bass').deviceNamed('a')! as MidiTransformDevice)
                      .transform
                  as TransposeTransform)
              .semitones;
      controller.undoScope.undo();
      expect(semitones(), 24);
      controller.undoScope.undo();
      expect(semitones(), 1);
      expect(names(), contains('rack'));
    });

    test('a name is made valid, and a refused one is explained', () {
      expect(controller.renameDevice(bass, 'a', 'My Scale'), isNull);
      expect(names().first, 'my_scale');
      expect(controller.renameDevice(bass, 'b', 'c'), DeviceNameProblem.taken);
      expect(
        controller.renameDevice(bass, 'b', 'volume'),
        DeviceNameProblem.reserved,
      );
      expect(names(), ['my_scale', 'b', 'c', 'rack']);
    });

    test('a device or track that is gone, or does not fit, does nothing', () {
      journal.clear();
      controller
        ..removeDevice(bass, 'nope')
        ..setDeviceActive(bass, 'nope', active: false)
        ..changeDevice(bass, 'nope', (device) => device)
        ..addDevice(addr('track.verb'), transpose('a'))
        ..addDevice(addr('track.gone'), transpose('a'));
      expect(controller.renameDevice(bass, 'nope', 'x'), isNull);
      expect(controller.canMoveDevice(bass, 'nope'), isFalse);
      expect(journal, isEmpty);
    });
  });
}
