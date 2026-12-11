import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../../domain/patcher/playlist_clip.dart';
import '../../../domain/patcher/playlist_move_drag.dart';
import '../../../domain/patcher/playlist_select_drag.dart';
import '../../../domain/patcher/playlist_state.dart';
import '../../tokens/phi_colors.dart';
import '../../tokens/phi_radii.dart';
import '../../tokens/phi_type.dart';
import '../../tokens/phi_voices.dart';

/// The `~playlist` object drawn as **only itself**: its clips, one row each
/// (issue #637).
///
/// A row is a grip on the left, to drag the clip to another place, and the
/// clip's file across the rest of its width: the clip's name and length, its
/// selection shaded in the voice colour when it plays only part of the file,
/// and, on the row that plays, the playhead where the clip is in its file.
/// The rows start at clip [first]; a list longer than the panel shows a
/// scroll mark on the right.
///
/// [selecting] and [moving] draw a gesture under way: a selection being
/// dragged across a clip, or a clip being dragged to the place [moving] is
/// over. [dropAt] marks where sound files dragged over the list would go in
/// (issue #654).
///
/// Visual-only: the pointer belongs to the caller, which maps it through
/// [indexAt], [onGrip] and [fractionAt]. The layout is fixed, so those are
/// static.
class PatchPlaylist extends StatelessWidget {
  const PatchPlaylist({
    required this.state,
    required this.voice,
    this.first = 0,
    this.selecting,
    this.moving,
    this.dropAt,
    super.key,
  });

  /// What the object holds and plays.
  final PlaylistState state;

  /// Voice index in `[1, 6]`; selections and the playing row take its colour.
  final int voice;

  /// The index (from 0) of the clip in the top row.
  final int first;

  /// A selection being dragged, drawn in place of its clip's own.
  final PlaylistSelectDrag? selecting;

  /// A clip being moved: the row it leaves is dimmed and the place it would
  /// land on is outlined.
  final PlaylistMoveDrag? moving;

  /// The place (from 1) dropped files would go in at, drawn as a line across
  /// the top of the clip there; one past the last clip draws it under the
  /// last row. Null when nothing is being dragged over the list.
  final int? dropAt;

  /// The height of a row.
  static const double rowHeight = 20;

  /// The width of the grip at the left of every row.
  static const double gripWidth = 12;

  /// The border around the panel, which the rows sit inside.
  static const double inset = 1;

  /// What an empty list says.
  static const String emptyText = 'no clips';

  /// Key on the row of clip [clip] (from 1), so a test can find one.
  static Key rowKey(int clip) => Key('PatchPlaylist.row.$clip');

  /// Key on the line [dropAt] draws.
  static const Key dropKey = Key('PatchPlaylist.drop');

  /// The thickness of the line [dropAt] draws.
  static const double dropLine = 2;

  /// How many whole rows a panel [height] tall shows.
  static int visibleRows(double height) =>
      math.max(0, ((height - 2 * inset) / rowHeight).floor());

  /// The index (from 0) of the clip whose row is at [dy], with clip [first]
  /// in the top row. It may lie past either end of the list.
  static int indexAt(double dy, int first) =>
      first + ((dy - inset) / rowHeight).floor();

  /// Whether [dx] is on a row's grip.
  static bool onGrip(double dx) => dx < inset + gripWidth;

  /// [dx] as a fraction of a clip's file, on a panel [width] wide, held to
  /// 0–1.
  static double fractionAt(double dx, double width) {
    final span = width - 2 * inset - gripWidth;
    if (span <= 0) return 0;
    return ((dx - inset - gripWidth) / span).clamp(0.0, 1.0);
  }

  /// The point in a panel [width] wide that is [at] of the way across the file
  /// of the clip at [index] (from 0), with clip [first] in the top row.
  static Offset clipPoint(
    int index,
    double width, {
    double at = 0.5,
    int first = 0,
  }) => Offset(
    inset + gripWidth + at * (width - 2 * inset - gripWidth),
    inset + (index - first + 0.5) * rowHeight,
  );

