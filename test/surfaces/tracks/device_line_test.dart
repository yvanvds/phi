import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/toggle/phi_toggle.dart';
import 'package:phi/domain/fx/fx_definition.dart';
import 'package:phi/domain/fx/fx_kind.dart';
import 'package:phi/domain/midi/custom_transform_registry.dart';
import 'package:phi/domain/midi/graph/runtime_variable_condition.dart';
import 'package:phi/domain/midi/graph/state_match_condition.dart';
import 'package:phi/domain/midi/midi_transform_kind.dart';
import 'package:phi/domain/midi/transforms/scale_conformance_transform.dart';
import 'package:phi/domain/midi/transforms/transpose_transform.dart';
import 'package:phi/domain/midi/transforms/unbound_custom_transform.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/synth/sampler_synth.dart';
import 'package:phi/domain/synth/sine_synth.dart';
import 'package:phi/domain/synth/va_synth.dart';
import 'package:phi/domain/tracks/devices/device_catalog.dart';
import 'package:phi/domain/tracks/devices/device_section.dart';
import 'package:phi/domain/tracks/devices/effect_device.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/devices/midi_rack_chain.dart';
import 'package:phi/domain/tracks/devices/midi_rack_device.dart';
import 'package:phi/domain/tracks/devices/midi_transform_device.dart';
import 'package:phi/domain/tracks/edit/rack_chain_location.dart';
import 'package:phi/domain/tracks/return_track.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_group.dart';
import 'package:phi/domain/tracks/track_payload.dart';
import 'package:phi/domain/tracks/track_tree.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/tracks/tracks_controller.dart';
import 'package:phi/surfaces/racks/editors/editor_slider_row.dart';
import 'package:phi/surfaces/racks/editors/sampler_synth_editor.dart';
import 'package:phi/surfaces/racks/rack_asset_source.dart';
import 'package:phi/surfaces/tracks/detail_header.dart';
import 'package:phi/surfaces/tracks/devices/chain_condition_picker.dart';
import 'package:phi/surfaces/tracks/devices/device_add_button.dart';
import 'package:phi/surfaces/tracks/devices/device_card.dart';
import 'package:phi/surfaces/tracks/devices/device_drag.dart';
import 'package:phi/surfaces/tracks/devices/device_section_view.dart';
import 'package:phi/surfaces/tracks/devices/midi_rack_view.dart';
import 'package:phi/surfaces/tracks/devices/patch_effect_parameters.dart';
import 'package:phi/surfaces/tracks/devices/rack_chain_view.dart';
import 'package:phi/surfaces/tracks/drag_grip.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_column_header.dart';
import 'package:phi/surfaces/tracks/tracks_detail_area.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../../engine/test_doubles/fake_yse_gateway.dart';

/// Answers every pick with [ref].
class _FakeAssetSource implements RackAssetSource {
  _FakeAssetSource(this.ref);

  final String ref;

  @override
  Future<String?> pickAsset(RackAssetKind kind) async => ref;
}

