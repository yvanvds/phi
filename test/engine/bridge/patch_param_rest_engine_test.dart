import 'package:flutter_test/flutter_test.dart';
import 'package:phi/engine/bridge/patch_creation_args.dart';
import 'package:phi/engine/bridge/patch_object_descriptor.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:yse/yse.dart';

/// Which parameters take the rest of the argument line (issue #633), read off
/// the **real** engine catalogue.
///
/// The engine's metadata carries no flag for it (yvanvds/yse-soundengine#1372),
/// so the bridge reads the documented wording (`PatchParamRest`). This pins the
/// result for every type, so a reworded doc that the rules read differently
/// fails here instead of refusing (or admitting) arguments in the object box —
/// and checks the engine really does take the words the box now lets through.
void main() {
  late RealPatcherGateway gateway;
  late Map<String, PatchObjectDescriptor> byType;
  var engineUp = false;

  setUpAll(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    engineUp = true;
  });

  tearDownAll(() {
    if (engineUp) System.instance.close();
  });

  setUp(() {
    gateway = RealPatcherGateway();
    byType = {for (final d in gateway.objectTypes()) d.type: d};
  });

  tearDown(() => gateway.disposeAll());

  // Every type whose last documented parameter stands for several words:
  // read from the engine's docs, checked by hand against each one.
  const rest = {
    '.append', '.array.every', '.array.expr', '.array.filter', //
    '.array.flatten', '.array.foreach', '.array.indexmap', '.array.map',
    '.array.reduce', '.array.routepass', '.array.some', '.array.tuplewise',
    '.bondo', '.bucket', '.capture', '.change', '.combine', '.cycle',
    '.dict.pack', '.dict.route', '.dict.unpack', '.expr', '.filterdesign',
    '.filterdetail', '.function', '.funnel', '.if', '.join', '.l', '.led',
    '.loadmess', '.m', '.match', '.matrix', '.matrixctrl', '.pack', '.pak',
    '.past', '.prepend', '.print', '.radiogroup', '.regexp', '.route',
    '.routepass', '.router', '.sel', '.spray', '.sprintf', '.sxformat',
    '.tab', '.table', '.text', '.textbutton', '.textedit', '.translate',
    '.trigger', '.umenu', '.unjoin', '.unpack', '.value', '.vexpr', '.zl',
    'patcher', '~adc', '~allpass', '~average', '~biquad', '~buffer',
    '~capture', '~cascade', '~click', '~comb', '~comp', '~dac', '~delay',
    '~deltaclip', '~ezadc', '~ezdac', '~fffb', '~filtercoeff',
    '~filtergraph', '~gate', '~gridmeter', '~limi', '~lores', '~loudness',
    '~matrix', '~multiband', '~onepole', '~peaklim', '~phaseshift',
    '~pitchshift', '~rampsmooth', '~reson', '~retune', '~sah', '~sash',
    '~selector', '~sig', '~slide', '~snowfall', '~stash', '~stepcounter',
    '~stepfun', '~stretch', '~stutter', '~svf', '~tapout', '~teeth',
    '~thresh', '~what', '~zplane',
  };

  test('exactly these types take the rest of the line', () {
    final found = {
      for (final d in byType.values)
        if (d.params.isNotEmpty && d.params.last.takesRest) d.type,
    };
    expect(found.difference(rest), isEmpty, reason: 'newly read as rest');
    expect(rest.difference(found), isEmpty, reason: 'no longer read as rest');
  });

  test('only ever the last parameter', () {
    for (final d in byType.values) {
      for (var i = 0; i < d.params.length - 1; i++) {
        expect(d.params[i].takesRest, isFalse, reason: d.type);
      }
    }
  });

  test('the issue\'s three are typable, and build what they say', () {
    final inst = gateway.createInstance();
    int make(String type, String typed) {
      final checked = PatchCreationArgs.check(byType[type]!, typed);
      expect(checked.problem, isNull, reason: '$type $typed');
      return gateway.createObject(inst, type, args: checked.args);
    }

    expect(gateway.inspect(inst, make('.pack', '0 0 0')).inputs, 3);
    expect(gateway.inspect(inst, make('.unpack', '0. sym')).outputs, 2);
    final prepend = make('.prepend', 'note 60');
    final stored = gateway
        .enumerate(inst)
        .objects
        .firstWhere((o) => o.handleId == prepend);
    expect(stored.args, 'note 60');
  });

  test('every rest type takes surplus words without refusing', () {
    // Its documented default (or one word) and three more: the box lets them
    // all through, so the engine must build the object from them.
    final inst = gateway.createInstance();
    for (final type in rest) {
      final d = byType[type]!;
      final first = d.params.last.defaultValue.trim();
      final typed = [
        for (var i = 0; i < d.params.length - 1; i++)
          d.params[i].defaultValue.isEmpty ? 'a' : d.params[i].defaultValue,
        first.isEmpty ? '1' : first,
        '2 3 4',
      ].join(' ');
      final checked = PatchCreationArgs.check(d, typed);
      expect(checked.problem, isNull, reason: '$type $typed');
      expect(
        () => gateway.createObject(inst, type, args: checked.args),
        returnsNormally,
        reason: '$type ${checked.args}',
      );
    }
  });

  test('a fixed-arity type still refuses a surplus word', () {
    expect(
      PatchCreationArgs.check(byType['~sine']!, '440 999').problem,
      '~sine takes at most 1 argument',
    );
    expect(
      PatchCreationArgs.check(byType['.metro']!, '100 200 300').problem,
      isNotNull,
    );
  });
}
