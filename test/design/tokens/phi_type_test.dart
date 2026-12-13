import 'dart:async';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phi/design/tokens/phi_type.dart';
import 'package:phi/design/widgets/patcher/patch_note_metrics.dart';
import 'package:phi/design/widgets/patcher/patch_object_box_metrics.dart';

/// The type tokens name **bundled** families (#657).
///
/// They used to resolve through `google_fonts`, whose every style lookup
/// started a fire-and-forget font load. In a plain `test()` there is no binding
/// to load an asset with, so each lookup failed and printed — about 8,500
/// times in one run of the engine tests, which measure patch nodes through
/// these styles. A style is now a plain [TextStyle] naming a family the app
/// ships, so a lookup has no side effect to fail.
void main() {
  final styles = <String, TextStyle Function()>{
    'displayXl': PhiType.displayXl,
    'displayL': PhiType.displayL,
    'displayM': PhiType.displayM,
    'h1': PhiType.h1,
    'h2': PhiType.h2,
    'h3': PhiType.h3,
    'body': PhiType.body,
    'small': PhiType.small,
    'caption': PhiType.caption,
    'mono': PhiType.mono,
    'monoL': PhiType.monoL,
    'monoS': PhiType.monoS,
    'readout': PhiType.readout,
  };

  test('looking up and measuring a style, with no binding, prints nothing '
      'and leaves no error behind', () async {
    final printed = <String>[];
    final errors = <Object>[];

    await runZonedGuarded(
      () async {
        for (final style in styles.values) {
          final painter = TextPainter(
            text: TextSpan(text: 'osc~ 440', style: style()),
            textDirection: TextDirection.ltr,
          )..layout();
          painter.dispose();
        }
        // The two measurements the patcher controller stores on its nodes.
        PatchObjectBoxMetrics.sizeFor(text: 'sine 440', inputs: 2, outputs: 1);
        PatchNoteMetrics.span('# heading\nbody');
        // Let anything a lookup kicked off run to completion.
        await Future<void>.delayed(const Duration(milliseconds: 50));
      },
      (error, _) => errors.add(error),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );

    expect(printed, isEmpty);
    expect(errors, isEmpty);
  });

  test('every style names one of the three design-system families', () {
    for (final MapEntry(:key, :value) in styles.entries) {
      expect(
        value().fontFamily,
        isIn(const [
          PhiType.glitchFamily,
          PhiType.sansFamily,
          PhiType.monoFamily,
        ]),
        reason: key,
      );
    }
  });

  test('pubspec.yaml bundles each family, with files that exist', () {
    final declared = _declaredFonts(File('pubspec.yaml').readAsStringSync());

    for (final family in const [
      PhiType.glitchFamily,
      PhiType.sansFamily,
      PhiType.monoFamily,
    ]) {
      expect(declared[family], isNotEmpty, reason: '$family is not declared');
      for (final asset in declared[family]!) {
        expect(File(asset).existsSync(), isTrue, reason: asset);
      }
    }
    // Every weight the tokens use, and the w600/w700 call sites ask for via
    // `copyWith`, is a real face rather than a synthesised one.
    expect(declared[PhiType.monoFamily], hasLength(4));
    expect(declared[PhiType.sansFamily], hasLength(4));
  });
}

/// The `flutter: fonts:` section of [pubspec], as family → asset paths.
Map<String, List<String>> _declaredFonts(String pubspec) {
  final fonts = <String, List<String>>{};
  String? family;
  for (final line in pubspec.split('\n')) {
    final familyMatch = RegExp(r'^\s*- family:\s*(.+?)\s*$').firstMatch(line);
    if (familyMatch != null) {
      family = familyMatch.group(1);
      fonts[family!] = [];
      continue;
    }
    final assetMatch = RegExp(r'^\s*- asset:\s*(.+?)\s*$').firstMatch(line);
    if (assetMatch != null && family != null) {
      fonts[family]!.add(assetMatch.group(1)!);
    }
  }
  return fonts;
}
