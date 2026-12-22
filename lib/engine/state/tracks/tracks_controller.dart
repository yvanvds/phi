import 'package:flutter/foundation.dart';

import '../../../domain/midi/midi_clip.dart';
import '../../../domain/midi/midi_note.dart';
import '../../../domain/midi/note_clipboard.dart';
import '../../../domain/midi/note_editor.dart';
import '../../../domain/midi/registry_clip_editor.dart';
import '../../../domain/midi/store/clip_document.dart';
import '../../../domain/patcher/patch_tree.dart';
import '../../../domain/project/delete_impact.dart';
import '../../../domain/project/entity_address.dart';
import '../../../domain/project/name_slug.dart';
import '../../../domain/project/project_command.dart';
import '../../../domain/project/project_registry.dart';
import '../../../domain/project/registry_command.dart';
import '../../../domain/project/registry_entity.dart';
import '../../../domain/project/registry_kinds.dart';
import '../../../domain/project/undo_scope.dart';
import '../../../domain/tracks/devices/device_name_problem.dart';
import '../../../domain/tracks/devices/device_section.dart';
import '../../../domain/tracks/devices/instrument_device.dart';
import '../../../domain/tracks/devices/midi_rack_device.dart';
import '../../../domain/tracks/devices/track_device.dart';
import '../../../domain/tracks/edit/device_commands.dart';
import '../../../domain/tracks/edit/patch_effects.dart';
import '../../../domain/tracks/edit/rack_chain_location.dart';
import '../../../domain/tracks/edit/slot_cell.dart';
import '../../../domain/tracks/edit/slot_commands.dart';
import '../../../domain/tracks/edit/slot_gesture.dart';
import '../../../domain/tracks/edit/slot_location.dart';
import '../../../domain/tracks/edit/track_commands.dart';
import '../../../domain/tracks/launch_quantisation.dart';
import '../../../domain/tracks/preset_tree.dart';
import '../../../domain/tracks/track.dart';
import '../../../domain/tracks/track_payload.dart';
import '../../../domain/tracks/track_slot.dart';
import '../../../domain/tracks/track_tree.dart';
import 'live_tracks.dart';
import 'track_buses.dart';
import 'track_strip.dart';
import 'tracks_detail.dart';
import 'tracks_library.dart';

/// What the Tracks surface runs its edits through (issue #688, design
/// `docs/design/tracks.md` §7): each is one step in [undoScope]. The strips
/// themselves come from [live], which follows the project.
///
/// It notifies when the tracks, the time domains, the length of a clip, the
/// patches, where patches are used or what is in the [library] change in the
/// project.
///
/// A fader or send drag is `begin…`, any number of `drag…`, then `end…`, which
/// saves it as one step, or `cancel…`. Only one drag runs at a time.
///
/// It also holds which track is [selected], which row of slots, the
/// [selectedCell], and what the detail area shows of them, the [detail].
class TracksController extends ChangeNotifier {
  TracksController({
    required this._registry,
    required this.live,
    void Function(ProjectCommand command)? recordCommand,
    NoteClipboard? noteClipboard,
  }) : _noteClipboard = noteClipboard ?? NoteClipboard(),
       undoScope = UndoScope(
         id: undoScopeId,
         label: 'Tracks',
         recordCommand: recordCommand,
       ) {
    _registry.addListener(_onRegistryChanged);
    _readProject();
  }

  static const String undoScopeId = 'tracks';

  /// The rows of slots there are at least.
  static const int minSlotRows = 8;

  /// The tracks as they sound.
  final LiveTracks live;

  final UndoScope undoScope;

  ProjectRegistry _registry;
  List<(EntityAddress, TrackPayload)> _tracks = const [];
  List<EntityAddress> _domains = const [];
  Map<EntityAddress, EntityAddress?> _patches = const {};

  /// Where each patch makes its sound. A patch without such a place is not here.
  Map<EntityAddress, EntityAddress> _patchSources = const {};

