import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/app.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/app_settings/app_settings_controller.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/lifecycle/project_controller.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/project/registry_seed.dart';
import 'package:phi/domain/project/store/registry_codecs.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track_seed.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/engine/state/node_type_registry.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:phi/engine/state/tracks/track_player.dart';
import 'package:phi/shell/layout/shell_layout_controller.dart';

import '../../domain/project/test_doubles/fake_app_settings_store.dart';
import '../../domain/project/test_doubles/fake_journal_store.dart';
import '../../domain/project/test_doubles/fake_project_directory_picker.dart';
import '../../domain/project/test_doubles/fake_project_store.dart';
import '../../domain/tracks/track_fixtures.dart';
import '../../engine/test_doubles/fake_midi_gateway.dart';
import '../../engine/test_doubles/fake_synth_gateway.dart';
import 'moving_patcher_gateway.dart';
import 'moving_yse_gateway.dart';

/// The whole app on fakes, with a playing clip on every track, to count the frames it
/// draws (issue #747). Time only goes by in [run], so a count does not depend on how
/// fast the machine is.
class PlayingApp {
  PlayingApp._(this._tester, this._bars);

  /// Shows the app with the Tracks surface in front of the Mix surface, on a 120 Hz
  /// screen of 2880×1800 at scale 1.6. Starts a clip of each of these [bars] on a
  /// track of its own.
  static Future<PlayingApp> start(
    WidgetTester tester, {
    required List<int> bars,
  }) async {
    final app = PlayingApp._(tester, bars);
    await app._start();
    return app;
  }

  final WidgetTester _tester;
  final List<int> _bars;
  final ShellLayoutController layout = ShellLayoutController();
  final MovingYseGateway _yse = MovingYseGateway();
  final FakeMidiGateway _midi = FakeMidiGateway();
  final MovingPatcherGateway _patcher = MovingPatcherGateway();
  final SessionState _session = SessionState();
  final AppSettingsController _settings = AppSettingsController(
    FakeAppSettingsStore(),
  );

  late final PhiEngine _engine = PhiEngine(
    _yse,
    midiGateway: _midi,
    synthGateway: FakeSynthGateway(),
    patcherGateway: _patcher,
  );
  late final ProjectController _project = ProjectController(
    session: _session,
    settings: _settings,
    storeFactory: (_) => FakeProjectStore(codecs: defaultEntityCodecs()),
    journalStoreFactory: (_) => FakeJournalStore(),
    seedRegistry: _seed,
    autosaveIntervalOverride: const Duration(days: 1),
  );

  static const Duration _vsync = Duration(microseconds: 8333);

  EntityAddress track(int index) => addr('track.t$index');

  TrackPlayer player(int index) => _engine.tracks.players.at(track(index))!;

  PatcherController get patcher => _engine.patcher;

  /// Shows a patch with an object of each of these [types], next to each other.
  Future<void> showPatch(List<String> types) async {
    layout.summon('patcher');
    await run(const Duration(seconds: 1));
    for (final (i, type) in types.indexed) {
      patcher.addNode(
        desc:
            NodeTypeRegistry.instance.find(type) ??
            NodeDescriptor(
              type: type,
              defaultArgs: '',
              inputs: const [],
              outputs: const [],
            ),
        position: Offset(20 + 220.0 * (i % 4), 20 + 160.0 * (i ~/ 4)),
      );
    }
    await run(const Duration(seconds: 1));
  }

  void _seed(ProjectRegistry registry) {
    seedDefaultProject(registry);
    registry.remove(leadTrackAddress);
    for (final (i, bars) in _bars.indexed) {
      final clip = addr('clip.c$i');
      registry
        ..createEntity(
          clip,
          payload: ClipDocument(
            source: MidiClip(
              notes: const [
                MidiNote(pitch: 60, start: 0, duration: 1, velocity: 0.8),
              ],
              bars: bars,
            ),
          ).toJson(),
        )
        ..createEntity(track(i), payload: leadTrack(clip: clip));
    }
  }

  Future<void> _start() async {
    _tester.view.physicalSize = const Size(2880, 1800);
    _tester.view.devicePixelRatio = 1.6;
    addTearDown(_tester.view.reset);
    await _tester.pumpWidget(
      PhiApp(
        engine: _engine,
        session: _session,
        projectController: _project,
        directoryPicker: FakeProjectDirectoryPicker(
          newLocationPath: '/projects/frames.phi',
        ),
        layoutController: layout,
        autoStartProject: true,
      ),
    );
    await _tester.pumpAndSettle();
    layout.summon('tracks');
    await _tester.pumpAndSettle();
    final slots = [
      for (var i = 0; i < _bars.length; i++) SlotLocation(track(i), 's1'),
    ];
    expect(_engine.tracks.players.launch(slots), isEmpty);
    await run(const Duration(seconds: 1));
    for (var i = 0; i < _bars.length; i++) {
      expect(player(i).playing, isNotNull);
    }
  }

  /// Lets [time] go by at 120 BPM. With [silent], the meters, the displays of a patch and
  /// the CPU load stay where they are. Returns how many frames were drawn.
  ///
  /// [onPainted] is called in each frame, before its semantics are updated.
  Future<int> run(
    Duration time, {
    bool silent = false,
    VoidCallback? onPainted,
  }) async {
    var frames = 0;
    for (var at = Duration.zero; at < time; at += _vsync) {
      final seconds = _vsync.inMicroseconds / 1e6;
      if (!silent) {
        _yse.seconds += seconds;
        _patcher.seconds += seconds;
      }
      for (final clock in _patcher.publishedClocks) {
        clock.beatPosition += seconds * 2;
      }
      await _tester.binding.delayed(_vsync);
      if (!_tester.binding.hasScheduledFrame) continue;
      frames++;
      if (onPainted != null) {
        await _tester.pump(null, EnginePhase.paint);
        onPainted();
        // The frame above took the scheduled one, and [pump] draws no other.
        _tester.binding.scheduleFrame();
      }
      await _tester.pump();
    }
    return frames;
  }

  /// Call it at the end of the test: what plays has a timer.
  Future<void> dispose() async {
    await _tester.pumpWidget(const SizedBox());
    await _engine.dispose();
    await _midi.dispose();
    await _yse.dispose();
    layout.dispose();
    _project.dispose();
    _settings.dispose();
    _session.dispose();
  }
}
