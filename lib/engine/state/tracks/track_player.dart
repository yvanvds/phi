import 'package:flutter/foundation.dart';

import '../../../domain/midi/graph/graph_eval_context.dart';
import '../../../domain/midi/midi_clip.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../bridge/patch_clock.dart';
import 'track_deck.dart';
import 'track_instrument.dart';

/// What one track plays and what it plays next (design
/// `docs/design/tracks.md` §6).
///
/// It notifies when [playing], [queued] or [isStopping] changes. [position] and
/// [coarsePosition] have their own listeners. The object stays the same through a
/// rename or a move of the track.
///
/// Widgets only read it. Everything that changes what plays goes through
/// `TrackPlayers`, the only caller of the other methods.
class TrackPlayer extends ChangeNotifier {
  TrackPlayer(this._address, this._track);

  EntityAddress _address;
  Track _track;

  /// The decks in use, in the order they play. Each stops where the next one
  /// starts, so usually there is one, and two while a launch is queued.
  final List<TrackDeck> _line = [];

  /// Decks that are done, to use again.
  final List<TrackDeck> _spare = [];

  /// The clips that live code plays here and that are in none of the slots, each
  /// as a slot of its own.
  List<TrackSlot> _loose = const [];
  int _looseCount = 0;

  TrackSlot? _playing;
  TrackSlot? _queued;
  bool _isStopping = false;
  final ValueNotifier<double> _position = ValueNotifier(0);
  final ValueNotifier<double> _coarsePosition = ValueNotifier(0);

  /// The slot that played at the last stop of all tracks, until something is
  /// launched again.
  String? slotAtLastStop;

  /// The slot to launch again once the engine is back.
  String? interruptedSlot;

  EntityAddress get address => _address;

  /// The track as it is in the project, with the device parameters that live code
  /// has set.
  Track get track => _track;

  /// The slot that plays now, or `null`.
  ///
  /// For a clip that live code plays and that is in no slot, this is a slot the
  /// project does not know: [isInSlot] is `false` for it. Its `clip` is what to
  /// show.
  TrackSlot? get playing => _playing;

  /// The slot that waits for its beat, or `null`.
  TrackSlot? get queued => _queued;

  /// Whether [playing] stops on the next boundary and nothing comes after it.
  bool get isStopping => _isStopping;

  /// Where in its clip [playing] is, in beats. 0 when nothing plays. It moves on
  /// every tick, about 60 times per second. What does not have to move that
  /// smoothly follows [coarsePosition].
  ValueListenable<double> get position => _position;

  /// [position] as it was when the meters last moved, or when [playing] changed. All
  /// tracks move it at once, together with the meters, so that they share a frame.
  ValueListenable<double> get coarsePosition => _coarsePosition;

  /// Whether it plays or is about to.
  bool get isActive => _line.isNotEmpty;

  /// The deck that plays last, or `null`.
  TrackDeck? get lastDeck => _line.lastOrNull;

  /// Whether [deck] is in use here.
  bool uses(TrackDeck deck) => _line.contains(deck);

  bool isActiveOn(PatchClock clock) =>
      _line.any((deck) => identical(deck.clock, clock));

  void applyTrack(EntityAddress address, Track track) {
    _address = address;
    _track = track;
  }

  // Clips in no slot -------------------------------------------------------------

  /// Whether [slot], from [playing] or [queued], is one of the track's own.
  bool isInSlot(TrackSlot slot) => _track.slotById(slot.id) != null;

  /// The slot with [id], those of clips in no slot included.
  TrackSlot? slotById(String id) =>
      _track.slotById(id) ?? _loose.where((slot) => slot.id == id).firstOrNull;

  /// The clips that are in no slot.
  Iterable<EntityAddress> get looseClips => _loose.map((slot) => slot.clip);

  /// The slot to play [clip] from: the track's own, or else a new one that is not
  /// in the project. With a [transpose] that the track's own slot does not have,
  /// it is a copy of that slot.
  TrackSlot slotFor(EntityAddress clip, {int? transpose}) {
    final own = _track.slots.nonNulls.where((slot) => slot.clip == clip);
    final match = own
        .where((slot) => transpose == null || slot.transpose == transpose)
        .firstOrNull;
    if (match != null) return match;
    final id = 'code${++_looseCount}';
    final loose = (own.firstOrNull ?? TrackSlot(id: id, clip: clip)).copyWith(
      id: id,
      transpose: transpose,
    );
    final inUse = {
      for (final deck in _line) deck.slot.id,
      slotAtLastStop,
      interruptedSlot,
    };
    _loose = [
      for (final slot in _loose)
        if (inUse.contains(slot.id)) slot,
      loose,
    ];
    return loose;
  }

  /// Follows clips in no slot to their new addresses. [moves] is old → new.
  void moveLooseClips(Map<EntityAddress, EntityAddress> moves) => _loose = [
    for (final slot in _loose) slot.copyWith(clip: moves[slot.clip]),
  ];

