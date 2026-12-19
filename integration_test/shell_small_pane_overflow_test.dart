import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/channel_strip/channel_strip.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/shell_layout/drop_edge.dart';
import 'package:phi/domain/shell_layout/layout_node.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/layout/shell_layout_controller.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/midi/clip_transport_row.dart';
import 'package:phi/surfaces/midi/midi_header_strip.dart';
import 'package:phi/surfaces/midi/midi_viewport.dart';
import 'package:phi/surfaces/mix/mix_surface.dart';
import 'package:phi/surfaces/tracks/devices/device_card.dart';
import 'package:phi/surfaces/tracks/master_column.dart';
import 'package:phi/surfaces/tracks/track_column.dart';
import 'package:phi/surfaces/tracks/track_column_header.dart';
import 'package:phi/surfaces/tracks/tracks_browser_area.dart';
import 'package:phi/surfaces/tracks/tracks_header.dart';
import 'package:phi/surfaces/tracks/tracks_surface.dart';

import '../test/domain/project/test_doubles/fake_app_settings_store.dart';
import '../test/domain/project/test_doubles/fake_journal_store.dart';
import '../test/domain/project/test_doubles/fake_project_directory_picker.dart';
import '../test/domain/project/test_doubles/fake_project_store.dart';
import '../test/engine/test_doubles/fake_midi_gateway.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';