  /// The centre of the grip of the clip at [index] (from 0), with clip
  /// [first] in the top row.
  static Offset gripPoint(int index, {int first = 0}) =>
      Offset(inset + gripWidth / 2, inset + (index - first + 0.5) * rowHeight);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: PhiColors.bg1,
        border: Border.all(color: PhiColors.line1),
        borderRadius: PhiRadii.all2,
      ),
      child: ClipRRect(
        borderRadius: PhiRadii.all2,
        child: Padding(
          padding: const EdgeInsets.all(inset),
          child: LayoutBuilder(
            builder: (context, constraints) => _rows(constraints.biggest),
          ),
        ),
      ),
    );
  }

  Widget _rows(Size size) {
    if (state.clips.isEmpty) {
      return Stack(
        children: [
          Center(
            child: Text(
              emptyText,
              style: PhiType.monoS().copyWith(color: PhiColors.fg3),
              maxLines: 1,
              overflow: TextOverflow.clip,
            ),
          ),
          if (dropAt != null) _dropLine(size),
        ],
      );
    }
    final shown = math.max(1, (size.height / rowHeight).ceil());
    final last = math.min(state.count, first + shown);
    final overflows = state.count > visibleRows(size.height + 2 * inset);
    return Stack(
      children: [
        for (var i = first; i < last; i++)
          Positioned(
            key: rowKey(i + 1),
            left: 0,
            right: 0,
            top: (i - first) * rowHeight,
            height: rowHeight,
            child: _row(i),
          ),
        if (overflows) _scrollMark(size),
        if (dropAt != null) _dropLine(size),
      ],
    );
  }

  /// The line across the top of the row at place [dropAt], kept inside the
  /// panel when that row is scrolled out of it.
  Widget _dropLine(Size size) {
    final y = ((dropAt! - 1 - first) * rowHeight - dropLine / 2)
        .clamp(0.0, math.max(0.0, size.height - dropLine))
        .toDouble();
    return Positioned(
      key: dropKey,
      left: 0,
      right: 0,
      top: y,
      height: dropLine,
      child: ColoredBox(color: PhiVoices.color(voice)),
    );
  }

  Widget _row(int index) {
    final number = index + 1;
    final clip = state.clips[index];
    final color = PhiVoices.color(voice);
    final plays = state.playing == number;
    final move = moving;
    final leaving = move != null && move.clip == number && move.moves;
    final target = move != null && move.moves && move.place == number;
    final select = selecting?.clip == number ? selecting : null;
    final (low, high) = select != null
        ? (select.low, select.high)
        : clip.isWhole
        ? (null, null)
        : (clip.start, clip.end);

    return Opacity(
      opacity: leaving ? 0.4 : 1,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: target
              ? Border.all(color: color)
              : const Border(bottom: BorderSide(color: PhiColors.line1)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: gripWidth,
              child: CustomPaint(
                painter: _GripPainter(color: plays ? color : PhiColors.fg3),
              ),
            ),
            Expanded(
              child: CustomPaint(
                painter: _ClipPainter(
                  low: low,
                  high: high,
                  playhead: plays ? state.where : null,
                  paused: state.paused,
                  color: color,
                  glow: PhiVoices.glow(voice),
                ),
                child: _labels(clip, plays),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _labels(PlaylistClip clip, bool plays) {
    final style = PhiType.monoS();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              clip.name,
              style: style.copyWith(
                color: plays ? PhiColors.fg0 : PhiColors.fg1,
              ),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            _duration(clip.lengthMs),
            style: style.copyWith(color: PhiColors.fg2),
            maxLines: 1,
            softWrap: false,
          ),
        ],
      ),
    );
  }

  Widget _scrollMark(Size size) {
    final rows = visibleRows(size.height + 2 * inset);
    final share = rows / state.count;
    final top = first / state.count * size.height;
    return Positioned(
      right: 0,
      top: top,
      width: 2,
      height: math.max(4, share * size.height),
      child: const ColoredBox(color: PhiColors.fg2),
    );
  }

  /// A length as seconds with a tenth, or minutes and seconds from a minute.
  static String _duration(double ms) {
    if (!ms.isFinite || ms < 0) return '';
    final seconds = ms / 1000;
    if (seconds < 60) return '${seconds.toStringAsFixed(1)} s';
    final whole = seconds.round();
    final s = (whole % 60).toString().padLeft(2, '0');
    return '${whole ~/ 60}:$s';
  }
}

/// Two columns of dots: a row's grip, in the voice colour while it plays.
class _GripPainter extends CustomPainter {
  const _GripPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final mid = size.height / 2;
    for (final dx in [-2.0, 2.0]) {
      for (final dy in [-4.0, 0.0, 4.0]) {
        canvas.drawCircle(Offset(size.width / 2 + dx, mid + dy), 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(_GripPainter old) => old.color != color;
}

/// A clip's file across the row: its selection and its playhead.
class _ClipPainter extends CustomPainter {
  const _ClipPainter({
    required this.low,
    required this.high,
    required this.playhead,
    required this.paused,
    required this.color,
    required this.glow,
  });

  /// The selection's ends as fractions of the file; null for the whole file.
  final double? low;
  final double? high;

  /// Where the playhead is, as a fraction of the file; null on a row that does
  /// not play.
  final double? playhead;
  final bool paused;
  final Color color;
  final Color glow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final from = low;
    final to = high;
    if (from != null && to != null) {
      final rect = Rect.fromLTRB(
        from * size.width,
        0,
        math.max(from * size.width + 1, to * size.width),
        size.height,
      );
      canvas.drawRect(rect, Paint()..color = glow);
      final edge = Paint()
        ..color = color
        ..strokeWidth = 1;
      canvas
        ..drawLine(rect.topLeft, rect.bottomLeft, edge)
        ..drawLine(rect.topRight, rect.bottomRight, edge);
    }
    final at = playhead;
    if (at != null) {
      final x = at * size.width;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, size.height),
        Paint()
          ..color = paused ? PhiColors.fg2 : PhiColors.fg0
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(_ClipPainter old) =>
      old.low != low ||
      old.high != high ||
      old.playhead != playhead ||
      old.paused != paused ||
      old.color != color ||
      old.glow != glow;
}
