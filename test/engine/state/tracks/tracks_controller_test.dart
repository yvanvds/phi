import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_command.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_send.dart';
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
}
