import 'patch_display_state.dart';
import 'patch_plot_subplot.dart';

/// One frame of a 2-D plot (`~plot`): every subplot's axes and values
/// (issue #571).
class PatchPlotFrame extends PatchDisplayState {
  PatchPlotFrame({
    required this.points,
    required this.frameNumber,
    required this.subplots,
  });

  /// A plot with nothing in it — what a body draws before its first read.
  static final PatchPlotFrame empty = PatchPlotFrame(
    points: 0,
    frameNumber: 0,
    subplots: const [],
  );

  /// How many values each subplot has.
  final int points;

  /// Counts the frames published, from 1: it goes up with every change of
  /// data or settings.
  final int frameNumber;

  /// The subplots, in inlet order.
  final List<PatchPlotSubplot> subplots;

  /// The same frame number is the same frame.
  @override
  bool showsSameAs(PatchDisplayState other) =>
      other is PatchPlotFrame && other.frameNumber == frameNumber;

  @override
  String toString() =>
      'PatchPlotFrame(subplots: ${subplots.length}, points: $points, '
      'frameNumber: $frameNumber)';
}
