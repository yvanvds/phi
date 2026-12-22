import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/midi/custom_transform_registry.dart';
import 'package:phi/domain/midi/transforms/scale_conformance_transform.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/device_preset.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/edit/slot_cell.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_payload.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:phi/surfaces/tracks/browser/browser_heading.dart';
import 'package:phi/surfaces/tracks/browser/browser_menu_button.dart';
import 'package:phi/surfaces/tracks/browser/browser_model.dart';
import 'package:phi/surfaces/tracks/browser/browser_row.dart';
import 'package:phi/surfaces/tracks/browser/browser_search_field.dart';
import 'package:phi/surfaces/tracks/browser/clips_section.dart';
import 'package:phi/surfaces/tracks/browser/devices_section.dart';
import 'package:phi/surfaces/tracks/browser/patches_section.dart';
import 'package:phi/surfaces/tracks/browser/tracks_browser.dart';
import 'package:phi/surfaces/tracks/devices/device_card.dart';
import 'package:phi/surfaces/tracks/devices/device_section_view.dart';
import 'package:phi/surfaces/tracks/devices/rack_chain_view.dart';
import 'package:phi/surfaces/tracks/slots/slot_cell_view.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_group_frame.dart';
import 'package:phi/surfaces/tracks/tracks_browser_area.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../../design/test_support/touchpad_scroll.dart';
import '../../domain/tracks/track_fixtures.dart';
import '../../engine/state/tracks/track_players_rig.dart';
import 'surface_in_pane.dart';

