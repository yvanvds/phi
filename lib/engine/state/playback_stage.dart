import '../../domain/midi/graph/graph_eval_context.dart';
import '../../domain/scene/scene_field.dart';
import '../bridge/scene_agent_sink.dart';

/// What everything that plays clips shares: the 3D scene, the MIDI output, the
/// live values that conditions read, and one frame ticker.
///
/// The tracks (issue #687) borrow it from the `EngineMidiController`, which
/// still plays the old clip sessions on it too.
abstract interface class PlaybackStage {
  /// The scene agents, the old clips' and the tracks' together.
  SceneField get field;

  /// Shows [field], or `null` without a renderer. Push to it after a change.
  SceneAgentSink? get agentSink;

  /// The first of a range of [field] keys that nothing else uses. The range is
  /// [sceneKeyCount] long.
  int allocateSceneKeys();

  static const int sceneKeyCount = 100000;

  /// Whether fractional pitches are played as pitch bend.
  bool get microtonal;

  /// The live state and runtime variables.
  GraphEvalContext liveContext();

  /// Opens the chosen MIDI output, unless one is open.
  void openOutput();

  /// Starts or stops the frame ticker, whichever its clients need now.
  void updateTicker();
}