  /// A deck on [clock] to use again, or `null`.
  TrackDeck? takeSpare(PatchClock clock) {
    for (final deck in _spare.toList()) {
      if (identical(deck.clock, clock)) continue;
      _spare.remove(deck);
      deck.dispose();
    }
    return _spare.isEmpty ? null : _spare.removeLast();
  }

  // Every beat closer than `margin` seconds may already have been acted on by
  // the audio thread. What happens there is not changed any more.

  /// Plays [deck], which is loaded, from [beat] of its clock. It replaces what
  /// was queued, and what plays now stops there.
  void launch(TrackDeck deck, double beat, {required double margin}) {
    _dropWaiting(margin);
    final last = lastDeck;
    if (last != null &&
        identical(last.clock, deck.clock) &&
        last.start >= beat) {
      _retire(last);
    }
    _line.add(deck..startAt(beat));
    _handOver(margin);
    _report();
  }

  /// Stops on [beatFor] what then plays, and drops what was queued.
  void stop(double Function(TrackDeck deck) beatFor, {required double margin}) {
    _dropWaiting(margin);
    final last = lastDeck;
    if (last != null && !_stopsWithin(margin, last)) {
      final beat = beatFor(last);
      // On one beat, the engine stops first and then starts.
      beat > last.start ? last.stopAt(beat) : _retire(last);
    }
    _report();
  }

  /// Drops a queued launch or stop, so that what plays now plays on.
  void cancel({required double margin}) {
    _dropWaiting(margin);
    final last = lastDeck;
    if (last != null && last.stop != null && !_stopsWithin(margin, last)) {
      last.playOn();
    }
    _report();
  }

  /// Stops now.
  void halt() {
    _line.toList().forEach(_retire);
    _report();
  }

  /// Plays on [instrument] from now on.
  void connect(TrackInstrument? instrument) {
    for (final deck in _line) {
      deck.connect(instrument);
    }
  }

  /// Lets go of the decks that are over.
  void settle() {
    for (final deck in _line.toList()) {
      if (deck.isOver) _retire(deck);
    }
  }

  /// Does the work of one frame: takes over what changed in the project and in
  /// the live [context], and places the scene agents. A slot that is gone, or
  /// whose clip is, stops playing at once.
  void follow(
    MidiClip? Function(EntityAddress clip) clipAt,
    GraphEvalContext context, {
    required double margin,
  }) {
    for (final deck in _line.toList()) {
      final slot = slotById(deck.slot.id);
      final clip = slot == null ? null : clipAt(slot.clip);
      if (slot != null && clip != null) {
        deck.follow(slot, clip, _track, context);
      } else {
        final wasQueued = !deck.hasStarted && identical(deck, lastDeck);
        _retire(deck);
        if (wasQueued) cancel(margin: margin);
      }
    }
    _handOver(margin);
    for (final deck in _line) {
      deck.advance(_track);
    }
    _report();
  }

  /// Moves [coarsePosition] to where [position] is.
  void showPosition() => _coarsePosition.value = _position.value;

  /// Frees everything in the engine. [interruptedSlot] then holds what to launch
  /// again, also when it is called twice.
  void release() {
    if (lastDeck case final last?) {
      interruptedSlot = last.stop == null ? last.slot.id : null;
    }
    halt();
    for (final deck in _spare) {
      deck.dispose();
    }
    _spare.clear();
  }

  @override
  void dispose() {
    release();
    _position.dispose();
    _coarsePosition.dispose();
    super.dispose();
  }

  void _dropWaiting(double margin) {
    while (_line.isNotEmpty && _line.last.start > _line.last.beatIn(margin)) {
      _retire(_line.last);
    }
  }

  /// Stops each deck where the next one starts.
  ///
  /// When that is on another clock, the beat depends on both tempos and is worked
  /// out again on every frame. It is [margin] early: the old notes must be
  /// released before the new ones start, or a shared pitch is cut.
  void _handOver(double margin) {
    for (var i = 0; i + 1 < _line.length; i++) {
      final deck = _line[i];
      final next = _line[i + 1];
      if (_stopsWithin(margin, deck)) continue;
      deck.stopAt(
        identical(deck.clock, next.clock)
            ? next.start
            : deck.beatIn(next.secondsUntilStart - margin),
      );
    }
  }

  static bool _stopsWithin(double margin, TrackDeck deck) {
    final stop = deck.stop;
    return stop != null && stop <= deck.beatIn(margin);
  }

  void _retire(TrackDeck deck) {
    _line.remove(deck);
    deck.halt();
    _spare.add(deck);
  }

  void _report() {
    final started = _line.where((deck) => deck.hasStarted).lastOrNull;
    final waiting = _line.where((deck) => !deck.hasStarted).lastOrNull;
    _position.value = started?.position ?? 0;
    final playing = started?.slot;
    final queued = waiting?.slot;
    final isStopping = started?.stop != null && waiting == null;
    if (playing == _playing && queued == _queued && isStopping == _isStopping) {
      return;
    }
    _playing = playing;
    _queued = queued;
    _isStopping = isStopping;
    showPosition();
    notifyListeners();
  }
}
