/// Something that plays on the shared MIDI output port, and has to let go of it
/// while another port is opened (issue #715).
abstract interface class MidiOutputUser {
  /// Lets go of the open port, and releases the notes held there.
  void disconnectOutput();

  /// Goes on with what plays, on the port that is open now.
  void connectOutput();
}
