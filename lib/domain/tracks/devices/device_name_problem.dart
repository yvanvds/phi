/// Why `DeviceNames.check` refused a device name. [message] is for the user.
enum DeviceNameProblem {
  /// Not a valid registry name.
  invalid('Use lowercase letters, digits and underscores.'),

  /// A `phi` verb or property of a track, such as `play` or `volume`.
  reserved('Live code already uses this name for the track itself.'),

  /// Another device on the track has it.
  taken('Another device on this track has this name.'),

  /// A track in this group has it.
  childTrack('A track in this group has this name.');

  const DeviceNameProblem(this.message);

  final String message;
}
