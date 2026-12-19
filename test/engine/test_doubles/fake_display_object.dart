import 'dart:math' as math;
import 'dart:typed_data';

import 'package:phi/domain/patcher/display/patch_display_state.dart';
import 'package:phi/domain/patcher/display/patch_grid_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_meter_reading.dart';
import 'package:phi/domain/patcher/display/patch_plot_axis.dart';
import 'package:phi/domain/patcher/display/patch_plot_frame.dart';
import 'package:phi/domain/patcher/display/patch_plot_subplot.dart';
import 'package:phi/domain/patcher/display/patch_scope_trace.dart';
import 'package:phi/domain/patcher/display/patch_signal_number_reading.dart';
import 'package:phi/domain/patcher/display/patch_spectrum_frame.dart';
import 'package:phi/domain/patcher/display/patch_waveform_mode.dart';
import 'package:phi/domain/patcher/display/patch_waveform_view.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';
import 'package:phi/engine/bridge/patcher_node_snapshot.dart';
import 'package:yse/yse.dart';

/// A `~buffer` as a `~waveform` finds it by name in the fake: its id and its
/// length. The fake's buffers hold silence.
typedef FakeBuffer = ({int id, double lengthMs});

/// The fake's model of one **display object** (`~meter`, `~levelmeter`,
/// `~gridmeter`, `~number`, `~scope`, `~spectroscope`, `~plot`,
/// `~waveform`), for `FakePatcherGateway`'s typed display reads (issue #571).
///
/// The fake renders no audio, so what a signal would make a display show is
/// the test's to set: assign [state] and the next read answers it. What the
/// engine changes **without** audio is modelled, and pinned to libYSE by the
/// shared contract (`display_read_contract.dart`): every object's state
/// before its first frame, a `~number`'s `set` / `mode` / `allow` and the
/// number it outputs, a `~gridmeter`'s `mute` / `muteall` / `solo` / mute
/// list, and a `~waveform`'s display and selection inlets and its `mouse`
/// gestures in select mode, and a `~plot`'s values (a number or a list on a
/// subplot's inlet) and its `definedomain` / `definerange` /
/// `definexorigin` / `defineyorigin` / `definefilter` messages, with the
/// engine's `atodb` conversion (issue #643). The engine takes a `~plot`'s
/// messages on its next audio block; the fake has no blocks, so here they
/// show at once. A meter's numbers do nothing.
class FakeDisplayObject {
  FakeDisplayObject(this.type, String args, this._findBuffer) {
    reshape(args);
  }

  /// The display types this models.
  static const Set<String> types = {
    Obj.dMeter,
    Obj.dLevelmeter,
    Obj.dGridmeter,
    Obj.dNumber,
    Obj.dScope,
    Obj.dSpectroscope,
    Obj.dPlot,
    Obj.dWaveform,
  };

  final String type;

  final FakeBuffer? Function(String name) _findBuffer;

  /// What the next read answers. A test may assign it to stand in for what a
  /// signal would have made the object show.
  late PatchDisplayState state;

  /// The engine's pins for a display object made with [args]: signal inlets
  /// in, control (and, for `~number`, signal) outlets out.
  static PatcherNodeSnapshot topologyFor(String type, String args) {
    final first = _ints(args).firstOrNull;
    PatcherNodeSnapshot pins(
      List<PatchPortKind> ins,
      List<PatchPortKind> outs,
    ) => PatcherNodeSnapshot(
      inputs: ins.length,
      outputs: outs.length,
      inputKinds: ins,
      outputKinds: outs,
    );
    const audio = PatchPortKind.audio;
    const control = PatchPortKind.control;
    return switch (type) {
      Obj.dGridmeter => pins(
        [for (var i = 0; i < _clampCount(first, 1, 64); i++) audio],
        [control],
      ),
      Obj.dNumber => pins([audio, control], [audio, control]),
      Obj.dScope || Obj.dSpectroscope => pins([audio, audio], []),
      Obj.dPlot => pins([
        for (
          var i = 0;
          i < _clampCount(_ints(args).elementAtOrNull(1), 1, 16);
          i++
        )
          audio,
      ], []),
      Obj.dWaveform => pins(List.filled(5, control), List.filled(6, control)),
      _ => pins([audio], [control]),
    };
  }

  static int _clampCount(int? n, int min, int max) =>
      n == null ? min : n.clamp(min, max);

  static List<int> _ints(String args) => [
    for (final t in args.trim().split(RegExp(r'\s+')))
      if (num.tryParse(t) case final n?) n.truncate(),
  ];

