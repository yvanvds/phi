import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/app.dart';
import 'package:phi/design/widgets/patcher/patch_cable_painter.dart';
import 'package:phi/design/widgets/patcher/patch_canvas_constants.dart';
import 'package:phi/design/widgets/patcher/patch_grid_painter.dart';
import 'package:phi/design/widgets/patcher/patch_scope_screen.dart';
import 'package:phi/domain/patcher/patch_node.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/engine.dart';
import 'package:phi/shell/left_rail/rail_button.dart';
import 'package:phi/shell/left_rail/surface_id.dart';
import 'package:phi/surfaces/patcher/patcher_canvas.dart';
import 'package:phi/surfaces/patcher/patcher_node_view.dart';
import 'package:yse/yse.dart';

import '../test/design/test_support/frame_work.dart';
import '../test/engine/test_doubles/fake_yse_gateway.dart';
import '../test/engine/test_support/wall_clock_wait.dart';

/// A display that moves in the real [PhiApp], on the real patcher engine and the real
/// renderer (issue #755): it is drawn without the canvas around it, and the canvas
/// still looks right when it is panned and zoomed. The dots of the grid are read off
/// the pixels.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('patcher: a moving scope draws only itself, and the grid follows '
      'a pan and a zoom', (tester) async {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    addTearDown(System.instance.close);

    final gateway = RealPatcherGateway();
    final engine = PhiEngine(
      FakeYseGateway(),
      patcherGateway: gateway,
      telemetryInterval: const Duration(milliseconds: 20),
    );
    final session = SessionState();
    final picture = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: picture,
        child: PhiApp(engine: engine, session: session),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is RailButton && w.label == SurfaceId.patcher.label,
      ),
    );
    await tester.pumpAndSettle();

    final patcher = engine.patcher;
    PatchNode add(String type, Offset at, String args) => patcher.addObject(
      desc: patcher.objectTypes().firstWhere((d) => d.type == type),
      position: at,
      args: args,
    );
    final cycle = add(Obj.dCycle, const Offset(24, 24), '1000');
    add(Obj.dDac, const Offset(24, 200), '');
    final scope = add(Obj.dScope, const Offset(24, 72), '4 64');
    final wired = patcher.connect(
      PatchPortId(nodeId: cycle.id, side: PatchPortSide.output, index: 0),
      PatchPortId(nodeId: scope.id, side: PatchPortSide.input, index: 0),
    );
    expect(wired, isTrue);
    await tester.pumpAndSettle();

    PatchScopeScreen screen() =>
        tester.widget<PatchScopeScreen>(find.byType(PatchScopeScreen));

    // ─── the signal reaches the scope, and only the scope is drawn ────────
    gateway.mountAsSource(patcher.instanceId);
    void render(int blocks) {
      for (var i = 0; i < blocks; i++) {
        System.instance
          ..update()
          ..renderOffline(4);
      }
    }

    await waitUntilAsync(
      () => gateway.isSourceReady(patcher.instanceId),
      step: () async {
        System.instance
          ..renderOffline(1)
          ..update();
        await tester.pump(const Duration(milliseconds: 1));
      },
      pause: Duration.zero,
    );
    expect(gateway.isSourceReady(patcher.instanceId), isTrue);
    render(50);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pumpAndSettle();

    final before = screen().trace.traceNumber;
    final work = await FrameWork.during(() async {
      render(20);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
    });
    expect(screen().trace.traceNumber, greaterThan(before));
    expect(work.builtTypes, contains(PatchScopeScreen));
    expect(work.painterTypes, isNot(contains(PatchGridPainter)));
    expect(work.painterTypes, isNot(contains(PatchCablePainter)));
    expect(work.builtTypes, isNot(contains(PatcherNodeView)));

    // ─── the grid, as the renderer draws it ───────────────────────────────
    final canvas = tester.getRect(find.byType(PatcherCanvas));
    final ratio = tester.view.devicePixelRatio;

    /// How much brighter the dots in view are than the canvas halfway between them, in
    /// the right half of the canvas, where no object is.
    Future<({double least, int dots})> grid() async {
      await tester.pumpAndSettle();
      final boundary =
          picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final (width, pixels) = (await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: ratio);
        final data = await image.toByteData();
        final width = image.width;
        image.dispose();
        return (width, data!);
      }))!;
      final view = patcher.transform.value;
      final at = Rect.fromLTRB(
        canvas.center.dx,
        canvas.top,
        canvas.right,
        canvas.bottom,
      ).deflate(12);

      const cell = PatchCanvasConstants.gridCell;
      var dots = 0;
      var least = double.infinity;
      for (var y = 0.0; y < PatchCanvasConstants.canvasSize; y += cell) {
        for (var x = 0.0; x < PatchCanvasConstants.canvasSize; x += cell) {
          Offset onScreen(Offset scene) =>
              canvas.topLeft + MatrixUtils.transformPoint(view, scene);
          final dot = onScreen(Offset(x, y));
          final beside = onScreen(Offset(x + cell / 2, y + cell / 2));
          if (!at.contains(dot) || !at.contains(beside)) continue;
          dots++;
          final light =
              _light(pixels, width, dot * ratio) -
              _light(pixels, width, beside * ratio);
          if (light < least) least = light;
        }
      }
      return (least: least, dots: dots);
    }

    final atRest = await grid();
    expect(atRest.dots, greaterThan(100));
    expect(atRest.least, greaterThan(0.5));

    // A pan with the middle button, by a part of a cell.
    final pan = await tester.startGesture(
      canvas.center,
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await pan.moveBy(const Offset(-7, -5));
    await pan.up();
    expect(patcher.transform.value.getTranslation().x, -7);
    final panned = await grid();
    expect(panned.least, greaterThan(0.5));

    // In with the wheel, and then further out than at first.
    final wheel = TestPointer(9, PointerDeviceKind.mouse)
      ..hover(canvas.bottomRight - const Offset(60, 60));
    double zoom() => patcher.transform.value.entry(0, 0);
    Future<void> notch(double dy, {required bool Function() until}) async {
      for (var i = 0; i < 20 && !until(); i++) {
        await tester.sendEventToBinding(wheel.scroll(Offset(0, dy)));
        await tester.pump();
      }
      expect(until(), isTrue);
    }

    await notch(-100, until: () => zoom() > 1.8);
    final near = await grid();
    expect(near.dots, inExclusiveRange(20, atRest.dots ~/ 2));
    expect(near.least, greaterThan(0.5));

    await notch(100, until: () => zoom() < 0.8);
    final far = await grid();
    expect(far.dots, greaterThan(atRest.dots));
    expect(far.least, greaterThan(0.5));

    // The scope is a layer of its own now: it moved along with the zoom.
    final node = tester.getRect(find.byType(PatchScopeScreen));
    expect(
      node.topLeft,
      offsetMoreOrLessEquals(
        canvas.topLeft +
            MatrixUtils.transformPoint(
              patcher.transform.value,
              const Offset(24, 72),
            ),
        epsilon: 0.01,
      ),
    );

    session.dispose();
    await engine.dispose();
  });
}

/// The mean of the colour channels in the 3 x 3 pixels around [at].
double _light(ByteData pixels, int width, Offset at) {
  var sum = 0;
  for (var dy = -1; dy <= 1; dy++) {
    for (var dx = -1; dx <= 1; dx++) {
      final i = ((at.dy.floor() + dy) * width + at.dx.floor() + dx) * 4;
      for (var c = 0; c < 3; c++) {
        sum += pixels.getUint8(i + c);
      }
    }
  }
  return sum / 27;
}