  /// The bars and beats per bar of each clip.
  Map<EntityAddress, (int, int)> _clipLengths = const {};

  /// The clips decoded from the project, by their stored payload. An edit stores
  /// a new payload.
  final Expando<MidiClip> _clips = Expando();

  /// The clips and presets.
  late final TracksLibrary library = TracksLibrary(_registry, undoScope);

  /// The live value before the drag that is going on.
  double _beforeDrag = 0;

  TrackStrip? _selected;
  (TrackStrip, int)? _selectedCell;

  TracksDetail _detail = TracksDetail.devices;

  RegistryClipEditor? _clipEditor;

  /// Shared by every [_clipEditor], so that notes can be pasted into another clip.
  final NoteClipboard _noteClipboard;

  /// The settings of the last [_clipEditor], for the next one.
  double _gridDivision = NoteEditor.defaultGridDivision;
  bool _autoExtend = true;

  /// The gesture behind the last [_runGesture], and the undo step it made.
  Object? _gesture;
  ProjectCommand? _gestureStep;

  TrackCommands get _commands => TrackCommands(_registry);
  DeviceCommands get _deviceCommands => DeviceCommands(_registry);
  SlotCommands get _slotCommands => SlotCommands(_registry);

  /// The time domains of the project, in project order.
  List<EntityAddress> get domains => _domains;

  /// Whether the time domain of [track] is there. Without it the track cannot
  /// play.
  bool hasDomain(Track track) => _domains.contains(track.domain);

  /// The selected track, return or group, or `null`. It stays selected through a
  /// rename or a move, until it is deleted.
  TrackStrip? get selected {
    final strip = _selected;
    if (strip == null) return null;
    return identical(live.stripAt(strip.address), strip) ? strip : null;
  }

  /// Selects a track, return or group, and shows its devices.
  void select(TrackStrip strip) => _show(strip, TracksDetail.devices);

  /// What the detail area shows: the clip in the [selectedCell], or the devices of
  /// the [selected] track.
  TracksDetail get detail => _detail;

  void showDetail(TracksDetail detail) => _show(_selected, detail);

  void _show(TrackStrip? strip, TracksDetail detail) {
    if (identical(strip, _selected) && detail == _detail) return;
    _selected = strip;
    _detail = detail;
    notifyListeners();
  }

  /// The selected row of a track, filled or not, or `null`. It follows its track
  /// through a rename or a move.
  SlotCell? get selectedCell {
    final (strip, row) = _selectedCell ?? (null, 0);
    return strip != null && identical(live.stripAt(strip.address), strip)
        ? SlotCell(strip.address, row)
        : null;
  }

  /// Selects a row and its track, and shows the clip in it.
  void selectCell(SlotCell cell) {
    final strip = live.stripAt(cell.track);
    if (strip == null) return;
    if (cell == selectedCell) return _show(strip, TracksDetail.clip);
    _selectedCell = (strip, cell.row);
    _selected = strip;
    _detail = TracksDetail.clip;
    _openClip();
    notifyListeners();
  }

  /// The slot in the [selectedCell], or `null` when that is empty. Play launches
  /// it when nothing was playing.
  SlotLocation? get selectedSlot {
    final cell = selectedCell;
    return cell == null ? null : locationOf(cell);
  }

  void selectSlot(SlotLocation slot) {
    if (cellOf(slot) case final cell?) selectCell(cell);
  }

  /// Edits the notes and length of the clip in the [selectedSlot], for every slot
  /// that uses it. `null` without a clip there. It stays the same object for as long
  /// as the same clip is selected.
  NoteEditor? get clipEditor => _clipEditor;

  /// Follows the [registry] of another project, and forgets the undo history.
  void rebind(ProjectRegistry registry) {
    if (identical(registry, _registry)) return;
    _registry.removeListener(_onRegistryChanged);
    _registry = registry..addListener(_onRegistryChanged);
    undoScope.clear();
    _onRegistryChanged();
  }

  // Tracks --------------------------------------------------------------------