  static List<String> _tokens(String list) =>
      list.trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

  // ─── creation ───────────────────────────────────────────────────────

  /// Rebuild the object for [args], as a `setParams` does: back to what it
  /// shows before its first frame.
  void reshape(String args) {
    final numbers = _ints(args);
    switch (type) {
      case Obj.dMeter:
        state = PatchMeterReading.silentMeter;
      case Obj.dLevelmeter:
        state = PatchMeterReading.silentLevelMeter;
      case Obj.dGridmeter:
        final cells = _clampCount(numbers.firstOrNull, 1, 64);
        state = PatchGridMeterReading(
          levels: Float32List(cells),
          muted: List.filled(cells, false),
        );
      case Obj.dNumber:
        // `ramp interval mode allow`.
        _allow = (numbers.elementAtOrNull(3) ?? 3).clamp(1, 3);
        _monitoring = (numbers.elementAtOrNull(2) ?? 2) == 2;
        _output = 0;
        _publishNumber();
      case Obj.dScope:
        state = PatchScopeTrace.empty;
      case Obj.dSpectroscope:
        state = PatchSpectrumFrame.empty;
      case Obj.dPlot:
        // `numpoints numplots ...`; every subplot published once.
        _points = _clampCount(numbers.firstOrNull, 1, _plotCapacity);
        final plots = _clampCount(numbers.elementAtOrNull(1), 1, 16);
        _plotValues = [for (var i = 0; i < plots; i++) Float32List(_points)];
        _domains = List.filled(plots, _defaultDomain);
        _ranges = List.filled(plots, _defaultRange);
        _xOrigins = List.filled(plots, 0);
        _yOrigins = List.filled(plots, 0);
        _atodb = List.filled(plots, false);
        _frameNumber = plots;
        _publishPlot();
      case Obj.dWaveform:
        // `name chanoffset setmode ...`.
        final words = _tokens(args);
        int? word(int i) =>
            i < words.length ? num.tryParse(words[i])?.truncate() : null;
        _channel = math.max(1, word(1) ?? 1);
        _mode =
            PatchWaveformMode.values[(word(2) ?? 1).clamp(
              0,
              PatchWaveformMode.values.length - 1,
            )];
        _displayStart = 0;
        _displayLength = 0;
        _selectionStart = 0;
        _selectionEnd = 0;
        _changeNumber = 1;
        _bufferName = null;
        if (words.isNotEmpty && num.tryParse(words.first) == null) {
          _bind(words.first);
        }
        _publishWaveform();
    }
  }

  // ─── input ──────────────────────────────────────────────────────────

  /// A number on [inlet].
  void receiveFloat(int inlet, double value) {
    switch (type) {
      case Obj.dPlot when inlet < _plotValues.length && !value.isNaN:
        _setPlotValues(inlet, [value]);
      case Obj.dNumber when inlet == 0:
        _output = value;
        _publishNumber();
      case Obj.dWaveform:
        switch (inlet) {
          case 0:
            _displayStart = math.max(0, value);
          case 1:
            _displayLength = value;
          case 2:
            _selectionStart = _clampToBuffer(value);
          case 3:
            _selectionEnd = _clampToBuffer(value);
          default:
            return;
        }
        _changeNumber++;
        _publishWaveform();
    }
  }

  /// A list or message on [inlet].
  void receiveList(int inlet, String list) {
    final tokens = _tokens(list);
    if (type == Obj.dPlot) {
      if (inlet < _plotValues.length && tokens.isNotEmpty) {
        _plotMessage(inlet, tokens);
      }
      return;
    }
    if (inlet != 0 || tokens.isEmpty) return;
    switch (type) {
      case Obj.dNumber:
        _numberMessage(tokens);
      case Obj.dGridmeter:
        _gridMessage(tokens);
      case Obj.dWaveform:
        _waveformMessage(tokens);
      case Obj.dMeter || Obj.dLevelmeter when tokens.first == 'clear':
        final m = state as PatchMeterReading;
        state = PatchMeterReading(
          level: m.level,
          heldPeak: m.level,
          clip: false,
        );
    }
  }

  // ─── ~number ────────────────────────────────────────────────────────

  int _allow = 3;
  bool _monitoring = true;
  double _output = 0;

