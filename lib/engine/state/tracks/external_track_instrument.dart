import '../../bridge/midi_gateway.dart';
import '../../bridge/midi_transport.dart';
import 'track_instrument.dart';

/// Hardware on one channel of the MIDI output port. Makes no audio in Phi.
class ExternalTrackInstrument implements TrackInstrument {
  ExternalTrackInstrument(this._gateway, {required this.channel});

  final MidiGateway _gateway;

  /// The notes from [noteOn] that still sound.
  final Set<int> _held = {};

  @override
  final int channel;

  @override
  void connect(MidiTransport transport) => transport.connectMidiOut();

  @override
  void disconnect(MidiTransport transport) => transport.disconnectMidiOut();

  @override
  void noteOn(int note, {double velocity = 0.8}) {
    _held.add(note);
    _gateway.sendNoteOn(
      channel: channel,
      note: note,
      velocity: (velocity * 127).round().clamp(0, 127),
    );
  }

  @override
  void noteOff(int note) {
    _held.remove(note);
    _gateway.sendNoteOff(channel: channel, note: note);
  }

  @override
  void allNotesOff() => _held.toList().forEach(noteOff);

  @override
  void dispose() => allNotesOff();
}
