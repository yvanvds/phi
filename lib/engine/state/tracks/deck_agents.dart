import 'dart:math' as math;

import '../../../domain/midi/agent_spawn.dart';
import '../../../domain/scene/scene_agent.dart';
import '../playback_stage.dart';

/// The scene agents that one [TrackDeck] has placed (design
/// `docs/design/tracks.md` §4, agent spawn). Each lives as long as its note.
class DeckAgents {
  DeckAgents(this._stage) : _firstKey = _stage.allocateSceneKeys();

  final PlaybackStage _stage;
  final int _firstKey;
  int _placed = 0;

  /// The field key of each living agent, with the beat its note ends on.
  final Map<int, double> _alive = {};

  /// Places the agents whose note starts in the beats from [from] up to [to],
  /// and removes those whose note is over by [to]. Beats count from the launch.
  ///
  /// The clip starts at [clipStart], and repeats every [loopBeats] unless that is
  /// 0.
  void advance(
    List<AgentSpawn> spawns, {
    required double from,
    required double to,
    required double clipStart,
    required double loopBeats,
    required int voiceIndex,
  }) {
    final sink = _stage.agentSink;
    if (sink == null) return;
    var changed = _removeWhere((end) => end <= to);
    for (final spawn in spawns) {
      final beat = clipStart + spawn.startBeat;
      for (final start in _startsIn(beat, from, to, loopBeats)) {
        final end = start + spawn.lifetimeBeats;
        if (end <= to) continue;
        final key = _firstKey + _placed++ % PlaybackStage.sceneKeyCount;
        _alive[key] = end;
        _stage.field.spawn(
          key,
          SceneAgent(
            position: spawn.position,
            velocity: spawn.velocity,
            voiceIndex: voiceIndex,
          ),
        );
        changed = true;
      }
    }
    if (changed) sink.setAgents(_stage.field.agents);
  }

  /// Counts beats from [beats] later from now on.
  void moveStart(double beats) => _alive.updateAll((_, end) => end - beats);

  /// Removes all of them, and nobody else's.
  void clear() {
    if (_removeWhere((_) => true)) {
      _stage.agentSink?.setAgents(_stage.field.agents);
    }
  }

  static Iterable<double> _startsIn(
    double beat,
    double from,
    double to,
    double loopBeats,
  ) sync* {
    if (loopBeats <= 0) {
      if (beat >= from && beat < to) yield beat;
      return;
    }
    final first = beat % loopBeats;
    var pass = math.max(0, ((from - first) / loopBeats).ceil());
    for (; first + pass * loopBeats < to; pass++) {
      yield first + pass * loopBeats;
    }
  }

  bool _removeWhere(bool Function(double end) test) {
    var removed = false;
    _alive.removeWhere((key, end) {
      if (!test(end)) return false;
      removed = _stage.field.despawn(key) || removed;
      return true;
    });
    return removed;
  }
}
