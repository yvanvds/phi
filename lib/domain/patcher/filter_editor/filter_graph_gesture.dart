import 'dart:math' as math;

import 'filter_band.dart';
import 'filter_graph_edit.dart';
import 'filter_graph_view.dart';

/// One pointer on a `~filtergraph` plot: which edits each move sends
/// (issue #485). Positions are in the plot's own pixels ([FilterGraphView]).
///
/// - A press on a band's handle takes that band ([selected]); a press
///   anywhere else takes nothing and the drag sends nothing.
/// - A **plain** drag moves the handle, holding the point it was grabbed by
///   under the pointer: across sets the frequency and, for a band that reads
///   its gain, up and down sets the gain. The Q stays.
/// - An **alt**-drag sets the Q instead: up raises it, an octave every
///   [qPixelsPerOctave] pixels, down lowers it. Frequency and gain stay.
///
/// Every value is kept within the plot and snapped by the view.
class FilterGraphGesture {
  /// A gesture over [view] on [bands].
  FilterGraphGesture({required this._view, required List<FilterBand> bands})
    : _bands = [...bands];

  /// How many pixels an alt-drag travels to double or halve the Q.
  static const double qPixelsPerOctave = 30;

  /// How much one wheel notch over a handle multiplies or divides the Q by.
  static const double wheelStep = 1.189207115002721; // 2^(1/4)

  final FilterGraphView _view;
  final List<FilterBand> _bands;

  int? _band;
  bool _alt = false;
  double _grabX = 0;
  double _grabY = 0;
  double _startY = 0;
  FilterGraphEdit? _last;

  /// The band the gesture holds, or null.
  int? get selected => _band;

  /// The pointer went down at ([px], [py]); [alt] is whether Alt was held.
  /// Answers the band taken, or null for none.
  int? down(double px, double py, {bool alt = false}) {
    _band = _view.hit(_bands, px, py);
    _alt = alt;
    _last = null;
    final band = _band;
    if (band == null) return null;
    final (hx, hy) = _view.handleOf(_bands[band]);
    _grabX = px - hx;
    _grabY = py - hy;
    _startY = py;
    final b = _bands[band];
    _last = FilterGraphEdit(
      band: band,
      frequency: b.frequency,
      gain: b.gain,
      q: b.q,
    );
    return band;
  }

  /// The pointer moved to ([px], [py]). Answers the edit to send, or null when
  /// nothing changed.
  FilterGraphEdit? moveTo(double px, double py) {
    final index = _band;
    if (index == null) return null;
    final band = _bands[index];
    final FilterGraphEdit edit;
    if (_alt) {
      final octaves = (_startY - py) / qPixelsPerOctave;
      edit = FilterGraphEdit(
        band: index,
        frequency: band.frequency,
        gain: band.gain,
        q: FilterGraphView.clampQ(band.q * math.pow(2, octaves)),
      );
    } else {
      edit = FilterGraphEdit(
        band: index,
        frequency: _view.hzAt(px - _grabX),
        gain: band.readsGain
            ? FilterGraphView.fromDb(_view.dbAt(py - _grabY))
            : band.gain,
        q: band.q,
      );
    }
    if (edit == _last) return null;
    _last = edit;
    return edit;
  }

  /// The pointer lifted.
  void up() => _band = null;

  /// The edit one wheel notch over band [index] of [bands] makes: scrolling up
  /// ([dy] below 0) raises its Q by [wheelStep], down lowers it. Null when
  /// [dy] is 0 or the Q would not change.
  static FilterGraphEdit? wheel(List<FilterBand> bands, int index, double dy) {
    if (dy == 0 || index < 0 || index >= bands.length) return null;
    final band = bands[index];
    final q = FilterGraphView.clampQ(
      dy < 0 ? band.q * wheelStep : band.q / wheelStep,
    );
    if (q == band.q) return null;
    return FilterGraphEdit(
      band: index,
      frequency: band.frequency,
      gain: band.gain,
      q: q,
    );
  }
}
