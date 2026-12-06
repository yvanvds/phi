import 'patch_display_state.dart';

/// What a signal number box (`~number`) shows (issue #571).
class PatchSignalNumberReading extends PatchDisplayState {
  const PatchSignalNumberReading({
    required this.value,
    required this.monitoring,
    required this.canOutput,
    required this.canMonitor,
  });

  /// The number shown: the monitored sample in monitor mode, the last number
  /// sent in output mode.
  final double value;

  /// `true` in monitor mode (the box shows a sample of its input signal),
  /// `false` in output mode (it shows the number it sends out).
  final bool monitoring;

  /// Whether output mode is allowed.
  final bool canOutput;

  /// Whether monitor mode is allowed.
  final bool canMonitor;

  /// Whether a press may switch the box to the other mode: both are allowed.
  bool get canSwitch => canOutput && canMonitor;

  @override
  bool showsSameAs(PatchDisplayState other) => this == other;

  @override
  bool operator ==(Object other) =>
      other is PatchSignalNumberReading &&
      other.value == value &&
      other.monitoring == monitoring &&
      other.canOutput == canOutput &&
      other.canMonitor == canMonitor;

  @override
  int get hashCode => Object.hash(value, monitoring, canOutput, canMonitor);

  @override
  String toString() =>
      'PatchSignalNumberReading(value: $value, monitoring: $monitoring, '
      'canOutput: $canOutput, canMonitor: $canMonitor)';
}
