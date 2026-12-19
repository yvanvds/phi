import 'package:flutter_test/flutter_test.dart';
import 'package:phi/domain/project/entity_address.dart';
import 'package:phi/engine/bridge/patch_clock.dart';
import 'package:phi/engine/bridge/real_patcher_gateway.dart';
import 'package:phi/engine/state/domain_clock_publisher.dart';
import 'package:yse/yse.dart';

/// Against the real engine: a patch cannot change the tempo of a clock Phi
/// publishes for a time domain, while Phi still can (issue #681). Tracks share
/// that clock, so a patch's `.transport` must not bend them.
///
/// Each case first drives a clock of the patch's own with the same messages,
/// so a message the object does not know cannot pass for one it ignored.
void main() {
  final domain = EntityAddress.parse('domain.main');
  late RealPatcherGateway gateway;
  late int patch;
  late double domainTempo;
  late DomainClockPublisher publisher;

  void render(int blocks) {
    for (var i = 0; i < blocks; i++) {
      System.instance
        ..renderOffline(1)
        ..update();
    }
  }

  setUp(() {
    System.instance
      ..requestedSampleRate = 48000
      ..initOffline();
    gateway = RealPatcherGateway();
    domainTempo = 120;
    publisher = DomainClockPublisher(
      publish: (name, tempo) => gateway.publishClock(name, tempo: tempo),
      domains: () => [domain],
      tempoOf: (_) => domainTempo,
    )..sync();
    patch = gateway.createInstance();
    render(2);
  });

  tearDown(() {
    gateway.disposeAll();
    publisher.release();
    System.instance.close();
  });

  PatchClock domainClock() => publisher.clockOf(domain)!;

  /// Makes a [type] object on the clock [name] and has it ask for 33 BPM.
  void drive(String type, String name) {
    final object = gateway.createObject(patch, type, args: name);
    render(2);
    switch (type) {
      case '.transport':
        gateway
          ..sendMessage(patch, object, 0, 'start')
          ..sendMessage(patch, object, 0, 'tempo 33');
      case '.setclock':
        gateway.sendFloat(patch, object, 0, 33);
      case '.tempo':
        gateway
          ..sendInt(patch, object, 0, 1)
          ..sendFloat(patch, object, 1, 33);
    }
    render(4);
  }

  for (final type in ['.transport', '.setclock', '.tempo']) {
    test('$type cannot change a published domain clock', () {
      final own = DomainClock('song', tempo: 120);
      addTearDown(own.dispose);
      drive(type, 'song');
      expect(own.currentTempo, 33, reason: 'the messages set a shared clock');

      drive(type, 'domain.main');
      expect(domainClock().currentTempo, 120);
    });
  }

  test('a patch cannot stop a published domain clock', () {
    final transport = gateway.createObject(
      patch,
      '.transport',
      args: 'domain.main',
    );
    gateway.sendMessage(patch, transport, 0, 'stop');
    render(4);
    final from = domainClock().beatPosition;
    render(375); // One second.
    expect(domainClock().beatPosition - from, closeTo(2, 0.02));
  });

  test('Phi still changes the tempo, after a patch tried to', () {
    drive('.transport', 'domain.main');
    domainTempo = 90;
    publisher.sync();
    render(2);
    expect(domainClock().currentTempo, 90);
  });

  test('a clock published again after a release is still Phi\'s own', () {
    publisher
      ..release()
      ..sync();
    render(2);
    drive('.transport', 'domain.main');
    expect(domainClock().currentTempo, 120);
  });
}