  void addTrack() => _run(_commands.addTrack());

  /// Makes a track that plays [instrument], last in [group] or at the top level,
  /// and selects it.
  void addTrackWith(InstrumentDevice instrument, {EntityAddress? group}) {
    if (group != null && !_exists(group)) return;
    final create = _commands.addTrack(group: group, instrument: instrument);
    _run(create);
    _selectAt(create.address);
  }

  /// Makes a track that [patch] makes its sound on, last in [group] or at the top
  /// level, and selects it.
  void addTrackForPatch(EntityAddress patch, {EntityAddress? group}) {
    if (!hasPatch(patch) || group != null && !_exists(group)) return;
    final create = _commands.addTrack(group: group);
    _run(_commands.addTrackForPatch(create, patch));
    _selectAt(create.address);
  }

  void addGroup() => _run(_commands.addGroup());
  void addReturn() => _run(_commands.addReturn());

  void rename(EntityAddress track, String name) =>
      _run(_commands.rename(track, name));

  void duplicate(EntityAddress track) => _run(_commands.duplicate(track));

  /// What still refers to [track] or to something in it.
  DeleteImpact impactOfDeleting(EntityAddress track) =>
      _registry.impactOfRemoving(track);

  /// Deletes [track], and the sends to it.
  void delete(EntityAddress track) => _run(_commands.delete(track));

  /// Whether [move] would change anything.
  bool canMove(
    EntityAddress track, {
    EntityAddress? group,
    EntityAddress? before,
  }) =>
      _exists(track) &&
      _commands.move(track, group: group, before: before) != null;

  /// Moves [track] into [group], or to the top level, in front of [before] or
  /// last.
  void move(
    EntityAddress track, {
    EntityAddress? group,
    EntityAddress? before,
  }) => _run(_commands.move(track, group: group, before: before));

  // Strip ---------------------------------------------------------------------

  void setColor(EntityAddress track, String color) =>
      _run(_commands.setColor(track, color));

  void setDomain(EntityAddress track, EntityAddress domain) =>
      _run(_commands.setDomain(track, domain));

  void toggleMute(TrackStrip strip) {
    if (!_exists(strip.address)) return;
    final muted = !strip.muted;
    // A state may have muted it live. The project then needs no change.
    live.setLiveMuted(strip.address, muted: muted);
    _run(_commands.setMuted(strip.address, muted: muted));
  }

  void toggleSolo(TrackStrip strip) =>
      _run(_commands.setSoloed(strip.address, soloed: !strip.soloed));

  void beginVolumeDrag(TrackStrip strip) => _beforeDrag = strip.volume;

  void dragVolume(TrackStrip strip, double volume) =>
      live.setLiveVolume(strip.address, volume);

  void endVolumeDrag(TrackStrip strip) {
    if (!_exists(strip.address)) return;
    _run(_commands.setVolume(strip.address, strip.volume));
  }

  void cancelVolumeDrag(TrackStrip strip) =>
      live.setLiveVolume(strip.address, _beforeDrag);

  // Sends ---------------------------------------------------------------------

  /// The returns the send in [slot] of [track] can go to, or a new send for
  /// `null`. Empty when the strip has no room for another.
  List<EntityAddress> sendTargets(EntityAddress track, {int? slot}) {
    final strip = live.stripAt(track);
    if (strip == null || !_exists(track)) return const [];
    if (slot == null && strip.sends.length >= TrackBuses.sendSlots) {
      return const [];
    }
    return _commands.sendTargets(track, slot: slot);
  }

  void addSend(EntityAddress track, EntityAddress to) =>
      _run(_commands.addSend(track, to));

  void setSendTarget(EntityAddress track, int slot, EntityAddress to) =>
      _run(_commands.changeSend(track, slot, to: to));

  void setSendPreFader(
    EntityAddress track,
    int slot, {
    required bool preFader,
  }) => _run(_commands.changeSend(track, slot, preFader: preFader));

