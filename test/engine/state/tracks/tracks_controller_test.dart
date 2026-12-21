import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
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

  test('notifies for tracks and domains, not for the rest', () {
    var notified = 0;
    controller.addListener(() => notified++);

    registry.createEntity(
      addr('clip.a'),
      payload: MidiClip(notes: const [], bars: 1),
    );
    expect(notified, 0);
    registry.createEntity(
      addr('domain.slow'),
      payload: const TimeDomain(name: 'slow', tempo: 60),
    );
    expect(notified, 1);
    expect(controller.domains, [addr('domain.main'), addr('domain.slow')]);
    controller.addTrack();
    expect(notified, 2);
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
