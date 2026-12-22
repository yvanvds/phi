import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/patcher/patch_node_id.dart';
import 'package:phi/domain/patcher/patch_payload.dart';
import 'package:phi/domain/patcher/patch_port.dart';
import 'package:phi/domain/patcher/patch_port_id.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/state/patch_library_controller.dart';
import 'package:phi/engine/state/patch_reconciler.dart';
import 'package:phi/engine/state/patcher_controller.dart';
import 'package:yse/yse.dart';

/// The undo history of a patch survives a rename or move (issue #738), against
/// the real engine: every step is read back from the native graph.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  EntityAddress at(String text) => EntityAddress.parse(text);

  late RealPatcherGateway gateway;
  late ProjectRegistry registry;
  late PatchReconciler reconciler;
  late PatchLibraryController library;

  setUp(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    gateway = RealPatcherGateway();
    registry = ProjectRegistry();
    for (final address in ['patch.kit.tone', 'patch.other']) {
      registry.createEntity(at(address), payload: PatchPayload.empty);
    }
    registry.createGroup(at('patch.band'));
    reconciler = PatchReconciler(
      gateway: gateway,
      resolveBus: (_) => null,
      onNotice: (_) {},
    )..sync(registry);
    library = PatchLibraryController(
      registry: registry,
      patches: reconciler,
      gateway: gateway,
      busOptions: () => const [],
    );
  });

  tearDown(() {
    library.dispose();
    reconciler.teardown();
    gateway.disposeAll();
    System.instance.close();
  });

  PatchNodeId make(PatcherController editor, String type, String args) =>
      editor.createObject(
        desc: editor.objectTypes().firstWhere((d) => d.type == type),
        position: Offset.zero,
        args: args,
      )!;

  final moves = <String, (String, void Function())>{
    'renaming it': (
      'patch.kit.hum',
      () => library.rename(at('patch.kit.tone'), 'hum'),
    ),
    'moving it': (
      'patch.band.tone',
      () => library.regroup(at('patch.kit.tone'), at('patch.band')),
    ),
    'renaming its group': (
      'patch.rig.tone',
      () => library.rename(at('patch.kit'), 'rig'),
    ),
    'moving its group': (
      'patch.band.kit.tone',
      () => library.regroup(at('patch.kit'), at('patch.band')),
    ),
  };

  for (final open in [true, false]) {
    for (final MapEntry(key: name, value: (now, move)) in moves.entries) {
      test('$name keeps the undo and redo of '
          '${open ? 'the open patch' : 'a patch that is not open'}', () async {
        final editor = library.editorFor(at('patch.kit.tone'))!;
        library.open(at(open ? 'patch.kit.tone' : 'patch.other'));

        /// The live patch at its new address, as the engine has it.
        (List<String>, int) native() {
          final graph = gateway.enumerate(reconciler.instanceIdOf(at(now))!);
          return (
            [for (final o in graph.objects) '${o.type} ${o.args}'.trim()]
              ..sort(),
            graph.connections.length,
          );
        }

        final sine = make(editor, Obj.dSine, '440');
        final dac = make(editor, Obj.dDac, '');
        editor
          ..connectViaGesture(
            PatchPortId(nodeId: sine, side: PatchPortSide.output, index: 0),
            PatchPortId(nodeId: dac, side: PatchPortSide.input, index: 0),
          )
          ..applyParams(sine, '660')
          ..selectNodes({sine})
          ..deleteSelection()
          ..undo(); // The delete is left to redo.

        move();
        await pumpEventQueue();

        expect(library.editorFor(at(now)), same(editor));
        expect(library.openAddress, at(open ? now : 'patch.other'));
        const wired = ([Obj.dDac, '${Obj.dSine} 660'], 1);
        void expectNative((List<String>, int) expected) {
          expect(native().$1, expected.$1);
          expect(native().$2, expected.$2);
        }

        expectNative(wired);
        editor.redo();
        expectNative(([Obj.dDac], 0));
        editor.undo();
        expectNative(wired);
        editor.undo();
        expectNative(([Obj.dDac, '${Obj.dSine} 440'], 1));
        editor.undo();
        expectNative(([Obj.dDac, '${Obj.dSine} 440'], 0));
        editor
          ..undo()
          ..undo();
        expectNative((const [], 0));
        expect(editor.undoScope.canUndo, isFalse);
        for (var i = 0; i < 4; i++) {
          editor.redo();
        }
        expectNative(wired);
      });
    }
  }
}