  void removeSend(EntityAddress track, int slot) =>
      _run(_commands.removeSend(track, slot));

  void dragSendLevel(TrackStrip strip, int slot, double level) =>
      live.setLiveSendLevel(strip.address, slot, level);

  void endSendLevelDrag(TrackStrip strip, int slot) {
    if (!_exists(strip.address) || slot >= strip.sends.length) return;
    _run(
      _commands.changeSend(strip.address, slot, level: strip.sends[slot].level),
    );
  }

  // Slots ---------------------------------------------------------------------

  /// How many rows of slots there are: at least [minSlotRows], and always an
  /// empty one at the end.
  int get slotRows {
    var filled = 0;
    for (final (_, payload) in _tracks) {
      if (payload is! Track) continue;
      final last = payload.slots.lastIndexWhere((slot) => slot != null) + 1;
      if (last > filled) filled = last;
    }
    return filled < minSlotRows ? minSlotRows : filled + 1;
  }

  /// The slot in [cell], or `null`.
  TrackSlot? slotIn(SlotCell cell) =>
      _trackAt(cell.track)?.slots.elementAtOrNull(cell.row);

  /// Where the slot in [cell] is, or `null`.
  SlotLocation? locationOf(SlotCell cell) {
    final slot = slotIn(cell);
    return slot == null ? null : SlotLocation(cell.track, slot.id);
  }

  /// The row that [slot] is in, or `null` when it is gone.
  SlotCell? cellOf(SlotLocation slot) {
    final row = _trackAt(slot.track)?.rowOf(slot.slotId) ?? -1;
    return row < 0 ? null : SlotCell(slot.track, row);
  }

  /// The notes and length of the clip at [address], or `null` when it is gone.
  MidiClip? clipAt(EntityAddress address) {
    final payload = _registry.entityAt(address)?.payload;
    return payload == null
        ? null
        : _clips[payload] ??= ClipDocument.sourceOf(payload);
  }

  /// How many slots use [clip]. From two on they are ghosts of each other.
  int slotCountOf(EntityAddress clip) => library.slotCountOf(clip);

  /// Makes a new clip in [cell] and selects it.
  void createClip(SlotCell cell) {
    if (_trackAt(cell.track) == null) return;
    _run(_slotCommands.createClip(cell.track, cell.row));
    selectCell(cell);
  }

  /// Makes a clip of the MIDI file [bytes] in [cell], replacing what is there, and
  /// selects it. Throws an `SmfFormatException` when it is no MIDI file.
  void importClip(SlotCell cell, Uint8List bytes, {required String fileName}) {
    if (_trackAt(cell.track) == null) return;
    _run(
      _slotCommands.importClip(cell.track, cell.row, bytes, fileName: fileName),
    );
    selectCell(cell);
  }

  /// Whether [placeClip] would change anything.
  bool canPlaceClip(EntityAddress clip, SlotCell cell) =>
      clipAt(clip) != null &&
      _trackAt(cell.track) != null &&
      slotIn(cell)?.clip != clip;

  /// Puts the existing [clip] in [cell], replacing what is there, and selects it.
  /// It is a ghost when the clip is in use already.
  void placeClip(EntityAddress clip, SlotCell cell) {
    if (!canPlaceClip(clip, cell)) return;
    _run(_slotCommands.placeClip(cell.track, cell.row, clip));
    selectCell(cell);
  }

  /// Whether [dropSlot] would change anything.
  bool canDropSlot(SlotLocation slot, SlotCell to) =>
      _hasSlot(slot) && _trackAt(to.track) != null && locationOf(to) != slot;

  /// Moves, copies or ghosts [slot] to [to], replacing what is there, and selects
  /// it there. A slot whose clip is gone cannot be copied.
  void dropSlot(SlotLocation slot, SlotCell to, SlotGesture gesture) {
    if (!canDropSlot(slot, to)) return;
    if (gesture == SlotGesture.copy && !_hasClip(slot)) return;
    _run(switch (gesture) {
      SlotGesture.move => _slotCommands.moveSlot(slot, to.track, to.row),
      SlotGesture.copy => _slotCommands.copySlot(slot, to.track, to.row),
      SlotGesture.ghost => _slotCommands.ghostSlot(slot, to.track, to.row),
    });
    selectCell(to);
  }

