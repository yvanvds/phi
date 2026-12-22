/// What a slot of the armed track does with the notes that are played.
enum SlotRecording {
  /// Nothing, until its record button is pressed.
  ready,

  /// It records from the moment that it starts.
  waiting,

  recording,
}