/// The browser of the Tracks surface (issue #692): `bass` has the clips `a` and
/// `b`, `keys` has `b`, and there are the group `drums` with `kick` in it, the
/// return `verb`, the preset `warm` (a VA synth) and the patch `swirl`. The clips
/// `c` and `fills.roll` are in no slot.
void main() {
  late TrackPlayersRig rig;
  late SessionState session;
  late TracksController controller;
  late CustomTransformRegistry customTransforms;
  late List<EntityAddress> opened;

  final warm = InstrumentDevice.synth(const VaSynth(), name: 'warm');

  setUp(() {
    rig = TrackPlayersRig()
      ..add(
        'bass',
        TrackPlayersRig.track(
          slots: [TrackPlayersRig.slot('a'), TrackPlayersRig.slot('b')],
        ),
      )
      ..add('keys', TrackPlayersRig.track(slots: [TrackPlayersRig.slot('b')]));
    rig.registry
      ..createGroup(addr('track.drums'), payload: TrackGroup())
      ..createEntity(addr('track.drums.kick'), payload: Track())
      ..createEntity(addr('track.verb'), payload: ReturnTrack())
      ..createEntity(
        addr('clip.fills.roll'),
        payload: TrackPlayersRig.clip([60]),
      )
      ..createEntity(addr('preset.warm'), payload: DevicePreset(warm))
      ..createEntity(addr('patch.swirl'), payload: PatchPayload.empty);
    session = SessionState();
    customTransforms = CustomTransformRegistry();
    opened = [];
    controller = TracksController(
      registry: rig.registry,
      live: rig.engine.tracks,
    );
  });

  tearDown(() async {
    controller.dispose();
    session.dispose();
    customTransforms.dispose();
    await rig.dispose();
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1800, 1100),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SurfaceInPane(
            child: TracksSurface(
              engine: rig.engine,
              session: session,
              controller: controller,
              customTransforms: customTransforms,
              onOpenPatch: opened.add,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(TracksBrowserArea.toggleKey));
    await tester.pumpAndSettle();
  }

  TrackPayload payload(String track) =>
      TrackTree(rig.registry).payloadAt(addr('track.$track'))!;
  Track track(String name) => payload(name) as Track;
  List<String> names(String track) => [
    for (final device in payload(track).devices) device.name,
  ];
  List<String?> clipsOn(String name) => [
    for (final slot in track(name).slots) slot?.clip.segments.join('.'),
  ];
  List<String> clips() => [
    for (final (address, isGroup: _) in controller.library.clips)
      address.segments.join('.'),
  ];

  Finder row(String address) => find.byKey(BrowserRow.keyFor(addr(address)));
  Finder inRow(String address, Finder what) =>
      find.descendant(of: row(address), matching: what);
  Finder device(DeviceSection section, String label) =>
      find.byKey(DevicesSection.rowKey(section, label));
  Finder heading(String title) => find.byKey(BrowserHeading.keyFor(title));
  Finder cell(String track, int row) =>
      find.byKey(SlotCellView.keyFor(SlotCell(addr('track.$track'), row)));
  Finder column(String track) =>
      find.byKey(TrackColumn.keyFor(addr('track.$track')));
  Finder section(DeviceSection section) =>
      find.byKey(DeviceSectionView.keyFor(section));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(BrowserSearchField.fieldKey), text);
    await tester.pumpAndSettle();
  }

  Future<void> dragTo(WidgetTester tester, Finder from, Offset to) async {
    final gesture = await tester.startGesture(tester.getCenter(from));
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> drag(WidgetTester tester, Finder from, Finder to) =>
      dragTo(tester, from, tester.getCenter(to));

  /// Picks [item] from the menu that a right-click on [finder] opens.
  Future<void> pick(WidgetTester tester, Finder finder, String item) async {
    await tester.tap(finder, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tap(tester, find.text(item));
  }

  /// Picks [item] from the menu of the heading [title].
  Future<void> pickOf(WidgetTester tester, String title, String item) async {
    await tap(
      tester,
      find.descendant(
        of: heading(title),
        matching: find.byType(BrowserMenuButton),
      ),
    );
    await tap(tester, find.text(item));
  }

  Future<void> type(WidgetTester tester, Finder row, String name) async {
    await tester.enterText(
      find.descendant(of: row, matching: find.byType(EditableText)),
      name,
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  group('what it lists', () {
    testWidgets('clips with their slots, presets and patches', (tester) async {
      await pump(tester);
      expect(inRow('clip.a', find.text('×1')), findsOneWidget);
      expect(inRow('clip.b', find.text('×2')), findsOneWidget);
      expect(inRow('clip.c', find.text('unused')), findsOneWidget);
      expect(inRow('clip.fills.roll', find.text('unused')), findsOneWidget);
      expect(inRow('clip.fills', find.text('unused')), findsNothing);
      expect(inRow('preset.warm', find.text('VA')), findsOneWidget);
      expect(row('patch.swirl'), findsOneWidget);

      await pick(tester, row('patch.swirl'), PatchesSection.openLabel);
      expect(opened, [addr('patch.swirl')]);
    });

    testWidgets('devices by type, live-coded ones too', (tester) async {
      await pump(tester);
      expect(device(DeviceSection.instrument, 'VA'), findsNothing);
      for (final title in [
        BrowserModel.midiEffects,
        BrowserModel.instruments,
        BrowserModel.audioEffects,
      ]) {
        await tester.ensureVisible(heading(title));
        await tap(tester, heading(title));
      }
      expect(device(DeviceSection.midi, 'scale'), findsOneWidget);
      expect(device(DeviceSection.instrument, 'VA'), findsOneWidget);
      expect(device(DeviceSection.effects, 'phaser'), findsOneWidget);

      customTransforms.register(name: 'wobble', transform: (notes) => notes);
      await tester.pumpAndSettle();
      expect(device(DeviceSection.midi, 'wobble'), findsOneWidget);
      await tap(tester, heading(BrowserModel.devices));
      expect(heading(BrowserModel.instruments), findsNothing);
    });

    testWidgets('a closed group hides what is in it', (tester) async {
      await pump(tester);
      await tap(tester, inRow('clip.fills', find.text('fills')));
      expect(row('clip.fills.roll'), findsNothing);
      await tap(tester, inRow('clip.fills', find.text('fills')));
      expect(row('clip.fills.roll'), findsOneWidget);
    });

    testWidgets('two fingers on a touchpad scroll it', (tester) async {
      await pump(tester, size: const Size(1200, 420));
      final before = tester.getTopLeft(row('clip.a')).dy;
      await touchpadScroll(
        tester,
        tester.getCenter(row('clip.b')),
        const Offset(0, -60),
      );
      expect(tester.getTopLeft(row('clip.a')).dy, lessThan(before));
      expect(controller.undoScope.canUndo, isFalse);
    });
  });

  group('search', () {
    testWidgets('finds in every section, closed or not', (tester) async {
      await pump(tester);
      await search(tester, 'W');
      expect(row('preset.warm'), findsOneWidget);
      expect(row('patch.swirl'), findsOneWidget);
      expect(device(DeviceSection.effects, 'sweep'), findsOneWidget);
      expect(device(DeviceSection.effects, 'phaser'), findsNothing);
      expect(heading(BrowserModel.instruments), findsNothing);
      expect(heading(BrowserModel.clips), findsNothing);

      await search(tester, 'nope');
      expect(find.text(TracksBrowser.nothingFound), findsOneWidget);

      await tap(tester, find.byKey(BrowserSearchField.clearKey));
      expect(row('clip.a'), findsOneWidget);
      expect(device(DeviceSection.effects, 'sweep'), findsNothing);
    });

    testWidgets('finds a clip with its group, and a group with its clips', (
      tester,
    ) async {
      await pump(tester);
      await tap(tester, inRow('clip.fills', find.text('fills')));
      for (final text in ['roll', 'fill']) {
        await search(tester, text);
        expect(row('clip.fills'), findsOneWidget);
        expect(row('clip.fills.roll'), findsOneWidget);
        expect(row('clip.a'), findsNothing);
      }
    });
  });

  group('a clip', () {
    testWidgets('dropped on a slot is a ghost when it is in use', (
      tester,
    ) async {
      await pump(tester);
      await drag(tester, row('clip.a'), cell('keys', 2));
      expect(clipsOn('keys'), ['b', null, 'a']);
      expect(controller.slotCountOf(addr('clip.a')), 2);
      expect(inRow('clip.a', find.text('×2')), findsOneWidget);

      await drag(tester, row('clip.c'), cell('bass', 0));
      expect(clipsOn('bass'), ['c', 'b'], reason: 'it replaces what was there');
      expect(inRow('clip.c', find.text('×1')), findsOneWidget);
      controller.undoScope
        ..undo()
        ..undo();
      expect(clipsOn('bass'), ['a', 'b']);
      expect(controller.undoScope.canUndo, isFalse);
    });

    testWidgets('does nothing elsewhere, and nor does a group', (tester) async {
      await pump(tester);
      await drag(tester, row('clip.a'), cell('bass', 0));
      await drag(tester, row('clip.a'), column('verb'));
      await drag(tester, row('clip.fills'), cell('bass', 3));
      expect(controller.undoScope.canUndo, isFalse);
    });

    testWidgets('is renamed, and its slots follow', (tester) async {
      await pump(tester);
      await pick(tester, row('clip.b'), 'rename');
      await type(tester, row('clip.b'), 'My Verse');
      expect(clipsOn('bass'), ['a', 'my_verse']);
      expect(clipsOn('keys'), ['my_verse']);
      expect(row('clip.my_verse'), findsOneWidget);
    });

    testWidgets('goes into a group and out again', (tester) async {
      await pump(tester);
      await pickOf(tester, BrowserModel.clips, ClipsSection.newGroupLabel);
      await type(tester, row('clip.group'), 'Verses');
      expect(clips(), contains('verses'));

      await drag(tester, row('clip.a'), row('clip.verses'));
      expect(clipsOn('bass').first, 'verses.a');
      // On a clip in a group: beside it.
      await drag(tester, row('clip.b'), row('clip.verses.a'));
      expect(clipsOn('keys'), ['verses.b']);
      await drag(tester, row('clip.fills'), row('clip.verses'));
      expect(clips(), contains('verses.fills.roll'));

      await drag(tester, row('clip.verses.a'), heading(BrowserModel.clips));
      expect(clipsOn('bass').first, 'a');
    });

    testWidgets('is deleted, after a warning when it is used', (tester) async {
      await pump(tester);
      await pick(tester, row('clip.b'), 'delete');
      expect(find.text('• track.bass'), findsOneWidget);
      expect(find.text('• track.keys'), findsOneWidget);
      await tap(tester, find.text('cancel'));
      expect(clips(), contains('b'));
      await pick(tester, row('clip.b'), 'delete');
      await tap(tester, find.text('delete'));
      expect(clips(), isNot(contains('b')));

      await pick(tester, row('clip.fills'), 'delete');
      expect(clips(), ['a', 'c'], reason: 'nothing uses it');
      controller.undoScope
        ..undo()
        ..undo();
      expect(clips(), ['a', 'b', 'c', 'fills', 'fills.roll']);
    });

    testWidgets('that nothing uses goes with delete unused clips', (
      tester,
    ) async {
      await pump(tester);
      Future<void> deleteUnused() =>
          pickOf(tester, BrowserModel.clips, ClipsSection.deleteUnusedLabel);

      await deleteUnused();
      expect(find.textContaining('2 clips: c, fills.roll.'), findsOneWidget);
      await tap(tester, find.text('cancel'));
      expect(clips(), hasLength(5));

      await deleteUnused();
      await tap(tester, find.text('delete'));
      expect(clips(), ['a', 'b', 'fills']);

      // There is nothing left to delete.
      await deleteUnused();
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tapAt(const Offset(900, 20));
      await tester.pumpAndSettle();

      controller.undoScope.undo();
      await tester.pumpAndSettle();
      expect(clips(), ['a', 'b', 'c', 'fills', 'fills.roll']);
      expect(row('clip.c'), findsOneWidget);
      expect(controller.undoScope.canUndo, isFalse);
    });

    testWidgets('a click here takes Delete away from the slots', (
      tester,
    ) async {
      await pump(tester);
      await tap(tester, cell('bass', 0));
      await tap(tester, inRow('clip.b', find.text('b')));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pumpAndSettle();
      expect(clipsOn('bass'), ['a', 'b']);

      // From the search field, one click gives it back.
      await tap(tester, find.byKey(BrowserSearchField.fieldKey));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(clipsOn('bass'), ['a', 'b']);
      await tap(tester, cell('bass', 0));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(clipsOn('bass'), [null, 'b']);
      await tester.pumpAndSettle();
    }, variant: TargetPlatformVariant.desktop());
  });

  group('a device', () {
    testWidgets('dropped on a column goes last in its section', (tester) async {
      await pump(tester);
      await search(tester, 'p');
      await drag(
        tester,
        device(DeviceSection.effects, 'phaser'),
        column('bass'),
      );
      await drag(
        tester,
        device(DeviceSection.midi, 'transpose'),
        // Also on a slot.
        cell('bass', 0),
      );
      expect(names('bass'), ['transpose', 'sine', 'phaser']);
      expect(controller.selected!.address, addr('track.bass'));
      expect(find.byKey(DeviceCard.keyFor('phaser')), findsOneWidget);

      // A return and a group only have audio effects.
      for (final name in ['verb', 'drums']) {
        await drag(
          tester,
          device(DeviceSection.midi, 'transpose'),
          column(name),
        );
        await drag(
          tester,
          device(DeviceSection.effects, 'phaser'),
          column(name),
        );
        expect(names(name), ['phaser']);
      }
    });

    testWidgets('goes where it is dropped in the device line', (tester) async {
      rig.change(
        'bass',
        Track(
          midi: [
            transposeDevice(1, name: 'up'),
            MidiRackDevice(chains: [MidiRackChain()]),
          ],
          effects: [
            EffectDevice(const FxDefinition(kind: FxKind.phaser)),
            EffectDevice(const FxDefinition(kind: FxKind.sweep)),
          ],
        ),
      );
      await pump(tester);
      controller.select(rig.engine.tracks.stripAt(addr('track.bass'))!);
      await tester.pumpAndSettle();
      await search(tester, 'l');
      final delay = device(DeviceSection.effects, 'lowpass delay');
      final scale = device(DeviceSection.midi, 'scale');
      Offset leftOf(Finder card) =>
          tester.getRect(card).centerLeft + const Offset(10, 0);

      await dragTo(
        tester,
        delay,
        leftOf(find.byKey(DeviceCard.keyFor('sweep'))),
      );
      expect(names('bass'), ['up', 'rack', 'phaser', 'delay', 'sweep']);
      // In a section where it does not fit: last in its own.
      await drag(tester, scale, section(DeviceSection.effects));
      expect(names('bass').take(3), ['up', 'rack', 'scale']);
      await drag(tester, scale, find.byType(RackChainView));
      final rack = payload('bass').deviceNamed('rack')! as MidiRackDevice;
      expect(rack.chains.single.devices.single.name, 'scale_2');
      expect(
        (rack.chains.single.devices.single as MidiTransformDevice).transform,
        isA<ScaleConformanceTransform>(),
      );
    });

    testWidgets('an instrument beside the tracks makes a new one', (
      tester,
    ) async {
      await pump(tester);
      await tap(tester, heading(BrowserModel.instruments));
      final va = device(DeviceSection.instrument, 'VA');
      final free =
          tester.getRect(find.byType(TrackGroupFrame)).topRight +
          const Offset(60, 200);
      await dragTo(tester, va, free);
      expect(track('track_1').instrument!.synth, isA<VaSynth>());
      expect(controller.selected!.address, addr('track.track_1'));

      final edge =
          tester.getRect(find.byType(TrackGroupFrame)).centerRight -
          const Offset(10, 0);
      await dragTo(tester, va, edge);
      expect(track('drums.track_1').instrument!.synth, isA<VaSynth>());

      // An effect would have nothing to work on.
      final before = controller.undoScope.lastCommand;
      await tap(tester, heading(BrowserModel.audioEffects));
      await dragTo(
        tester,
        device(DeviceSection.effects, 'phaser'),
        tester.getRect(column('track_1')).topRight + const Offset(60, 200),
      );
      expect(controller.undoScope.lastCommand, before);
    });
  });

  group('a preset', () {
    testWidgets('is saved from a device, named, and copied to a track', (
      tester,
    ) async {
      await pump(tester);
      controller
        ..addDevice(
          addr('track.bass'),
          EffectDevice(
            const FxDefinition(kind: FxKind.phaser, params: {'impact': 0.5}),
          ),
        )
        ..select(rig.engine.tracks.stripAt(addr('track.bass'))!);
      await tester.pumpAndSettle();
      // The browser opens by itself.
      await tap(tester, find.byKey(TracksBrowserArea.toggleKey));
      expect(find.byType(TracksBrowser), findsNothing);
      final save = find.descendant(
        of: find.byKey(DeviceCard.keyFor('phaser')),
        matching: find.byKey(DeviceCard.saveKey),
      );
      await tester.ensureVisible(save);
      await tap(tester, save);
      await type(tester, row('preset.phaser'), 'Slow Swirl');
      expect(row('preset.slow_swirl'), findsOneWidget);

      await drag(tester, row('preset.slow_swirl'), column('keys'));
      await drag(tester, row('preset.slow_swirl'), column('verb'));
      EffectDevice on(String track) => payload(track).effects.single;
      expect(on('keys').fx, on('bass').fx);
      controller.changeDevice(
        addr('track.keys'),
        'phaser',
        (device) =>
            (device as EffectDevice).withFx(device.fx.withParam('impact', 0.1)),
      );
      expect(on('bass').fx.params['impact'], 0.5);
      expect(on('verb').fx.params['impact'], 0.5);
    });

    testWidgets('can be renamed and deleted, and its devices stay', (
      tester,
    ) async {
      await pump(tester);
      await drag(tester, row('preset.warm'), column('bass'));
      expect(track('bass').instrument!.synth, warm.synth);
      await pick(tester, row('preset.warm'), 'rename');
      await type(tester, row('preset.warm'), 'Cold');
      await pick(tester, row('preset.cold'), 'delete');
      expect(controller.library.presets, isEmpty);
      expect(track('bass').instrument!.synth, warm.synth);
      controller.undoScope.undo();
      await tester.pumpAndSettle();
      expect(row('preset.cold'), findsOneWidget);
    });
  });

  group('a patch', () {
    final swirl = addr('patch.swirl');

    testWidgets('dropped on a column is an effect or a source', (tester) async {
      await pump(tester);
      await drag(tester, row('patch.swirl'), column('bass'));
      await tap(tester, find.text('play here'));
      expect(controller.sourcePlaceOf(swirl), addr('track.bass'));
      expect(names('bass'), ['sine']);
      expect(inRow('patch.swirl', find.text('src bass')), findsOneWidget);

      await drag(tester, row('patch.swirl'), column('verb'));
      await tap(tester, find.text('use as an effect'));
      expect(names('verb'), ['swirl']);
      expect(
        inRow('patch.swirl', find.text('fx verb · src bass')),
        findsOneWidget,
      );
    });

    testWidgets('leaves the track where it was an effect, after a question', (
      tester,
    ) async {
      await pump(tester);
      controller.select(rig.engine.tracks.stripAt(addr('track.bass'))!);
      await tester.pumpAndSettle();
      await drag(tester, row('patch.swirl'), section(DeviceSection.effects));
      expect(names('bass'), ['sine', 'swirl']);
      // It is there already.
      await drag(tester, row('patch.swirl'), section(DeviceSection.effects));
      expect(names('bass'), ['sine', 'swirl']);

      for (final (answer, onBass) in [('cancel', true), ('move', false)]) {
        await drag(tester, row('patch.swirl'), column('keys'));
        await tap(tester, find.text('use as an effect'));
        await tap(tester, find.text(answer));
        expect(names('bass').contains('swirl'), onBass);
        expect(names('keys').contains('swirl'), !onBass);
      }
    });

    testWidgets('beside the tracks gets a track to play on', (tester) async {
      await pump(tester);
      await dragTo(
        tester,
        row('patch.swirl'),
        tester.getRect(find.byType(TrackGroupFrame)).topRight +
            const Offset(60, 200),
      );
      expect(track('track_1').instrument, isNull);
      expect(controller.sourcePlaceOf(swirl), addr('track.track_1'));
      controller.undoScope.undo();
      expect(controller.undoScope.canUndo, isFalse);
    });
  });
}