  /// Copies [slot] to the first empty row below it, as a new clip, and selects
  /// it.
  void duplicateSlot(SlotLocation slot) {
    if (!_hasSlot(slot)) return;
    final track = _trackAt(slot.track)!;
    var row = track.rowOf(slot.slotId) + 1;
    while (track.slots.elementAtOrNull(row) != null) {
      row++;
    }
    dropSlot(slot, SlotCell(slot.track, row), SlotGesture.copy);
  }

  /// Gives [slot] its own copy of the clip it shares.
  void makeUnique(SlotLocation slot) {
    if (_hasClip(slot)) _run(_slotCommands.makeUnique(slot));
  }

  /// Empties [slot]. The clip stays in the project.
  void emptySlot(SlotLocation slot) {
    if (_hasSlot(slot)) _run(_slotCommands.emptySlot(slot));
  }

  /// Changes the given settings of [slot]. For [gesture], see [changeDevice].
  void changeSlot(
    SlotLocation slot, {
    int? transpose,
    double? offset,
    bool? loop,
    LaunchQuantisation? launch,
    Object? gesture,
  }) {
    if (!_hasSlot(slot)) return;
    _runGesture(
      _slotCommands.changeSlot(
        slot,
        transpose: transpose,
        offset: offset,
        loop: loop,
        launch: launch,
      ),
      gesture,
    );
  }

  /// Launches every slot in [row], each on its own track. Tracks without one
  /// play on.
  void launchRow(int row) => live.players.launch([
    for (final (address, _) in _tracks) ?locationOf(SlotCell(address, row)),
  ]);

  /// Whether [row] has a slot to launch, on a track that can play.
  bool hasSlotsIn(int row) => _tracks.any(
    (track) => switch (track.$2) {
      final Track track =>
        track.slots.elementAtOrNull(row) != null && hasDomain(track),
      _ => false,
    },
  );

  /// Moves the selection [tracks] columns and [rows] rows, as far as there are
  /// any. Without a selection it goes to the first slot.
  void moveSelection({int tracks = 0, int rows = 0}) {
    final columns = [
      for (final (address, payload) in _tracks)
        if (payload is Track) address,
    ];
    if (columns.isEmpty) return;
    final from = selectedCell;
    final column = from == null ? -1 : columns.indexOf(from.track);
    selectCell(
      column < 0
          ? SlotCell(columns.first, 0)
          : SlotCell(
              columns[(column + tracks).clamp(0, columns.length - 1)],
              (from!.row + rows).clamp(0, slotRows - 1),
            ),
    );
  }

  // The keyboard ----------------------------------------------------------------

  /// Lets [strip] play from the MIDI input, or no longer. Only a track can.
  void toggleArm(TrackStrip strip) => live.toggleArm(strip.address);

  /// Records into [cell], or ends that when it does already. An empty row gets a
  /// new clip first. A slot that plays gets the notes on top, from now on. Another
  /// one is launched, and gets them from its start.
  ///
  /// Every pass of the clip is one undo step. With auto-extend in the piano roll,
  /// the clip gets longer instead of starting over.
  void toggleRecording(SlotCell cell) {
    if (_trackAt(cell.track) == null) return;
    final slot = locationOf(cell);
    final isRecorded = slot != null && slot == live.recorder.slot;
    live.recorder.stop();
    if (isRecorded) return;
    slot == null ? createClip(cell) : selectCell(cell);
    final target = locationOf(cell);
    if (target == null || !_hasClip(target)) return;
    live.record(
      target,
      grow: _clipEditor?.autoExtend ?? _autoExtend,
      write: _saveTake,
    );
  }

