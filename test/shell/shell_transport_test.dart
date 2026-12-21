import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phi/design/widgets/transport_button/transport_button.dart';
import 'package:phi/domain/session/session_state.dart';
import 'package:phi/domain/tracks/edit/slot_location.dart';
import 'package:phi/shell/shell_transport.dart';
import 'package:phi/shell/top_toolbar/top_toolbar.dart';

import '../domain/tracks/track_fixtures.dart';
import '../engine/state/tracks/track_players_rig.dart';

/// Play and Stop drive the tracks next to the old clips (issue #687).
void main() {
  late TrackPlayersRig rig;
  late SessionState session;
  late ShellTransport transport;

  setUp(() {
    rig = TrackPlayersRig()
      ..add('bass', TrackPlayersRig.track())
      ..add('lead', TrackPlayersRig.track());
    session = SessionState();
    transport = ShellTransport(
      session: session,
      players: rig.players,
      selectedSlot: () => SlotLocation(addr('track.lead'), 'b'),
    );
  });

  tearDown(() async {
    session.dispose();
    await rig.dispose();
  });

  test('play launches the selected slot, and stop stops every track', () {
    transport.play();
    rig.go(1);
    expect(session.isPlaying, isTrue);
    expect(rig.heard('lead'), [62]);

    transport.stop();
    expect(session.isPlaying, isFalse);
    expect(rig.heard('lead'), isEmpty);
    expect(transport.isPlaying, isFalse);
  });

  test('play brings back what a stop or a panic ended', () {
    for (final end in [transport.stop, rig.engine.panic]) {
      rig
        ..launch('bass', 'a')
        ..go(rig.clock().beatPosition + 1);
      end();
      session.stop();
      transport.play();
      rig.go(rig.clock().beatPosition + 1);
      expect(rig.heard('bass'), [60]);
      expect(rig.heard('lead'), isEmpty);
      transport.stop();
    }
  });

  testWidgets('the toolbar shows and stops a track that a slot launched', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TopToolbar(session: session, transport: transport),
        ),
      ),
    );
    bool isLit() =>
        tester.widget<TransportButton>(find.byKey(TopToolbar.playKey)).isActive;
    expect(isLit(), isFalse);

    rig.launch('bass', 'a');
    await tester.pump();
    expect(isLit(), isTrue);

    await tester.tap(find.byKey(TopToolbar.stopKey));
    await tester.pump();
    expect(isLit(), isFalse);
    expect(rig.players.isPlaying.value, isFalse);
  });
}
