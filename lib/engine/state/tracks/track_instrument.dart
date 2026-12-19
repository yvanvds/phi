import '../../bridge/midi_transport.dart';

/// What a track's notes go to: its own synth, or hardware on the MIDI output
/// (design `docs/design/tracks.md` §3).
///
/// Each track has its own, and a track's transport connects to nothing else, so
/// tracks never hear each other's notes and need no channel table.
abstract interface class TrackInstrument {
  /// The channel to put on the notes of a connected transport, `0..15` as in
  /// `TransportNote`.
  int get channel;

  /// Lets [transport] play this instrument.
  void connect(MidiTransport transport);

  /// Ends [connect]. Call it before the instrument goes away.
  void disconnect(MidiTransport transport);

  /// Plays [note] (`0..127`) now, outside any transport. [velocity] is `0..1`.
  void noteOn(int note, {double velocity = 0.8});

  void noteOff(int note);

  /// Releases the sounding notes. An external instrument releases only those
  /// from [noteOn]: other tracks may share its channel, and a transport ends its
  /// own notes when it stops.
  void allNotesOff();

  /// Silences and frees it. Only `TrackInstruments` calls this.
  void dispose();
}