/// End-to-end proof that a surface docked into a **small pane** degrades
/// gracefully instead of asserting a `RenderFlex overflowed` (issue #287).
///
/// The #251 dock-move test sidesteps this by sizing its view to 1920x1200 so
/// every pane stays large; that was a workaround, not a fix. These drive the
/// real [PhiApp] (real fonts, real layout, over fakes) at modest window sizes —
/// where a split leaves each pane genuinely small — and assert the two surfaces
/// the issue named come through without overflow: the Mix channel strip shrinks
/// its fader in a short pane, and the MIDI header scrolls in a narrow one.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Finder railFor(SurfaceId id) =>
      find.byWidgetPredicate((w) => w is RailButton && w.label == id.label);

  testWidgets('Mix strips shrink to fit a short pane without overflowing', (
    tester,
  ) async {
    final engine = PhiEngine(
      FakeYseGateway(),
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final layout = ShellLayoutController();
    addTearDown(layout.dispose);

    // A modest, short window: after a column split each pane is only ~half the
    // (already short) height — shorter than a channel strip's natural height,
    // which is exactly what bites at modest window sizes.
    tester.view.physicalSize = const Size(1280, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      PhiApp(engine: engine, session: session, layoutController: layout),
    );
    await tester.pumpAndSettle();

    // Summon MIDI, then dock it below Mix so Mix keeps only the top half.
    await tester.tap(railFor(SurfaceId.midi));
    await tester.pumpAndSettle();
    layout.split('p1', SurfaceId.midi.name, DropEdge.bottom);
    await tester.pumpAndSettle();

    // Both surfaces render, stacked, in half-height panes…
    expect(layout.layout.paneCount, 2);
    expect(find.byType(MixSurface), findsOneWidget);
    expect(find.byType(MidiViewport), findsOneWidget);

    // The Mix strip degraded by shrinking its fader below the full design
    // height (160) — the concrete evidence the pane was too short for it.
    final faderHeight = tester
        .getSize(find.byKey(ChannelStrip.faderHitAreaKey).first)
        .height;
    expect(faderHeight, lessThan(160));
    expect(faderHeight, greaterThan(0));

    // …and nothing asserted a RenderFlex overflow rendering the short panes.
    expect(tester.takeException(), isNull);

    session.dispose();
    await engine.dispose();
  });

  testWidgets('the MIDI header scrolls in a narrow pane without overflowing', (
    tester,
  ) async {
    final engine = PhiEngine(
      FakeYseGateway(),
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final layout = ShellLayoutController();
    addTearDown(layout.dispose);

    // A tall but modestly-wide window: after a row split each pane is only
    // ~half-width, narrower than the MIDI header's content.
    tester.view.physicalSize = const Size(1360, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      PhiApp(engine: engine, session: session, layoutController: layout),
    );
    await tester.pumpAndSettle();

    // Summon MIDI, then dock it beside Mix so MIDI gets a half-width pane.
    await tester.tap(railFor(SurfaceId.midi));
    await tester.pumpAndSettle();
    layout.split('p1', SurfaceId.midi.name, DropEdge.right);
    await tester.pumpAndSettle();

    expect(layout.layout.paneCount, 2);
    expect(find.byType(MixSurface), findsOneWidget);
    expect(find.byType(MidiViewport), findsOneWidget);

    // The header degraded to a horizontal scroll view — its content is wider
    // than the narrow pane, so it scrolls rather than asserting an overflow.
    final headerScroll = tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(MidiHeaderStrip),
        matching: find.byType(Scrollable),
      ),
    );
    expect(headerScroll.position.maxScrollExtent, greaterThan(0));

    expect(tester.takeException(), isNull);

    session.dispose();
    await engine.dispose();
  });

  testWidgets(
    'the MIDI transport row scrolls in a very narrow pane without overflowing '
    '(issue #299)',
    (tester) async {
      final engine = PhiEngine(
        FakeYseGateway(),
        midiGateway: FakeMidiGateway(),
        telemetryInterval: const Duration(milliseconds: 20),
      );
      final session = SessionState();
      final layout = ShellLayoutController();
      addTearDown(layout.dispose);

      // A wide window (so the toolbar/status bar and the sibling Mix pane stay
      // comfortable), then MIDI is docked into a *very* narrow slice — narrower
      // than #287's half-width repro, which is why #287 didn't flag this row.
      tester.view.physicalSize = const Size(1360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        PhiApp(engine: engine, session: session, layoutController: layout),
      );
      await tester.pumpAndSettle();

      // Summon MIDI, split it off to the right of Mix, then squeeze its slice
      // down to ~1/3 of the centre (~400px) — below the row's ~475px intrinsic
      // width, where the old fixed Row asserted a RenderFlex overflow.
      await tester.tap(railFor(SurfaceId.midi));
      await tester.pumpAndSettle();
      layout.split('p1', SurfaceId.midi.name, DropEdge.right);
      await tester.pumpAndSettle();
      final splitId = (layout.layout.root as LayoutSplit).id;
      layout.resize(splitId, const [0.66, 0.34]);
      await tester.pumpAndSettle();

      expect(layout.layout.paneCount, 2);
      expect(find.byType(MidiViewport), findsOneWidget);

      // The narrow pane is genuinely below the row's intrinsic width…
      expect(tester.getSize(find.byType(MidiViewport)).width, lessThan(475));

      // …and the transport row degraded to a horizontal scroll rather than
      // asserting. Scope through the row's outer SingleChildScrollView — its
      // length TextFields carry their own inner Scrollables, so matching
      // Scrollable directly under the row would be ambiguous.
      final rowScroll = find.descendant(
        of: find.byType(ClipTransportRow),
        matching: find.byType(SingleChildScrollView),
      );
      final transportScroll = tester.state<ScrollableState>(
        find.descendant(of: rowScroll, matching: find.byType(Scrollable)).first,
      );
      expect(transportScroll.position.maxScrollExtent, greaterThan(0));

      // The transport controls are still present — reachable by scrolling.
      expect(find.byKey(ClipTransportRow.loopKey), findsOneWidget);

      expect(tester.takeException(), isNull);

      session.dispose();
      await engine.dispose();
    },
  );

  testWidgets('Tracks fits a short and a narrow pane, with its areas open '
      '(issue #688)', (tester) async {
    final engine = PhiEngine(
      FakeYseGateway(),
      midiGateway: FakeMidiGateway(),
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final settings = AppSettingsController(FakeAppSettingsStore());
    final project = ProjectController(
      session: session,
      settings: settings,
      storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
      journalStoreFactory: (_) => FakeJournalStore(),
      seedRegistry: seedDefaultProject,
      autosaveIntervalOverride: const Duration(hours: 1),
    );
    final layout = ShellLayoutController();
    addTearDown(layout.dispose);
    tester.view.physicalSize = const Size(1280, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      PhiApp(
        engine: engine,
        session: session,
        projectController: project,
        directoryPicker: FakeProjectDirectoryPicker(),
        autoStartProject: true,
        layoutController: layout,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(railFor(SurfaceId.tracks));
    await tester.pumpAndSettle();
    for (final what in ['group', 'return', 'return']) {
      await tester.tap(find.byKey(TracksHeader.addKey));
      await tester.pumpAndSettle();
      await tester.tap(find.text('add $what'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(TracksBrowserArea.toggleKey));
    // Selecting a track opens the detail area, with its device line.
    await tester.tap(
      find.descendant(
        of: find.byKey(TrackColumn.keyFor(EntityAddress.parse('track.lead'))),
        matching: find.byKey(TrackColumnHeader.backgroundKey),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(DeviceCard.keyFor('sine')), findsOneWidget);

    // Half the window's height.
    final pane = layout.layout.panes.single.id;
    layout.split(pane, SurfaceId.tracks.name, DropEdge.bottom);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(TracksSurface)).height, lessThan(320));
    expect(find.byType(MasterColumn), findsOneWidget);
    expect(tester.takeException(), isNull);

    // As small as a pane gets, in both directions.
    final split = (layout.layout.root as LayoutSplit).id;
    layout.resize(split, const [0.9, 0.1]);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    layout.split(pane, SurfaceId.tracks.name, DropEdge.right);
    await tester.pumpAndSettle();
    layout.resize((layout.layout.root as LayoutSplit).id, const [0.9, 0.1]);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(TracksSurface)).width, lessThan(400));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await engine.dispose();
    project.dispose();
    settings.dispose();
    session.dispose();
  });
}
