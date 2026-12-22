import 'dart:typed_data';

import '../../midi/edit/edit_clip_command.dart';
import '../../midi/library/clip_library.dart';
import '../../midi/midi_note.dart';
import '../../midi/store/clip_document.dart';
import '../../project/commands/batch_command.dart';
import '../../project/commands/create_entity_command.dart';
import '../../project/commands/remove_entity_command.dart';
import '../../project/entity_address.dart';
import '../../project/name_slug.dart';
import '../../project/project_registry.dart';
import '../../project/registry_command.dart';
import '../../project/registry_kinds.dart';
import '../../time_domains/time_domain.dart';
import '../launch_quantisation.dart';
import '../track.dart';
import '../track_slot.dart';
import '../track_tree.dart';
import 'clip_usage.dart';
import 'slot_location.dart';
import 'slot_references.dart';
import 'state_slot_references.dart';

/// Builds the commands that edit clip slots (design `docs/design/tracks.md`
/// §5). Like `ClipLibrary` it never changes the registry itself: the caller
/// runs each command through its `UndoScope`, which records it.
///
/// - Every method returns **one** undo step, or `null` when nothing would
///   change.
/// - A command holds the new track as it is now, so build it right before
///   running it.
/// - A filled slot is named by its [SlotLocation], a destination by its row. A
///   row past the end adds empty rows; a filled destination is replaced.
/// - A track, slot or clip that does not exist throws an [ArgumentError].
///
/// A slot keeps its id when it moves within its track. On another track it gets
/// a new one, and [references] supplies the commands that follow it there.
class SlotCommands {
  SlotCommands(this.registry, {SlotReferences? references})
    : references = references ?? StateSlotReferences(registry);

  final ProjectRegistry registry;

  /// What else names slots by id: the states, unless given.
  final SlotReferences references;

  TrackTree get _tree => TrackTree(registry);

  /// A new empty clip in [row] of [track], named after the track
  /// (`clip.bass_1`), with bars as long as the track's time domain has them.
  RegistryCommand createClip(EntityAddress track, int row) {
    final target = _track(track);
    final domain = registry.entityAt(target.domain)?.payload;
    final create = ClipLibrary(registry).newClip(
      name: _clipName(track, null),
      beatsPerBar: domain is TimeDomain
          ? domain.beatsPerBar
          : ClipLibrary.defaultBeatsPerBar,
    );
    return _put(
      'create ${create.address}',
      track,
      row,
      TrackSlot(id: '', clip: create.address),
      create: create,
    );
  }

  /// A new clip from the MIDI file [bytes] in [row] of [track], named after the
  /// file. Throws an `SmfFormatException` when it is no MIDI file.
  RegistryCommand importClip(
    EntityAddress track,
    int row,
    Uint8List bytes, {
    required String fileName,
  }) {
    _track(track);
    final create = ClipLibrary(registry)
        .importFromSmf(bytes, fileName: fileName);
    return _put(
      'import ${create.address}',
      track,
      row,
      TrackSlot(id: '', clip: create.address),
      create: create,
    );
  }

  /// The existing [clip] in [row] of [track], with default slot settings: a
  /// ghost when the clip is already in use.
  RegistryCommand placeClip(EntityAddress track, int row, EntityAddress clip) {
    _checkClip(clip);
    return _put('place $clip', track, row, TrackSlot(id: '', clip: clip));
  }

  /// [slot] moved to [row] of [track], leaving an empty row behind.
  RegistryCommand? moveSlot(SlotLocation slot, EntityAddress track, int row) {
    final (source, from) = _find(slot);
    RangeError.checkNotNegative(row, 'row');
    if (track == slot.track) {
      if (row == from) return null;
      return _single(
        'move slot',
        track,
        source.copyWith(
          slots: _withRow(
            _withRow(source.slots, from, null),
            row,
            source.slots[from],
          ),
        ),
      );
    }
    final target = _track(track);
    final moved = source.slots[from]!.copyWith(id: _newId(track, target));
    return BatchCommand('move slot', [
      ?_tree.updateCommand(
        slot.track,
        source.copyWith(slots: _withRow(source.slots, from, null)),
      ),
      ?_tree.updateCommand(
        track,
        target.copyWith(slots: _withRow(target.slots, row, moved)),
      ),
      ...references.commandsForMove(slot, SlotLocation(track, moved.id)),
    ]);
  }

  /// An independent copy of [slot] in [row] of [track]: a new clip, named after
  /// that track, and the same slot settings.
  RegistryCommand copySlot(SlotLocation slot, EntityAddress track, int row) {
    final original = _slot(slot);
    _track(track);
    final create = _copyClip(original.clip, track);
    return _put(
      'copy slot',
      track,
      row,
      original.copyWith(clip: create.address),
      create: create,
    );
  }

  /// A ghost of [slot] in [row] of [track]: the same clip and slot settings.
  RegistryCommand? ghostSlot(SlotLocation slot, EntityAddress track, int row) {
    final (source, from) = _find(slot);
    if (track == slot.track && row == from) return null;
    return _put('ghost slot', track, row, source.slots[from]!);
  }

