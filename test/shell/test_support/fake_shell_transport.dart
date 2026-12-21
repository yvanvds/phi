import 'package:phi/domain/session/session_state.dart';
import 'package:phi/engine/state/tracks/live_tracks.dart';
import 'package:phi/shell/shell_transport.dart';

import '../../engine/test_doubles/fake_yse_gateway.dart';

/// A [ShellTransport] over [session] and no tracks.
ShellTransport fakeShellTransport(SessionState session) => ShellTransport(
  session: session,
  players: LiveTracks(gateway: FakeYseGateway()).players,
  selectedSlot: () => null,
);
