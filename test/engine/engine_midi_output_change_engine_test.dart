import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/midi/midi_clip.dart';
import 'package:phi/domain/midi/midi_note.dart';
import 'package:phi/domain/midi/store/clip_document.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/time_domains/time_domain.dart';
import 'package:phi/domain/tracks/devices/instrument_device.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/domain/tracks/track.dart';
import 'package:phi/domain/tracks/track_slot.dart';
import 'package:phi/engine/bridge/real_midi_gateway.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';

import 'test_doubles/offline_yse_gateway.dart';
import 'test_support/midi_loopback.dart';
import 'test_support/wall_clock_wait.dart';

/// Changing the MIDI output port under a playing track, on the real engine
/// (issue #715): what arrives on the wire of the old port.
///
/// It needs the ALSA loopback port, so it skips where there is none.
void main() {
  EntityAddress at(String dotted) => EntityAddress.parse(dotted);

  late OfflineYseGateway yse;
  late PhiEngine engine;
  late ProjectRegistry registry;
  MidiLoopback? wire;

  // Here, because waiting for another process's MIDI test can take a minute.
  setUpAll(() async {
    yse = OfflineYseGateway()..requestedSampleRate = 48000;
    engine = PhiEngine(
      yse,
      midiGateway: RealMidiGateway(),
      patcherGateway: RealPatcherGateway(busResolver: yse.busResolver()),
      telemetryInterval: const Duration(hours: 1),
    )..start();
    wire = await MidiLoopback.open();
  });

  tearDownAll(() async {
    await engine.dispose();
    registry.dispose();
    await wire?.close();
  });

  test('the held note is released, and a new port plays on', () async {
    final track = at('track.bass');
    registry = ProjectRegistry()
      ..createEntity(
        at('domain.main'),
        payload: const TimeDomain(name: 'main', tempo: 120),
      )
      ..createEntity(
        at('clip.held'),
        payload: ClipDocument(
          source: MidiClip(
            notes: [
              // Longer than the test can take, so it never ends by itself.
              const MidiNote(pitch: 60, start: 0, duration: 250, velocity: 1),
              for (var beat = 0.0; beat < 250; beat++)
                MidiNote(pitch: 72, start: beat, duration: 0.5, velocity: 1),
            ],
            bars: 64,
          ),
        ).toJson(),
      )
      ..createEntity(
        track,
        payload: Track(
          domain: at('domain.main'),
          instrument: InstrumentDevice.external(channel: 3),
          slots: [TrackSlot(id: 'held', clip: at('clip.held'))],
        ),
      );
    engine.bindProject(registry);

    final loopback = wire;
    if (loopback == null) {
      markTestSkipped('no MIDI loopback port on this machine');
      return;
    }
    final port = engine.midiOutputPorts()[loopback.outputPort];
    engine.midi.outputPortName = port;
    final capture = loopback.capture();
    addTearDown(capture.close);

    // Of the clip, on channel 3.
    bool isHeldOn(List<int> m) => m[0] == 0x92 && m[1] == 60 && m[2] > 0;
    bool isHeldOff(List<int> m) =>
        m[1] == 60 && (m[0] == 0x82 || (m[0] == 0x92 && m[2] == 0));
    bool isBeatOn(List<int> m) => m[0] == 0x92 && m[1] == 72 && m[2] > 0;

    Future<void> until(bool Function(List<int>) test) async {
      bool arrived() => capture.messages.any(test);
      await waitUntilAsync(
        arrived,
        step: () {
          yse.render(1);
          engine.tracks.players.onFrame();
        },
      );
      expect(arrived(), isTrue, reason: 'on the wire: ${capture.messages}');
    }

    expect(
      engine.tracks.players.launch([SlotLocation(track, 'held')]),
      isEmpty,
    );
    await until(isHeldOn);
    expect(capture.messages.where(isHeldOff), isEmpty);

    // To no port at all, so nothing but the change itself ends the note.
    engine.midi.outputPortName = 'no such port';
    await until(isHeldOff);
    capture.clear();

    engine.midi.outputPortName = port;
    await until(isBeatOn);
    expect(engine.tracks.players.at(track)!.playing?.id, 'held');
  });
}
