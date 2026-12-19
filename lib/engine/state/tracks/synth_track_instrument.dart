import '../../bridge/materialised_synth.dart';
import '../../bridge/midi_transport.dart';
import 'track_instrument.dart';

/// A built-in synth that plays into its track's channel.
class SynthTrackInstrument implements TrackInstrument {
  SynthTrackInstrument(this.synth);

  final MaterialisedSynth synth;

  @override
  int get channel => synth.channel - 1;

  @override
  void connect(MidiTransport transport) => transport.connectSynth(synth);

  @override
  void disconnect(MidiTransport transport) => transport.disconnectSynth(synth);

  @override
  void noteOn(int note, {double velocity = 0.8}) =>
      synth.noteOn(note, velocity: velocity);

  @override
  void noteOff(int note) => synth.noteOff(note);

  @override
  void allNotesOff() => synth.allNotesOff();

  @override
  void dispose() => synth.dispose();
}