/// The device line of the selected track (issue #691), on `bass`, the group
/// `drums` and the return `verb`.
void main() {
  late FakeYseGateway gateway;
  late PhiEngine engine;
  late ProjectRegistry registry;
  late SessionState session;
  late TracksController controller;
  late CustomTransformRegistry customTransforms;
  late List<EntityAddress> opened;

  EntityAddress addr(String dotted) => EntityAddress.parse(dotted);

  setUp(() {
    gateway = FakeYseGateway();
    engine = PhiEngine(gateway)..start();
    registry = ProjectRegistry()
      ..createEntity(addr('track.bass'), payload: Track())
      ..createGroup(addr('track.drums'), payload: TrackGroup())
      ..createEntity(addr('track.verb'), payload: ReturnTrack());
    engine.bindProject(registry);
    session = SessionState();
    customTransforms = CustomTransformRegistry();
    opened = [];
    controller = TracksController(registry: registry, live: engine.tracks);
  });

  tearDown(() async {
    controller.dispose();
    await engine.dispose();
    await gateway.dispose();
    registry.dispose();
    session.dispose();
    customTransforms.dispose();
  });

  Track bass() => TrackTree(registry).trackAt(addr('track.bass'))!;
  void setBass(Track track) =>
      registry.updateEntityPayload(addr('track.bass'), track);

  MidiTransformDevice transpose(String name, [int semitones = 1]) =>
      MidiTransformDevice(
        TransposeTransform(semitones: semitones, label: ''),
        name: name,
      );
  EffectDevice effect(FxKind kind) => EffectDevice(FxDefinition(kind: kind));

  Future<void> pump(
    WidgetTester tester, {
    String track = 'track.bass',
    RackAssetSource? assetSource,
    Size size = const Size(1800, 1000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TracksSurface(
            engine: engine,
            session: session,
            controller: controller,
            assetSource: assetSource,
            customTransforms: customTransforms,
            onOpenPatch: opened.add,
          ),
        ),
      ),
    );
    controller.select(engine.tracks.stripAt(addr(track))!);
    await tester.pumpAndSettle();
  }

  Finder card(String name) => find.byKey(DeviceCard.keyFor(name));
  Finder inCard(String name, Finder what) =>
      find.descendant(of: card(name), matching: what);
  Finder section(DeviceSection section) =>
      find.byKey(DeviceSectionView.keyFor(section));

  Future<void> add(
    WidgetTester tester,
    DeviceSection section,
    String label, {
    RackChainLocation? chain,
  }) async {
    await tester.tap(find.byKey(DeviceAddButton.keyFor(section, chain: chain)));
    await tester.pumpAndSettle();
    final text = find.text(label).last;
    await tester.ensureVisible(text);
    await tester.tap(text);
    await tester.pumpAndSettle();
  }

  Future<void> drag(WidgetTester tester, String name, Offset to) async {
    final gesture = await tester.startGesture(
      tester.getCenter(inCard(name, find.byType(DragGrip<DeviceDrag>)).first),
    );
    await tester.pump();
    await gesture.moveTo(to);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Offset leftOf(WidgetTester tester, Finder finder) =>
      tester.getRect(finder).centerLeft + const Offset(10, 0);

  double opacityOf(WidgetTester tester, Finder finder) =>
      tester.widget<Opacity>(finder).opacity;

  String shownName(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(DetailHeader.nameKey)).data!;

  group('selecting', () {
    testWidgets('a press on a header shows that device line', (tester) async {
      setBass(Track(midi: [transpose('up')]));
      await pump(tester, track: 'track.verb');
      expect(shownName(tester), 'verb');

      await tester.tap(find.byKey(TracksDetailArea.toggleKey));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(TrackColumn.keyFor(addr('track.bass'))),
          matching: find.text('bass'),
        ),
      );
      await tester.pumpAndSettle();

      expect(shownName(tester), 'bass');
      expect(card('up'), findsOneWidget, reason: 'the area opens by itself');
      Color background(String track) => tester
          .widget<ColoredBox>(
            find.descendant(
              of: find.byKey(TrackColumn.keyFor(addr(track))),
              matching: find.byKey(TrackColumnHeader.backgroundKey),
            ),
          )
          .color;
      expect(background('track.bass'), TrackColumnHeader.selectedColor);
      expect(background('track.verb'), isNot(TrackColumnHeader.selectedColor));

      controller.rename(addr('track.bass'), 'sub');
      await tester.pumpAndSettle();
      expect(shownName(tester), 'sub');
      controller.delete(addr('track.sub'));
      await tester.pumpAndSettle();
      expect(find.text('select a track to see its devices'), findsOneWidget);
    });

    testWidgets('a track has three sections, left to right', (tester) async {
      await pump(tester);
      final lefts = [
        for (final s in DeviceSection.values) tester.getRect(section(s)).left,
      ];
      expect(lefts, [...lefts]..sort());
    });

    for (final track in ['track.drums', 'track.verb']) {
      testWidgets('$track only has audio effects', (tester) async {
        await pump(tester, track: track);
        expect(section(DeviceSection.effects), findsOneWidget);
        expect(section(DeviceSection.midi), findsNothing);
        expect(section(DeviceSection.instrument), findsNothing);

        await add(tester, DeviceSection.effects, 'phaser');
        expect(card('phaser'), findsOneWidget);
        final TrackPayload payload = TrackTree(registry)
            .payloadAt(addr(track))!;
        expect(payload.effects.single.kind, FxKind.phaser);
      });
    }
  });

  group('devices', () {
    testWidgets('are added from the menu of each section', (tester) async {
      await pump(tester);
      await add(tester, DeviceSection.midi, 'scale');
      await add(tester, DeviceSection.midi, 'scale');
      await add(tester, DeviceSection.instrument, 'VA');
      await add(tester, DeviceSection.effects, 'lowpass delay');
      expect(
        [for (final d in bass().devices) d.name],
        ['scale', 'scale_2', 'va', 'delay'],
      );
      for (final device in bass().devices) {
        expect(card(device.name), findsOneWidget);
      }

      // An instrument takes the place of the other.
      await add(tester, DeviceSection.instrument, 'sampler');
      expect(bass().instrument!.synth, isA<SamplerSynth>());
      expect(card('va'), findsNothing);
    });

    testWidgets('are reordered by dragging, within their section only', (
      tester,
    ) async {
      setBass(
        Track(
          midi: [transpose('a'), transpose('b')],
          effects: [effect(FxKind.phaser), effect(FxKind.sweep)],
        ),
      );
      await pump(tester);

      await drag(tester, 'sweep', leftOf(tester, card('phaser')));
      expect([for (final d in bass().effects) d.name], ['sweep', 'phaser']);
      // Past the last one.
      await drag(
        tester,
        'a',
        tester.getRect(card('b')).centerRight + const Offset(12, 0),
      );
      expect([for (final d in bass().midi) d.name], ['b', 'a']);

      await drag(tester, 'b', leftOf(tester, card('phaser')));
      expect([for (final d in bass().midi) d.name], ['b', 'a']);
      expect([for (final d in bass().effects) d.name], ['sweep', 'phaser']);
    });

    testWidgets('are renamed in place, and say why a name is refused', (
      tester,
    ) async {
      setBass(Track(midi: [transpose('a'), transpose('b')]));
      await pump(tester);
      Future<void> rename(String from, String to) async {
        await tester.tap(inCard(from, find.text(from)));
        await tester.pumpAndSettle();
        await tester.enterText(inCard(from, find.byType(TextField)).first, to);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await rename('a', 'Octave Down');
      expect(bass().midi.first.name, 'octave_down');
      await rename('b', 'octave_down');
      expect(bass().midi.last.name, 'b');
      expect(inCard('b', find.textContaining('has this name')), findsOneWidget);
    });

    testWidgets('are switched off and on, and removed', (tester) async {
      setBass(Track(instrument: InstrumentDevice.synth(const SineSynth())));
      await pump(tester);
      Finder body() => inCard('sine', find.byType(Opacity)).first;

      expect(opacityOf(tester, body()), 1);
      await tester.tap(inCard('sine', find.byType(PhiToggle)));
      await tester.pumpAndSettle();
      expect(bass().instrument!.active, isFalse);
      expect(opacityOf(tester, body()), lessThan(1));
      await tester.tap(inCard('sine', find.byType(PhiToggle)));
      await tester.pumpAndSettle();
      expect(bass().instrument!.active, isTrue);

      await tester.tap(inCard('sine', find.byKey(DeviceCard.removeKey)));
      await tester.pumpAndSettle();
      expect(bass().instrument, isNull);
    });

    testWidgets('that need the whole clip are marked clip only', (
      tester,
    ) async {
      await pump(tester);
      await add(tester, DeviceSection.midi, 'transpose');
      await add(tester, DeviceSection.midi, 'reverse');
      await add(tester, DeviceSection.midi, 'rack');
      Finder mark(String name) =>
          inCard(name, find.text(DeviceCard.clipOnlyLabel));
      expect(mark('transpose'), findsNothing);
      expect(mark('reverse'), findsOneWidget);
      expect(mark('rack'), findsNothing);
    });

    testWidgets('that are live-coded can be added, and say when their script '
        'has not run', (tester) async {
      setBass(
        Track(
          midi: [
            MidiTransformDevice(
              const UnboundCustomTransform(
                definitionName: 'octave up',
                kind: MidiTransformKind.pitch,
                label: '',
              ),
            ),
          ],
        ),
      );
      await pump(tester);
      final waiting = find.textContaining('run the script');
      expect(inCard('octave_up', waiting), findsOneWidget);

      customTransforms.register(name: 'octave up', transform: (notes) => notes);
      await tester.pumpAndSettle();
      expect(waiting, findsNothing);
      await tester.tap(find.byKey(DeviceAddButton.keyFor(DeviceSection.midi)));
      await tester.pumpAndSettle();
      expect(find.text('octave up'), findsNWidgets(2));
    });
  });

  group('parameters', () {
    testWidgets('one slider drag is one undo step', (tester) async {
      setBass(Track(instrument: InstrumentDevice.synth(const VaSynth())));
      await pump(tester);
      double detune() =>
          (bass().instrument!.synth! as VaSynth).oscillators.first.detune;

      final gesture = await tester.startGesture(
        tester.getCenter(
          inCard('va', find.widgetWithText(EditorSliderRow, 'detune')),
        ),
      );
      for (var i = 0; i < 3; i++) {
        await gesture.moveBy(const Offset(15, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(detune(), greaterThan(0));

      controller.undoScope.undo();
      expect(detune(), 0);
      expect(controller.undoScope.canUndo, isFalse);
    });

    testWidgets(
      'one step of a screen reader is one undo step, also after typing '
      '(#752)',
      (tester) async {
        setBass(Track(instrument: InstrumentDevice.synth(const VaSynth())));
        await pump(tester);
        VaSynth va() => bass().instrument!.synth! as VaSynth;
        final before = va();
        final voiceCount = inCard('va', find.byType(TextField));
        await tester.scrollUntilVisible(
          voiceCount,
          200,
          scrollable: inCard('va', find.byType(Scrollable)).first,
        );
        await tester.enterText(voiceCount, '12');
        await tester.pump();

        final gain = find.semantics.byLabel('gain');
        for (var i = 0; i < 2; i++) {
          tester.semantics.decrease(gain);
          await tester.pumpAndSettle();
        }
        expect(va().gain, closeTo(before.gain - 0.1, 1e-9));

        controller.undoScope.undo();
        expect(va().gain, closeTo(before.gain - 0.05, 1e-9));
        controller.undoScope.undo();
        expect(va().gain, before.gain);
        expect(va().voiceCount, 12);
        controller.undoScope.undo();
        expect(va(), before);
        expect(controller.undoScope.canUndo, isFalse);
      },
    );

    testWidgets('typing is heard per key and is one undo step, which the field '
        'follows', (tester) async {
      setBass(Track(midi: [transpose('up', 3)]));
      await pump(tester);
      int semitones() =>
          ((bass().midi.single as MidiTransformDevice).transform
                  as TransposeTransform)
              .semitones;
      final field = inCard('up', find.byType(TextField));

      await tester.tap(field);
      await tester.enterText(field, '1');
      await tester.pump();
      expect(semitones(), 1);
      await tester.enterText(field, '12');
      await tester.pump();
      expect(semitones(), 12);
      expect(
        tester.widget<TextField>(field).controller!.text,
        '12',
        reason: 'its own edit does not start the field over',
      );

      controller.undoScope.undo();
      await tester.pumpAndSettle();
      expect(semitones(), 3);
      expect(tester.widget<TextField>(field).controller!.text, '3');
      expect(controller.undoScope.canUndo, isFalse);
    });

    testWidgets('a scale is picked in its own editor', (tester) async {
      await pump(tester);
      await add(tester, DeviceSection.midi, 'scale');
      ScaleConformanceTransform scale() =>
          (bass().midi.single as MidiTransformDevice).transform
              as ScaleConformanceTransform;
      final before = scale().tuning.degreesCents;

      await tester.tap(inCard('scale', find.byType(PopupMenuButton<String>)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('just minor').last);
      await tester.pumpAndSettle();
      expect(scale().tuning.degreesCents, isNot(before));
    });

    testWidgets('an effect has no second bypass next to its switch', (
      tester,
    ) async {
      setBass(Track(effects: [effect(FxKind.lowpass)]));
      await pump(tester);
      expect(find.text('impact'), findsOneWidget);
      expect(find.text('bypass'), findsNothing);
    });

    testWidgets('a sample is imported into the sampler', (tester) async {
      setBass(Track(instrument: InstrumentDevice.synth(const SamplerSynth())));
      await pump(tester, assetSource: _FakeAssetSource('assets/kick.wav'));
      await tester.tap(find.byKey(SamplerSynthEditor.loadSampleKey));
      await tester.pumpAndSettle();
      expect(
        (bass().instrument!.synth! as SamplerSynth).recipe!.file,
        'assets/kick.wav',
      );
    });

    testWidgets('external MIDI has a channel', (tester) async {
      await pump(tester);
      await add(tester, DeviceSection.instrument, 'external MIDI');
      await tester.enterText(inCard('external', find.byType(TextField)), '10');
      await tester.pump();
      expect(bass().instrument!.channel, 10);
    });
  });

  group('a MIDI rack', () {
    final live = addr('state.live');

    Finder chain(int index) => find.byKey(RackChainView.keyFor('rack', index));
    Finder inChain(int index, Finder what) =>
        find.descendant(of: chain(index), matching: what);
    MidiRackDevice rack() => bass().deviceNamed('rack')! as MidiRackDevice;

    /// Chain 1 plays in `state.live`, chain 2 while `mood` is `dark`.
    void addRack() {
      for (final name in ['live', 'other']) {
        engine.stateMachine.addState(name: name, position: Offset.zero);
      }
      engine.stateMachine.setLive(live);
      engine.runtimeVariables.define(name: 'mood', values: ['light', 'dark']);
      setBass(
        Track(
          midi: [
            transpose('up'),
            MidiRackDevice(
              chains: [
                MidiRackChain(
                  condition: StateMatchCondition(live),
                  devices: [transpose('a'), transpose('b')],
                ),
                MidiRackChain(
                  condition: const RuntimeVariableCondition(
                    name: 'mood',
                    expected: 'dark',
                  ),
                  devices: [transpose('c')],
                ),
              ],
            ),
          ],
        ),
      );
    }

    testWidgets('stacks its chains, dimmed while their condition does not '
        'hold', (tester) async {
      addRack();
      await pump(tester);

      expect(
        tester.getRect(chain(0)).bottom,
        lessThanOrEqualTo(tester.getRect(chain(1)).top),
      );
      expect(inChain(0, card('a')), findsOneWidget);
      expect(inChain(0, card('b')), findsOneWidget);
      expect(inChain(1, card('c')), findsOneWidget);
      expect(inChain(0, find.text('state · live')), findsOneWidget);
      expect(inChain(1, find.text('mood = dark')), findsOneWidget);

      expect(opacityOf(tester, chain(0)), 1);
      expect(opacityOf(tester, chain(1)), lessThan(1));

      engine.stateMachine.setLive(addr('state.other'));
      engine.runtimeVariables.setValue('mood', 'dark');
      await tester.pumpAndSettle();
      expect(opacityOf(tester, chain(0)), lessThan(1));
      expect(opacityOf(tester, chain(1)), 1);
    });

    testWidgets('gets chains, conditions and devices', (tester) async {
      engine.runtimeVariables.define(name: 'mood', values: ['light', 'dark']);
      await pump(tester);
      await add(tester, DeviceSection.midi, 'rack');
      expect(rack().chains, [MidiRackChain()]);

      await tester.tap(find.byKey(MidiRackView.addChainKey));
      await tester.pumpAndSettle();
      await tester.tap(inChain(1, find.byType(ChainConditionPicker)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('mood = dark').last);
      await tester.pumpAndSettle();
      expect(
        rack().chains.last.condition,
        const RuntimeVariableCondition(name: 'mood', expected: 'dark'),
      );

      await add(
        tester,
        DeviceSection.midi,
        'inversion',
        chain: const RackChainLocation('rack', 1),
      );
      expect(inChain(1, card('inversion')), findsOneWidget);

      await tester.tap(inChain(0, find.byKey(RackChainView.removeKey)));
      await tester.pumpAndSettle();
      expect(rack().chains.single.devices.single.name, 'inversion');
    });

    testWidgets('takes devices dragged in, out and between chains', (
      tester,
    ) async {
      addRack();
      await pump(tester);
      List<List<String>> names() => [
        for (final chain in rack().chains)
          [for (final device in chain.devices) device.name],
      ];

      await drag(tester, 'up', leftOf(tester, card('b')));
      expect(names(), [
        ['a', 'up', 'b'],
        ['c'],
      ]);
      await drag(tester, 'c', leftOf(tester, card('a')));
      expect(names(), [
        ['c', 'a', 'up', 'b'],
        <String>[],
      ]);
      await drag(
        tester,
        'a',
        tester.getRect(card('rack')).topLeft + const Offset(3, 40),
      );
      expect([for (final d in bass().midi) d.name], ['a', 'rack']);
    });

    testWidgets('does not go into itself', (tester) async {
      addRack();
      await pump(tester);
      final before = bass();
      await drag(tester, 'rack', leftOf(tester, card('b')));
      expect(bass(), before);
    });
  });

  for (final size in const [Size(1200, 200), Size(300, 700), Size(120, 100)]) {
    for (final choice in DeviceCatalog.forSection(DeviceSection.instrument)) {
      testWidgets('fits in $size with ${choice.label}', (tester) async {
        setBass(
          Track(
            midi: [
              transpose('up'),
              MidiRackDevice(
                chains: [
                  MidiRackChain(devices: [transpose('a'), transpose('b')]),
                ],
              ),
            ],
            instrument: choice.create() as InstrumentDevice,
            effects: [effect(FxKind.granulator), effect(FxKind.patcherInsert)],
          ),
        );
        await pump(tester, size: size);
        expect(tester.takeException(), isNull);
      });
    }
  }

  group('a patch as an effect', () {
    final grain = addr('patch.grain');
    List<EffectDevice> effectsOf(String track) =>
        TrackTree(registry).payloadAt(addr(track))!.effects;

    setUp(() => registry.createEntity(grain, payload: PatchPayload.empty));

    testWidgets('is added from the menu and opens in the Patcher', (
      tester,
    ) async {
      await pump(tester);
      await add(tester, DeviceSection.effects, 'grain');
      expect(effectsOf('track.bass').single.fx.patch, grain);

      await tester.tap(find.byKey(PatchEffectParameters.openKey));
      expect(opened, [grain]);

      registry.remove(grain);
      await tester.pumpAndSettle();
      expect(
        inCard('grain', find.textContaining('not in the project any more')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(PatchEffectParameters.openKey));
      expect(opened, hasLength(1));
    });

    testWidgets('moves from another track after a warning, as one undo step', (
      tester,
    ) async {
      setBass(
        Track(
          effects: [
            EffectDevice(
              FxDefinition(kind: FxKind.patcherInsert, patch: grain),
            ),
          ],
        ),
      );
      await pump(tester, track: 'track.verb');

      await add(tester, DeviceSection.effects, 'grain · on bass');
      await tester.tap(find.text('cancel'));
      await tester.pumpAndSettle();
      expect(effectsOf('track.bass'), hasLength(1));
      expect(effectsOf('track.verb'), isEmpty);

      await add(tester, DeviceSection.effects, 'grain · on bass');
      await tester.tap(find.text('move'));
      await tester.pumpAndSettle();
      expect(effectsOf('track.bass'), isEmpty);
      expect(effectsOf('track.verb').single.fx.patch, grain);

      controller.undoScope.undo();
      expect(effectsOf('track.bass'), hasLength(1));
      expect(effectsOf('track.verb'), isEmpty);
    });
  });

  testWidgets('a mouse wheel scrolls the line sideways', (tester) async {
    setBass(
      Track(
        effects: [effect(FxKind.phaser), effect(FxKind.sweep)],
        instrument: InstrumentDevice.synth(const SineSynth()),
      ),
    );
    await pump(tester, size: const Size(700, 900));
    final before = tester.getRect(card('phaser')).left;
    final pointer = TestPointer(1, PointerDeviceKind.mouse)
      ..hover(tester.getRect(section(DeviceSection.midi)).center);
    await tester.sendEventToBinding(pointer.scroll(const Offset(200, 0)));
    await tester.pumpAndSettle();
    expect(tester.getRect(card('phaser')).left, lessThan(before));
  });
}