  void _saveTake(
    SlotLocation slot,
    List<MidiNote> notes, {
    required bool grow,
  }) {
    if (_hasClip(slot)) _run(_slotCommands.addNotes(slot, notes, grow: grow));
  }

  /// Lets [note] of the clip in [slot] be heard for a moment, as the track plays it
  /// live: with the transposition of the slot and the devices that work on single
  /// notes.
  void previewNote(SlotLocation slot, MidiNote note) {
    final transpose = _trackAt(slot.track)?.slotById(slot.slotId)?.transpose;
    if (transpose == null) return;
    live.previewNote(
      slot.track,
      pitch: note.pitch.round() + transpose,
      velocity: note.velocity,
    );
  }

  // Devices -------------------------------------------------------------------

  /// The patches [track] can get as an effect, each with the strip, track, group
  /// or return where it is one now, or `null`. [addDevice] moves it from there.
  Map<EntityAddress, EntityAddress?> patchesFor(EntityAddress track) => {
    for (final MapEntry(key: patch, value: place) in _patches.entries)
      if (place != track) patch: place,
  };

  /// The patches in the project, in project order.
  Iterable<EntityAddress> get patches => _patches.keys;

  /// Whether [patch] is in the project.
  bool hasPatch(EntityAddress? patch) => _patches.containsKey(patch);

  /// Where [patch] is an effect: a strip of the old mix, a track, a group or a
  /// return. `null` when it is none.
  EntityAddress? placeOfPatchEffect(EntityAddress patch) => _patches[patch];

  /// Where [patch] makes its sound: a track, group, return or strip, or `null`.
  EntityAddress? sourcePlaceOf(EntityAddress patch) => _patchSources[patch];

  /// Lets [patch] make its sound on [track].
  void placePatch(EntityAddress patch, EntityAddress track) {
    if (!hasPatch(patch) || !_exists(track)) return;
    _run(_commands.placePatch(patch, track));
  }

  /// Whether a device of [section] can go on [track], or in [chain] of a MIDI rack
  /// on it.
  bool acceptsDevice(
    EntityAddress track,
    DeviceSection section, {
    RackChainLocation? chain,
  }) => _deviceCommands.accepts(track, section, chain: chain);

  /// Adds [device] in front of the device [before], or last, in its section or in
  /// [chain] of a MIDI rack. An instrument replaces the one that is there. A patch
  /// leaves the place where it was an effect.
  void addDevice(
    EntityAddress track,
    TrackDevice device, {
    RackChainLocation? chain,
    String? before,
  }) {
    if (!acceptsDevice(track, device.section, chain: chain)) return;
    _run(
      _deviceCommands.addDevice(
        track,
        device,
        chain: chain,
        index: _indexOf(track, before, device, chain),
      ),
    );
  }

  /// Adds a copy of [preset], as [addDevice] does.
  void addPreset(
    EntityAddress track,
    EntityAddress preset, {
    RackChainLocation? chain,
    String? before,
  }) {
    final device = PresetTree(_registry).presetAt(preset)?.createDevice();
    if (device == null || !acceptsDevice(track, device.section, chain: chain)) {
      return;
    }
    _run(
      _deviceCommands.insertPreset(
        track,
        preset,
        chain: chain,
        index: _indexOf(track, before, device, chain),
      ),
    );
  }

  /// Saves the device called [name] as a new preset. Returns where that is.
  EntityAddress? savePreset(EntityAddress track, String name) {
    if (_deviceAt(track, name) == null) return null;
    final create = _deviceCommands.savePreset(track, name);
    _run(create);
    return create.address;
  }

  void removeDevice(EntityAddress track, String name) {
    if (_deviceAt(track, name) == null) return;
    _run(_deviceCommands.removeDevice(track, name));
  }

  /// Whether [moveDevice] would change anything.
  bool canMoveDevice(
    EntityAddress track,
    String name, {
    RackChainLocation? chain,
    String? before,
  }) => _moveDeviceCommand(track, name, chain, before) != null;

