import 'dart:typed_data';

import 'patch_display_state.dart';
import 'patch_waveform_mode.dart';

/// What a waveform display (`~waveform`) shows (issue #571): the view state
/// the object publishes — the part of its buffer shown, the selection, the
/// play line, what the mouse does — and, read from the buffer itself by the
/// bridge, the samples of that part as [columns] minimum/maximum pairs.
///
/// Every time is in milliseconds at the buffer's own sample rate.
class PatchWaveformView extends PatchDisplayState {
  PatchWaveformView({
    required this.changeNumber,
    required this.bufferId,
    required this.bufferVersion,
    required this.bufferWrites,
    required this.bufferLengthMs,
    required this.channel,
    required this.displayStart,
    required this.displayLength,
    required this.selectionStart,
    required this.selectionEnd,
    required this.lineMs,
    required this.mode,
    required this.verticalZoom,
    required this.verticalOffset,
    required this.minima,
    required this.maxima,
  }) : assert(minima.length == maxima.length);

  /// How many minimum/maximum columns the bridge reads for the part shown.
  static const int columns = 256;

  /// Counts the changes to the view, edits of the buffer included.
  final int changeNumber;

  /// The engine's id of the buffer shown, 0 for none.
  final int bufferId;

  /// How many times the buffer has changed (filled, resized, read from a
  /// file), writes in place not counted: those move [bufferWrites].
  final int bufferVersion;

  /// How many writes in place (`~record`, `~poke`, `~peek`, a stroke drawn
  /// into the view) the buffer had taken when the columns were read (issue
  /// #599).
  final int bufferWrites;

  /// The whole buffer's length; 0 without a buffer.
  final double bufferLengthMs;

  /// The channel shown, counted from 1.
  final int channel;

  /// The start of the part shown.
  final double displayStart;

  /// The length of the part shown; 0 shows the buffer to its end.
  final double displayLength;

  /// The start of the selection.
  final double selectionStart;

  /// The end of the selection.
  final double selectionEnd;

  /// Where the play-position line is, in milliseconds — converted by the
  /// bridge from whatever unit the view counts it in; negative when hidden.
  final double lineMs;

  /// Whether the play-position line is shown.
  bool get showsLine => lineMs >= 0;

  /// What a mouse gesture does.
  final PatchWaveformMode mode;

  /// The vertical magnification.
  final double verticalZoom;

  /// Where the zero line sits, from -1 (bottom) to 1 (top).
  final double verticalOffset;

  /// The smallest sample of each column of the part shown.
  final Float32List minima;

  /// The largest sample of each column of the part shown.
  final Float32List maxima;

  /// Whether a buffer is shown at all.
  bool get hasBuffer => bufferId != 0;

  /// The length of the part shown, [displayLength] resolved: to the buffer's
  /// end when it is 0 or less.
  double get shownLengthMs {
    if (displayLength > 0) return displayLength;
    final rest = bufferLengthMs - displayStart;
    return rest > 0 ? rest : 0;
  }

  /// Where [ms] falls across the part shown, 0 at its start and 1 at its end.
  double positionOf(double ms) {
    final span = shownLengthMs;
    return span <= 0 ? 0 : (ms - displayStart) / span;
  }

  /// The `y` of a `mouse` message for the point [heightPosition] down the
  /// display, 0 at the top and 1 at the bottom: 1 at the top, -1 at the
  /// bottom, whatever the zoom. The object maps it to the amplitude
  /// `(y - verticalOffset) / verticalZoom` itself, so a drawn point lands
  /// where the pointer is (issue #647).
  static double mouseY(double heightPosition) => 1 - 2 * heightPosition;

  /// Where [amplitude] is drawn across the height, 0 at the top and 1 at the
  /// bottom: the zero line at [verticalOffset], stretched by [verticalZoom].
  double heightPositionOf(double amplitude) =>
      (1 - (amplitude * verticalZoom + verticalOffset)) / 2;

  /// The same change number on the same buffer contents is the same view.
  @override
  bool showsSameAs(PatchDisplayState other) =>
      other is PatchWaveformView &&
      other.changeNumber == changeNumber &&
      other.bufferId == bufferId &&
      other.bufferVersion == bufferVersion &&
      other.bufferWrites == bufferWrites;

  @override
  String toString() =>
      'PatchWaveformView(changeNumber: $changeNumber, bufferId: $bufferId, '
      'display: $displayStart+$displayLength, '
      'selection: $selectionStart..$selectionEnd, mode: ${mode.name})';
}