  void _numberMessage(List<String> tokens) {
    final n = tokens.length > 1 ? num.tryParse(tokens[1]) : null;
    switch (tokens.first) {
      case 'set' when n != null:
        _output = n.toDouble();
      case 'mode' when n != null && (n == 1 || n == 2):
        _monitoring = n == 2;
      case 'allow' when n != null && n >= 1 && n <= 3:
        _allow = n.toInt();
      default:
        final bare = num.tryParse(tokens.first);
        if (bare == null) return;
        _output = bare.toDouble();
    }
    _publishNumber();
  }

  void _publishNumber() {
    final canOutput = _allow & 1 != 0;
    final canMonitor = _allow & 2 != 0;
    // A mode the allow excludes gives way to the one it leaves.
    if (_monitoring && !canMonitor) _monitoring = false;
    if (!_monitoring && !canOutput) _monitoring = true;
    state = PatchSignalNumberReading(
      value: _monitoring ? 0 : _output,
      monitoring: _monitoring,
      canOutput: canOutput,
      canMonitor: canMonitor,
    );
  }

  // ─── ~gridmeter ─────────────────────────────────────────────────────

  void _gridMessage(List<String> tokens) {
    final grid = state as PatchGridMeterReading;
    final muted = [...grid.muted];
    final args = [for (final t in tokens.skip(1)) num.tryParse(t)];
    switch (tokens.first) {
      case 'mute':
        if (args.length < 2 || args[0] == null || args[1] == null) return;
        final cell = args[0]!.toInt() - 1;
        if (cell < 0 || cell >= muted.length) return;
        muted[cell] = args[1] != 0;
      case 'muteall':
        if (args.isEmpty || args[0] == null) return;
        muted.fillRange(0, muted.length, args[0] != 0);
      case 'solo':
        if (args.isEmpty || args[0] == null) return;
        final cell = args[0]!.toInt() - 1;
        for (var i = 0; i < muted.length; i++) {
          muted[i] = cell >= 0 && i != cell;
        }
      default:
        // A list of mute states from cell 1.
        final states = [for (final t in tokens) num.tryParse(t)];
        if (states.any((s) => s == null)) return;
        for (var i = 0; i < states.length && i < muted.length; i++) {
          muted[i] = states[i] != 0;
        }
    }
    state = PatchGridMeterReading(levels: grid.levels, muted: muted);
  }

  // ─── ~plot ──────────────────────────────────────────────────────────

  /// The values a subplot keeps, of which the first [_points] are shown.
  static const int _plotCapacity = 4096;
  static const _defaultDomain = PatchPlotAxis(start: 0, end: 1, log: false);
  static const _defaultRange = PatchPlotAxis(start: -1, end: 1, log: false);

  int _points = 0;
  int _frameNumber = 0;

  /// Each subplot's values as they came: the filter applies to what is
  /// published, as in the engine.
  List<Float32List> _plotValues = [];
  List<PatchPlotAxis> _domains = [];
  List<PatchPlotAxis> _ranges = [];
  List<double> _xOrigins = [];
  List<double> _yOrigins = [];
  List<bool> _atodb = [];

  /// libYSE's `AmpToDb`: `20 * log10(|amp|)`, [PatchPlotSubplot.silenceDb]
  /// for 0 and nothing below it.
  static double _ampToDb(double amp) {
    final a = amp.abs();
    if (!(a > 0)) return PatchPlotSubplot.silenceDb;
    final db = 20 * math.log(a) / math.ln10;
    return math.max(db, PatchPlotSubplot.silenceDb);
  }

  void _setPlotValues(int plot, List<double> numbers) {
    final n = math.min(numbers.length, _plotCapacity);
    if (n == 0) return;
    final live = _plotValues[plot];
    final grown = live.length < n ? (Float32List(n)..setAll(0, live)) : live;
    for (var i = 0; i < n; i++) {
      grown[i] = numbers[i].isNaN ? 0 : numbers[i];
    }
    _plotValues[plot] = grown;
    _publishPlot();
  }