  /// Moves the device called [name] in front of the device [before], or last,
  /// in its section or in [chain] of a MIDI rack.
  void moveDevice(
    EntityAddress track,
    String name, {
    RackChainLocation? chain,
    String? before,
  }) => _run(_moveDeviceCommand(track, name, chain, before));

  /// Renames a device, making [newName] a valid name first. What is wrong with
  /// it when that cannot be done, else `null`.
  DeviceNameProblem? renameDevice(
    EntityAddress track,
    String name,
    String newName,
  ) {
    final device = _deviceAt(track, name);
    if (device == null) return null;
    final valid = NameSlug.of(newName, fallback: name);
    final problem = TrackTree(_registry)
        .checkDeviceName(track, valid, renaming: name);
    if (problem != null) return problem;
    _run(_deviceCommands.renameDevice(track, name, valid));
    return null;
  }

  void setDeviceActive(
    EntityAddress track,
    String name, {
    required bool active,
  }) {
    if (_deviceAt(track, name) == null) return;
    _run(_deviceCommands.setDeviceActive(track, name, active: active));
  }

  /// Puts what [change] makes of the device called [name] in its place.
  ///
  /// Changes in a row with the same [gesture], such as the field being typed in,
  /// are one undo step.
  void changeDevice(
    EntityAddress track,
    String name,
    TrackDevice Function(TrackDevice device) change, {
    Object? gesture,
  }) {
    final device = _deviceAt(track, name);
    if (device == null) return;
    _runGesture(_deviceCommands.changeDevice(track, change(device)), gesture);
  }

  // Helpers -------------------------------------------------------------------

  void _run(RegistryCommand? command) {
    if (command != null) undoScope.run(command);
  }

  /// Runs [command] in the same undo step as the one before it, when that had the
  /// same [gesture].
  void _runGesture(RegistryCommand? command, Object? gesture) {
    if (command == null) return;
    final continues =
        gesture != null &&
        gesture == _gesture &&
        identical(undoScope.lastCommand, _gestureStep) &&
        undoScope.lastEvent == UndoEvent.applied;
    continues ? undoScope.amend(command) : undoScope.run(command);
    _gesture = gesture;
    _gestureStep = undoScope.lastCommand;
  }

  /// Lets the [clipEditor] follow the selected slot and the project.
  void _openClip() {
    final cell = selectedCell;
    // A rename of the track gets here before [live] has the new address. The clip
    // is still the same then.
    if (cell != null && _trackAt(cell.track) == null) return;
    final clip = cell == null ? null : slotIn(cell)?.clip;
    final before = _clipEditor;
    final canEdit = clip != null && RegistryClipEditor.canEdit(_registry, clip);
    if (before != null) {
      if (canEdit && before.address == clip && before.isIn(_registry)) {
        return before.refresh();
      }
      _gridDivision = before.gridDivision;
      _autoExtend = before.autoExtend;
      before.close();
    }
    _clipEditor = canEdit
        ? RegistryClipEditor(
            _registry,
            clip,
            undoScope,
            gridDivision: _gridDivision,
            autoExtend: _autoExtend,
            clipboard: _noteClipboard,
          )
        : null;
  }

  TrackDevice? _deviceAt(EntityAddress track, String name) =>
      TrackTree(_registry).payloadAt(track)?.deviceNamed(name);

  /// The command of [moveDevice], or `null` when it cannot be done or would
  /// change nothing.
  RegistryCommand? _moveDeviceCommand(
    EntityAddress track,
    String name,
    RackChainLocation? chain,
    String? before,
  ) {
    final payload = TrackTree(_registry).payloadAt(track);
    final device = payload?.deviceNamed(name);
    if (payload == null ||
        device == null ||
        before == name ||
        !_deviceCommands.accepts(track, device.section, chain: chain) ||
        // A rack does not go inside itself.
        device.selfAndNested.any((nested) => nested.name == chain?.rack)) {
      return null;
    }
    final others = [
      for (final other in _devicesIn(payload, device.section, chain))
        if (other.name != name) other.name,
    ];
    final index = before == null ? -1 : others.indexOf(before);
    return _deviceCommands.moveDevice(
      track,
      name,
      index < 0 ? others.length : index,
      chain: chain,
    );
  }

