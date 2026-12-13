import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:phi/design/tokens/phi_type.dart';
import 'package:phi/design/widgets/patcher/patch_object_box_metrics.dart';

/// The design-system families are **bundled** (#657), so the running app lays
/// text out in them from its very first measurement — nothing to fetch, no
/// load to wait for.
///
/// Only a real app run can show this: `flutter test` disables asset fonts and
/// measures everything in the FlutterTest font. Here the measurement runs
/// before a single frame or an `await`, the moment a patch node's box is
/// measured when a patch opens.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  double widthOf(String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  testWidgets('an object box line is measured in JetBrains Mono at once', (
    tester,
  ) async {
    final style = PatchObjectBoxMetrics.lineStyle();
    final size = style.fontSize!;
    final tracking = style.letterSpacing!;

    // Monospaced: a run of narrow glyphs is exactly as wide as wide ones,
    // which no proportional fallback face manages.
    final narrow = widthOf('iiiiiiiiii', style);
    final wide = widthOf('mmmmmmmmmm', style);
    expect(narrow, closeTo(wide, 0.01));
    // JetBrains Mono's advance is 600/1000 em, plus the token's tracking.
    expect(wide, closeTo(10 * (0.6 * size + tracking), 0.05));
  });

  testWidgets('every family resolves to its own bundled face, not a fallback', (
    tester,
  ) async {
    const sample = 'Phi patcher ~sine 440 → dac';
    for (final family in const [
      PhiType.glitchFamily,
      PhiType.sansFamily,
      PhiType.monoFamily,
    ]) {
      final style = TextStyle(fontFamily: family, fontSize: 20);
      final missing = TextStyle(
        fontFamily: 'No Such Family (#657)',
        fontSize: 20,
      );
      expect(
        widthOf(sample, style),
        isNot(closeTo(widthOf(sample, missing), 0.5)),
        reason: '$family lays out like the fallback face',
      );
    }
  });
}