  /// Gives [slot] its own copy of its clip. `null` when no other slot uses the
  /// clip.
  RegistryCommand? makeUnique(SlotLocation slot) {
    final (track, row) = _find(slot);
    final shared = track.slots[row]!;
    if (!ClipUsage(registry).isGhost(shared.clip)) return null;
    final create = _copyClip(shared.clip, slot.track);
    return _single(
      'make unique',
      slot.track,
      track.copyWith(
        slots: _withRow(
          track.slots,
          row,
          shared.copyWith(clip: create.address),
        ),
      ),
      create: create,
    );
  }

  /// Empties [slot]. Its clip stays in the project, used or not.
  RegistryCommand emptySlot(SlotLocation slot) {
    final (track, row) = _find(slot);
    return _single(
      'empty slot',
      slot.track,
      track.copyWith(slots: _withRow(track.slots, row, null)),
    )!;
  }

  /// Changes the given settings of [slot].
  RegistryCommand? changeSlot(
    SlotLocation slot, {
    int? transpose,
    double? offset,
    bool? loop,
    LaunchQuantisation? launch,
  }) {
    final (track, row) = _find(slot);
    return _single(
      'change slot',
      slot.track,
      track.copyWith(
        slots: _withRow(
          track.slots,
          row,
          track.slots[row]!.copyWith(
            transpose: transpose,
            offset: offset,
            loop: loop,
            launch: launch,
          ),
        ),
      ),
    );
  }

  /// Adds [notes] that were played in to the clip of [slot], as they are. With
  /// [grow] the clip becomes long enough for them. `null` without notes.
  RegistryCommand? addNotes(
    SlotLocation slot,
    List<MidiNote> notes, {
    required bool grow,
  }) {
    if (notes.isEmpty) return null;
    final address = _slot(slot).clip;
    _checkClip(address);
    final payload = registry.entityAt(address)!.payload;
    final clip = ClipDocument.sourceOf(payload)!;
    return EditClipCommand(
      registry,
      address,
      ClipDocument.withSource(payload, clip.withNotes(notes, grow: grow)),
      label: notes.length == 1 ? 'record note' : 'record ${notes.length} notes',
      affectedIndices: {
        for (var i = 0; i < notes.length; i++) clip.notes.length + i,
      },
    );
  }

  /// Deletes the clips in [ClipUsage.unused]. `null` when there are none.
  RegistryCommand? deleteUnusedClips() {
    final unused = ClipUsage(registry).unused;
    if (unused.isEmpty) return null;
    return BatchCommand('delete unused clips', [
      for (final clip in unused) RemoveEntityCommand(registry, clip),
    ]);
  }

  // Helpers -----------------------------------------------------------------

  /// [slot], under a new id, in [row] of [track], after [create].
  RegistryCommand _put(
    String label,
    EntityAddress track,
    int row,
    TrackSlot slot, {
    CreateEntityCommand? create,
  }) {
    RangeError.checkNotNegative(row, 'row');
    final target = _track(track);
    return _single(
      label,
      track,
      target.copyWith(
        slots: _withRow(
          target.slots,
          row,
          slot.copyWith(id: _newId(track, target)),
        ),
      ),
      create: create,
    )!;
  }

  /// One step that sets [track] to [changed], after [create]. `null` when that
  /// changes nothing.
  RegistryCommand? _single(
    String label,
    EntityAddress track,
    Track changed, {
    CreateEntityCommand? create,
  }) {
    final update = _tree.updateCommand(track, changed);
    if (update == null) return null;
    return BatchCommand(label, [?create, update]);
  }

  String _newId(EntityAddress address, Track track) =>
      track.newSlotId(reserved: references.idsNamedOn(address));

  static List<TrackSlot?> _withRow(
    List<TrackSlot?> slots,
    int row,
    TrackSlot? slot,
  ) => [
    for (var i = 0; i < slots.length || i <= row; i++)
      if (i == row) slot else i < slots.length ? slots[i] : null,
  ];

  /// Creates a copy of [clip], beside it and named after [track].
  CreateEntityCommand _copyClip(EntityAddress clip, EntityAddress track) {
    _checkClip(clip);
    return ClipLibrary(registry)
        .duplicate(clip, name: _clipName(track, clip.parent));
  }

  /// The first of `bass_1`, `bass_2`, … that is free in the clip [group] and
  /// that nothing still points at: a new clip must not turn up in a slot whose
  /// clip was deleted.
  String _clipName(EntityAddress track, EntityAddress? group) {
    for (var n = 1; ; n++) {
      final name = NameSlug.numbered(track.name, n);
      final address =
          group?.child(name) ??
          EntityAddress(kind: RegistryKinds.clip, segments: [name]);
      if (!registry.contains(address) &&
          registry.referrersOf(address).isEmpty) {
        return name;
      }
    }
  }

  void _checkClip(EntityAddress clip) {
    if (clip.kind != RegistryKinds.clip || registry.entityAt(clip) == null) {
      throw ArgumentError.value('$clip', 'clip', 'no clip is there');
    }
  }

  Track _track(EntityAddress address) =>
      _tree.trackAt(address) ??
      (throw ArgumentError.value('$address', 'track', 'no track is there'));

  /// The track [slot] is on, and its row.
  (Track, int) _find(SlotLocation slot) {
    final track = _track(slot.track);
    final row = track.rowOf(slot.slotId);
    if (row < 0) {
      throw ArgumentError.value('$slot', 'slot', 'no slot has this id');
    }
    return (track, row);
  }

  TrackSlot _slot(SlotLocation slot) {
    final (track, row) = _find(slot);
    return track.slots[row]!;
  }
}