  /// The index in front of [before] for a new [device], or `null` for last. A patch
  /// that is an effect there already does not count, because it leaves its place.
  int? _indexOf(
    EntityAddress track,
    String? before,
    TrackDevice device,
    RackChainLocation? chain,
  ) {
    final payload = TrackTree(_registry).payloadAt(track);
    if (payload == null || before == null) return null;
    final patch = PatchEffects.patchOf(device);
    final names = [
      for (final other in _devicesIn(payload, device.section, chain))
        if (patch == null || PatchEffects.patchOf(other) != patch) other.name,
    ];
    final index = names.indexOf(before);
    return index < 0 ? null : index;
  }

  /// The devices in [section] of [payload], or in [chain] of a MIDI rack on it.
  static Iterable<TrackDevice> _devicesIn(
    TrackPayload payload,
    DeviceSection section,
    RackChainLocation? chain,
  ) {
    final rack = chain == null ? null : payload.deviceNamed(chain.rack);
    return rack is MidiRackDevice
        ? rack.chains[chain!.chain].devices
        : payload.devices.where((device) => device.section == section);
  }

  /// Selects the track that was just made at [address].
  void _selectAt(EntityAddress address) {
    if (live.stripAt(address) case final strip?) select(strip);
  }

  Track? _trackAt(EntityAddress track) => TrackTree(_registry).trackAt(track);

  bool _hasSlot(SlotLocation slot) => cellOf(slot) != null;

  /// Whether [slot] is there and its clip too.
  bool _hasClip(SlotLocation slot) {
    final clip = _trackAt(slot.track)?.slotById(slot.slotId)?.clip;
    return clip != null && clipAt(clip) != null;
  }

  bool _exists(EntityAddress track) =>
      TrackTree(_registry).payloadAt(track) != null;

  void _onRegistryChanged() {
    final isChanged = _readProject();
    _openClip();
    if (isChanged) notifyListeners();
  }

  /// Reads the tracks, domains, clips and patches again. Whether they changed.
  bool _readProject() {
    final isLibraryChanged = library.read(_registry);
    final tracks = TrackTree(_registry).all;
    final domains = _entitiesOf(RegistryKinds.domain);
    final clipLengths = {
      for (final address in _entitiesOf(RegistryKinds.clip))
        if (clipAt(address) case final clip?)
          address: (clip.bars, clip.beatsPerBar),
    };
    final effects = PatchEffects(_registry);
    final allPatches = PatchTree(_registry).all;
    final patches = {
      for (final (patch, _) in allPatches) patch: effects.placeOf(patch),
    };
    final patchSources = {
      for (final (patch, payload) in allPatches) patch: ?payload.placement,
    };
    if (!isLibraryChanged &&
        listEquals(tracks, _tracks) &&
        listEquals(domains, _domains) &&
        mapEquals(clipLengths, _clipLengths) &&
        listEquals([...patches.keys], [..._patches.keys]) &&
        mapEquals(patches, _patches) &&
        mapEquals(patchSources, _patchSources)) {
      return false;
    }
    _tracks = tracks;
    _clipLengths = clipLengths;
    _patches = patches;
    _patchSources = patchSources;
    _domains = List.unmodifiable(domains);
    return true;
  }

  List<EntityAddress> _entitiesOf(String kind) => [
    for (final (address, node) in _registry.nodesOfKind(kind))
      if (node is RegistryEntity) address,
  ];

  @override
  void dispose() {
    // Its notes have nowhere to go any more.
    live.recorder.abandon();
    _registry.removeListener(_onRegistryChanged);
    _clipEditor?.dispose();
    undoScope.dispose();
    super.dispose();
  }
}
