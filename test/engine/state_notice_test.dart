import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/domain/project/project_registry.dart';
import 'package:phi/domain/state_machine/store/state_document.dart';
import 'package:phi/domain/state_machine/store/state_seed.dart';
import 'package:phi/engine/engine.dart';

import 'test_doubles/fake_yse_gateway.dart';

/// [PhiEngine.lastStateNotice] tells its listeners about every entry that skips
/// something, not only the first (issue #720).
void main() {
  test('a degraded state entered twice raises two notices', () async {
    final gateway = FakeYseGateway();
    final engine = PhiEngine(
      gateway,
      telemetryInterval: const Duration(milliseconds: 20),
    );
    addTearDown(() async {
      await engine.dispose();
      await gateway.dispose();
    });
    final project = ProjectRegistry();
    addTearDown(project.dispose);
    project
      ..createEntity(introStateAddress, payload: introStateDocument())
      ..createEntity(
        verseStateAddress,
        payload: StateDocument(onEnter: EntityAddress.parse('code.gone')),
      );
    engine
      ..bindProject(project)
      ..start();
    final notices = <String>[];
    engine.lastStateNotice.addListener(
      () => notices.add(engine.lastStateNotice.value!.message),
    );

    engine.stateMachine.setLive(verseStateAddress);
    await pumpEventQueue();
    expect(notices, [contains('code.gone')]);

    engine.stateMachine.setLive(introStateAddress);
    await pumpEventQueue();
    expect(notices, hasLength(1), reason: 'intro applies cleanly');

    engine.stateMachine.setLive(verseStateAddress);
    await pumpEventQueue();
    expect(notices, hasLength(2));
    expect(notices.last, notices.first);
  });
}