  /// A message on subplot [plot]'s inlet, read the way `dPlot` reads it: a
  /// list of numbers sets the values from the first on; a `define…` with a
  /// missing or malformed number leaves that number as it was, and an unknown
  /// filter or word does nothing.
  void _plotMessage(int plot, List<String> tokens) {
    if (num.tryParse(tokens.first) != null) {
      _setPlotValues(plot, [
        for (final t in tokens)
          if (num.tryParse(t) case final n?) n.toDouble(),
      ]);
      return;
    }
    double? number(int i) =>
        i < tokens.length ? num.tryParse(tokens[i])?.toDouble() : null;
    PatchPlotAxis axis(PatchPlotAxis was) => PatchPlotAxis(
      start: number(1) ?? was.start,
      end: number(2) ?? was.end,
      log: tokens.length > 3 && (tokens[3] == 'log' || tokens[3] == '1'),
    );
    switch (tokens.first) {
      case 'definedomain':
        _domains[plot] = axis(_domains[plot]);
      case 'definerange':
        _ranges[plot] = axis(_ranges[plot]);
      case 'definexorigin' when number(1) != null:
        _xOrigins[plot] = number(1)!;
      case 'defineyorigin' when number(1) != null:
        _yOrigins[plot] = number(1)!;
      case 'definefilter'
          when tokens.length > 1 &&
              (tokens[1] == 'none' || tokens[1] == 'atodb'):
        _atodb[plot] = tokens[1] == 'atodb';
      default:
        return;
    }
    _publishPlot();
  }

  void _publishPlot() {
    state = PatchPlotFrame(
      points: _points,
      frameNumber: _frameNumber++,
      subplots: [
        for (var p = 0; p < _plotValues.length; p++)
          PatchPlotSubplot(
            domain: _domains[p],
            range: _ranges[p],
            xOrigin: _xOrigins[p],
            yOrigin: _yOrigins[p],
            decibels: _atodb[p],
            values: Float32List.fromList([
              for (var i = 0; i < _points; i++)
                switch (i < _plotValues[p].length ? _plotValues[p][i] : 0.0) {
                  final v when _atodb[p] => _ampToDb(v),
                  final v => v,
                },
            ]),
          ),
      ],
    );
  }

  // ─── ~waveform ──────────────────────────────────────────────────────

  /// The name of the buffer shown, looked up on every use, so a `~buffer`
  /// made after the view still shows in it.
  String? _bufferName;
  FakeBuffer? get _buffer =>
      _bufferName == null ? null : _findBuffer(_bufferName!);
  int _channel = 1;
  PatchWaveformMode _mode = PatchWaveformMode.select;
  int _changeNumber = 1;
  double _displayStart = 0;
  double _displayLength = 0;
  double _selectionStart = 0;
  double _selectionEnd = 0;
  double _anchor = 0;

  void _bind(String name) {
    _bufferName = name;
    if (_buffer != null) _changeNumber++;
  }

  double _clampToBuffer(double ms) {
    final length = _buffer?.lengthMs ?? 0;
    return length > 0 ? ms.clamp(0, length) : math.max(0, ms);
  }

  void _waveformMessage(List<String> tokens) {
    final args = [for (final t in tokens.skip(1)) num.tryParse(t)];
    switch (tokens.first) {
      case 'set' || 'name' when tokens.length > 1:
        _bind(tokens[1]);
      case 'mouse' when args.length >= 3 && !args.contains(null):
        _mouse(args[0]!.toDouble(), args[2]!.toInt());
      default:
        return;
    }
    _changeNumber++;
    _publishWaveform();
  }

  /// A mouse event at [x] (0–1 across the display) in select mode: a press
  /// starts a selection where it lands, a drag runs it to the mouse.
  void _mouse(double x, int pressState) {
    if (_mode != PatchWaveformMode.select) return;
    final view = state as PatchWaveformView;
    final at = _clampToBuffer(view.displayStart + x * view.shownLengthMs);
    if (pressState == 1) {
      _anchor = at;
      _selectionStart = at;
      _selectionEnd = at;
    } else if (pressState == 2) {
      _selectionStart = math.min(_anchor, at);
      _selectionEnd = math.max(_anchor, at);
    }
  }

  void _publishWaveform() {
    final buffer = _buffer;
    final columns = buffer == null || buffer.lengthMs <= 0
        ? 0
        : PatchWaveformView.columns;
    state = PatchWaveformView(
      changeNumber: _changeNumber,
      bufferId: buffer?.id ?? 0,
      bufferVersion: 0,
      bufferWrites: 0,
      bufferLengthMs: buffer?.lengthMs ?? 0,
      channel: _channel,
      displayStart: _displayStart,
      displayLength: _displayLength,
      selectionStart: _selectionStart,
      selectionEnd: _selectionEnd,
      lineMs: -1,
      mode: _mode,
      verticalZoom: 1,
      verticalOffset: 0,
      // Silence: every column's minimum and maximum is 0.
      minima: Float32List(columns),
      maxima: Float32List(columns),
    );
  }
}
