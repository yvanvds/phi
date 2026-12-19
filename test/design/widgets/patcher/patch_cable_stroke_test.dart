import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/tokens/phi_colors.dart';
import 'package:phi/design/tokens/phi_voices.dart';
import 'package:phi/design/widgets/patcher/patch_cable_painter.dart';
import 'package:phi/domain/patcher/patch_cable.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/patcher/patch_port_kind.dart';

/// What a cable of each kind looks like on the canvas, read off the pixels: a
/// ~tapin's link must not be taken for audio (issue #666).
void main() {
  const size = 200;
  const source = PatchPortId(
    nodeId: PatchNodeId(1),
    side: PatchPortSide.output,
    index: 0,
  );
  const target = PatchPortId(
    nodeId: PatchNodeId(2),
    side: PatchPortSide.input,
    index: 0,
  );

  /// The pixels of one straight vertical cable of [kind], down x = 100.
  Future<ByteData> paint(PatchPortKind kind) async {
    final recorder = ui.PictureRecorder();
    PatchCablePainter(
      cables: [PatchCable(source: source, target: target, kind: kind)],
      portPositions: {
        source: const Offset(100, 10),
        target: const Offset(100, 190),
      },
      cableVoiceForSource: {source: 1},
      version: 0,
    ).paint(Canvas(recorder), const Size.square(200));
    final image = await recorder.endRecording().toImage(size, size);
    final data = await image.toByteData();
    image.dispose();
    return data!;
  }

  int alpha(ByteData d, int x, int y) => d.getUint8((y * size + x) * 4 + 3);

  /// How many separate strong lines row [y] crosses.
  int lines(ByteData d, int y) {
    var count = 0;
    for (var x = 1; x < size; x++) {
      if (alpha(d, x, y) >= 150 && alpha(d, x - 1, y) < 150) count++;
    }
    return count;
  }

  testWidgets('audio is one line, a message dashes, a link is two', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final audio = await paint(PatchPortKind.audio);
      final control = await paint(PatchPortKind.control);
      final link = await paint(PatchPortKind.link);
      final rows = [for (var y = 60; y < 140; y++) y];
      expect(rows.map((y) => lines(audio, y)), everyElement(1));
      expect(rows.map((y) => lines(control, y)), containsAll([0, 1]));
      expect(rows.map((y) => lines(link, y)), everyElement(2));
    });
  });

  testWidgets('a link is neutral, whatever voice its source has', (
    tester,
  ) async {
    await tester.runAsync(() async {
      Future<Color> strongest(PatchPortKind kind) async {
        final d = await paint(kind);
        var best = 0;
        for (var x = 1; x < size; x++) {
          if (alpha(d, x, 100) > alpha(d, best, 100)) best = x;
        }
        final at = (100 * size + best) * 4;
        final a = d.getUint8(at + 3);
        // Premultiplied bytes back to the colour itself.
        int c(int i) => (d.getUint8(at + i) * 255 / a).round();
        return Color.fromARGB(255, c(0), c(1), c(2));
      }

      double off(Color a, Color b) =>
          (a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs();
      final link = await strongest(PatchPortKind.link);
      final audio = await strongest(PatchPortKind.audio);
      expect(off(link, PhiColors.fg1), lessThan(0.1));
      expect(off(audio, PhiVoices.color(1)), lessThan(0.1));
    });
  });
}
