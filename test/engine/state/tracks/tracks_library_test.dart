import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/device_preset.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/edit/rack_chain_location.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';

import '../../../domain/tracks/track_fixtures.dart';
import 'track_players_rig.dart';

/// What the browser lists and does (issue #692): `bass` has the clips `a` and `b`,
/// and a state uses `kept`. Nothing uses `c`.
void main() {
  late TrackPlayersRig rig;
  late TracksController controller;
  final bass = addr('track.bass');

  setUp(() {
    rig = TrackPlayersRig()
      ..add(
        'bass',
        TrackPlayersRig.track(
          slots: [TrackPlayersRig.slot('a'), TrackPlayersRig.slot('b')],
        ),
      );
    rig.registry
      ..createEntity(addr('clip.kept'), payload: TrackPlayersRig.clip([60]))
      ..createEntity(addr('verse.x'), references: {addr('clip.kept')})
      ..createEntity(addr('track.verb'), payload: ReturnTrack())
      ..createGroup(addr('track.drums'), payload: TrackGroup())
      ..createEntity(addr('patch.swirl'), payload: PatchPayload.empty);
    controller = TracksController(
      registry: rig.registry,
      live: rig.engine.tracks,
    );
  });

  tearDown(() async {
    controller.dispose();
    await rig.dispose();
  });

  Track track([String name = 'bass']) =>
      TrackTree(rig.registry).trackAt(addr('track.$name'))!;
  EffectDevice effect(FxKind kind) => EffectDevice(FxDefinition(kind: kind));

  test('it counts the slots of each clip and knows the unused ones', () {
    final library = controller.library;
    expect(library.slotCountOf(addr('clip.a')), 1);
    expect(library.slotCountOf(addr('clip.kept')), 0);
    expect(library.unusedClips, [addr('clip.c')]);

    var changes = 0;
    controller.addListener(() => changes++);
    rig.registry.setReferences(addr('verse.x'), const {});
    expect(library.unusedClips, [addr('clip.c'), addr('clip.kept')]);
    expect(changes, 1, reason: 'a clip can become unused without a slot');

    library.deleteUnusedClips();
    expect(library.clips.map((clip) => '${clip.$1}'), ['clip.a', 'clip.b']);
    controller.undoScope.undo();
    expect(library.clips, hasLength(4));
    expect(controller.undoScope.canUndo, isFalse);
  });

  test('a placed clip is a ghost when a slot has it already', () {
    controller.placeClip(addr('clip.a'), SlotCell(bass, 3));
    expect(controller.library.slotCountOf(addr('clip.a')), 2);
    expect(controller.selectedCell, SlotCell(bass, 3));
    controller.placeClip(addr('clip.c'), SlotCell(bass, 0));
    expect(track().slots.first!.clip, addr('clip.c'));

    for (final (clip, cell) in [
      ('clip.c', SlotCell(bass, 0)),
      ('clip.gone', SlotCell(bass, 1)),
      ('clip.c', SlotCell(addr('track.verb'), 0)),
    ]) {
      expect(controller.canPlaceClip(addr(clip), cell), isFalse);
      controller.placeClip(addr(clip), cell);
    }
    controller.undoScope
      ..undo()
      ..undo();
    expect(controller.undoScope.canUndo, isFalse);
  });

  test('a device goes in front of another, and a preset too', () {
    controller
      ..addDevice(bass, effect(FxKind.phaser))
      ..addDevice(bass, effect(FxKind.sweep), before: 'phaser');
    final preset = controller.savePreset(bass, 'sweep')!;
    controller
      ..addPreset(bass, preset, before: 'phaser')
      ..addPreset(bass, preset);
    expect(
      [for (final device in track().effects) device.name],
      ['sweep', 'sweep_2', 'phaser', 'sweep_3'],
    );
    expect(controller.savePreset(bass, 'gone'), isNull);

    controller
      ..addPreset(bass, addr('preset.gone'))
      ..addPreset(bass, preset, chain: const RackChainLocation('gone', 0))
      ..addPreset(addr('track.gone'), preset);
    expect(track().effects, hasLength(4));
  });

  test(
    'a patch that comes back to its track lands in front of the right one',
    () {
      final patch = addr('patch.swirl');
      final swirl = EffectDevice(
        FxDefinition(kind: FxKind.patcherInsert, patch: patch),
        name: 'swirl',
      );
      controller
        ..addDevice(bass, swirl)
        ..addDevice(bass, effect(FxKind.phaser))
        ..addDevice(bass, effect(FxKind.sweep))
        ..addDevice(bass, swirl, before: 'sweep');
      expect(
        [for (final device in track().effects) device.name],
        ['phaser', 'swirl', 'sweep'],
      );
    },
  );

  test('a track can be made for an instrument or a patch', () {
    final va = InstrumentDevice.synth(const VaSynth());
    controller.addTrackWith(va, group: addr('track.drums'));
    expect(track('drums.track_1').instrument, va);
    expect(controller.selected!.address, addr('track.drums.track_1'));

    final patch = addr('patch.swirl');
    controller.addTrackForPatch(patch);
    expect(track('track_1').instrument, isNull);
    expect(controller.sourcePlaceOf(patch), addr('track.track_1'));
    expect(rig.engine.patches.placementOf(patch), addr('track.track_1'));
    expect(controller.selected!.address, addr('track.track_1'));
    controller.placePatch(patch, addr('track.verb'));
    expect(controller.sourcePlaceOf(patch), addr('track.verb'));
    controller.undoScope
      ..undo()
      ..undo();
    expect(controller.sourcePlaceOf(patch), isNull);
    expect(rig.engine.patches.placementOf(patch), isNull);
    expect(rig.registry.contains(addr('track.track_1')), isFalse);

    controller
      ..addTrackWith(va, group: addr('track.gone'))
      ..addTrackForPatch(addr('patch.gone'))
      ..placePatch(patch, addr('track.gone'));
    controller.undoScope.undo();
    expect(controller.undoScope.canUndo, isFalse);
  });

  test('a preset holds what the device was, whatever happens to it', () {
    final preset = controller.savePreset(bass, 'sine')!;
    expect(controller.library.presets.single.$1, preset);
    expect(
      controller.library.presets.single.$2.section,
      DeviceSection.instrument,
    );
    final saved = controller.library.presets.single.$2;
    controller
      ..addDevice(bass, InstrumentDevice.synth(const VaSynth()))
      ..library.rename(preset, 'Soft');
    expect(controller.library.presets, <(EntityAddress, DevicePreset)>[
      (addr('preset.soft'), saved),
    ]);
  });
}
