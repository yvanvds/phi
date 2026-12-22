import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:path/path.dart' as p;
import 'package:yse/dsp.dart' show SampleBuffer;
import 'package:yse/yse.dart';

import '../../domain/patcher/display/patch_grid_meter_reading.dart';
import '../../domain/patcher/display/patch_meter_reading.dart';
import '../../domain/patcher/display/patch_plot_axis.dart';
import '../../domain/patcher/display/patch_plot_frame.dart';
import '../../domain/patcher/display/patch_plot_subplot.dart';
import '../../domain/patcher/display/patch_scope_trace.dart';
import '../../domain/patcher/display/patch_signal_number_reading.dart';
import '../../domain/patcher/display/patch_spectrum_frame.dart';
import '../../domain/patcher/display/patch_waveform_mode.dart';
import '../../domain/patcher/display/patch_waveform_rescan.dart';
import '../../domain/patcher/display/patch_waveform_view.dart';
import '../../domain/patcher/patch_boundary.dart';
import '../../domain/patcher/patch_containers.dart';
import '../../domain/patcher/patch_file_path.dart';
import '../../domain/patcher/patch_port_kind.dart';
import 'patch_clock.dart';
import 'patch_connect_result.dart';
import 'patch_file_scope.dart';
import 'patch_object_descriptor.dart';
import 'patch_param_rest.dart';
import 'patcher_gateway.dart';
import 'patcher_graph_snapshot.dart';
import 'patcher_insert_source.dart';
import 'patcher_node_snapshot.dart';
import 'real_materialised_synth.dart' show MixBusResolver;
import 'real_patch_clock.dart';

/// Production [PatcherGateway] that forwards every call to `package:yse`'s
/// `Patcher` and `Sound.fromPatcher`.
///
/// Owns one [_PatcherInstance] per open `patch.` entity, keyed by the id
/// [createInstance] hands out; each holds its native [Patcher], its handle
/// table, and at most one [Sound] mounting it on a mix bus. The
/// [MixBusResolver] seam — supplied by the engine, defaulting to the master
/// bus — turns a mix-bus channel id into the live [Channel] a
/// `Sound.fromPatcher` attaches to, exactly as [RealSynthGateway] does.
///
/// Also a [PatcherInsertSource] (issue #225): the fx gateway borrows a patch's
/// live native [Patcher] from it to build a `DspObject.patcherInsert`, keyed by
/// the same instance id.
///
/// Installs a `Patcher.pathResolver` on every instance (issue #566), so the
/// files a patch reads and writes land in [fileFolder] (the open project's
/// `files/` folder) or, for a tutorial, in [scratchFileFolder] — never wherever
/// Phi happened to be started from. See [PatchFilePath] for the name rules.
///
/// Requires the engine library (`libyse.dll` / `libyse.so`) discoverable at runtime — see README.md.
class RealPatcherGateway implements PatcherGateway, PatcherInsertSource {
  /// [scratchFileFolder] is where a [PatchFileScope.scratch] instance's files
  /// go ([defaultScratchFileFolder] when omitted). [log] receives the line
  /// written when a file name is refused (the engine log by default).
  /// [audioPeriod] answers how often the audio thread runs, zero when it does
  /// not (the open device's by default); tests that render from another
  /// isolate give their own.
  RealPatcherGateway({
    MixBusResolver? busResolver,
    String? scratchFileFolder,
    void Function(String message)? log,
    Duration Function()? clock,
    Duration Function()? audioPeriod,
  }) : _busResolver = busResolver ?? _masterBus,
       scratchFileFolder = scratchFileFolder ?? defaultScratchFileFolder(),
       _log = log ?? _engineLog,
       _clock = clock ?? _monotonicClock(),
       _audioPeriod = audioPeriod ?? _devicePeriod;

  static Channel? _masterBus(int _) => null;

  static void _engineLog(String message) => Log.instance.sendMessage(message);

  /// The scratch folder tutorials write in when none is given: `phi-tutorial-
  /// files` in the system's temporary folder, shared by every run.
  static String defaultScratchFileFolder() =>
      p.join(Directory.systemTemp.path, 'phi-tutorial-files');

  final MixBusResolver _busResolver;
  final void Function(String message) _log;

  /// The running time that paces the scans of a long `~waveform` buffer being
  /// written; tests give their own.
  final Duration Function() _clock;

  /// The time between two audio callbacks, or zero when no audio thread runs
  /// (an offline session, or no device open).
  final Duration Function() _audioPeriod;

  static Duration _devicePeriod() {
    final rate = System.instance.activeSampleRate;
    final frames = System.instance.activeBufferSize;
    if (rate <= 0 || frames <= 0) return Duration.zero;
    return Duration(microseconds: (frames * 1e6 / rate).ceil());
  }

  static Duration Function() _monotonicClock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  /// Where the files of a [PatchFileScope.scratch] instance (a tutorial) live.
  final String scratchFileFolder;

  String? _fileFolder;

  @override
  String? get fileFolder => _fileFolder;

  @override
  set fileFolder(String? folder) {
    if (folder == _fileFolder) return;
    _fileFolder = folder;
    for (final inst in _instances.values) {
      if (inst.files == PatchFileScope.project) _moveFiles(inst);
    }
  }

  /// Point [inst] at the folder that was just set.
  ///
  /// A project switch sets the folder first and closes the old project's
  /// patches after it, in the same turn. A request the engine has not asked
  /// about yet would then be answered with the new project's folder, or
  /// refused when there is none. So a patch with requests in flight moves one
  /// turn later, and only if it is still open (issue #611).
  void _moveFiles(_PatcherInstance inst) {
    if (inst.patcher.fileRequestsInFlight == 0) {
      _installResolver(inst);
      return;
    }
    Timer.run(() {
      if (inst.isOpen) _installResolver(inst);
    });
  }

  @override
  String? fileFolderOf(int instanceId) {
    final inst = _instances[instanceId];
    return inst == null ? null : _folderOf(inst);
  }

  String? _folderOf(_PatcherInstance inst) => switch (inst.files) {
    PatchFileScope.project => _fileFolder,
    PatchFileScope.scratch => scratchFileFolder,
  };

  /// Point [inst]'s path resolver at the folder its scope names, or remove it
  /// (the engine's own rules) when that folder is unset.
  ///
  /// A fresh native patcher has no resolver, and `System.close()` removes every
  /// one, so this runs for every instance [createInstance] makes — the ones
  /// rebuilt after an audio-session restart included.
  void _installResolver(_PatcherInstance inst) {
    final folder = _folderOf(inst);
    try {
      inst.patcher.pathResolver = folder == null
          ? null
          : (request) => _resolveFile(folder, request);
    } on YseException catch (e) {
      // The engine kept the previous resolver. The patch still opens; its
      // files follow whatever rules were in place, and the log says so.
      _log('patcher: could not set the folder for patch files ($folder): $e');
    }
  }

  /// Answer one file request from a patch: the path inside [folder] its name
  /// stands for, or `null` (refused, with a log line) when the name is absolute
  /// or leaves [folder]. A write first creates the folders the path needs.
  ///
  /// One absolute name is taken: see [_savedClipPath].
  Future<String?> _resolveFile(
    String folder,
    PatcherFileRequest request,
  ) async {
    final path =
        PatchFilePath.resolve(folder, request.name) ??
        _savedClipPath(folder, request);
    if (path == null) {
      _log(
        'patcher: ${request.objectType} may not ${request.access.name} '
        '"${request.name}": a patch file name must be relative and stay '
        'inside $folder',
      );
      return null;
    }
    if (request.access == PatcherFileAccess.write) {
      await Directory(p.dirname(path)).create(recursive: true);
    }
    return path;
  }

  /// The path of a `~playlist` clip saved under yse 0.3.0, or `null` when
  /// [request] is anything else.
  ///
  /// That version saved the path the resolver had answered, and opened it on
  /// load without asking. Since yse 0.4.0 a clip is saved under the name the
  /// patch gave, and every saved one goes through the resolver (issue #668).
  /// So an older patch asks for an absolute path, which is fine to read as
  /// long as it lies inside [folder].
  static String? _savedClipPath(String folder, PatcherFileRequest request) =>
      request.objectType == Obj.dPlaylist &&
          request.access == PatcherFileAccess.read &&
          p.isAbsolute(request.name) &&
          p.isWithin(folder, request.name)
      ? p.normalize(request.name)
      : null;

  final Map<int, _PatcherInstance> _instances = {};
  int _nextInstanceId = 1;

  _PatcherInstance _inst(int instanceId) {
    final inst = _instances[instanceId];
    if (inst == null) {
      throw StateError('RealPatcherGateway: unknown instance $instanceId');
    }
    return inst;
  }

  @override
  int createInstance({
    String name = '',
    PatchFileScope files = PatchFileScope.project,
  }) {
    _settleClosing();
    final id = _nextInstanceId++;
    // [name] is the engine-direct bus name (the kind-stripped `patch.` entity
    // address): naming the native patcher publishes its `.s` / `.r` slots at
    // `patcher.<name>.<slot>` (issues #318, #444). An empty name leaves the
    // engine's auto-generated `patcher_<N>`, which phi never addresses.
    final inst = _PatcherInstance(
      Patcher(mainOutputs: 2, name: nativeNameFor(name)),
      files,
    );
    _instances[id] = inst;
    _installResolver(inst);
    return id;
  }

  @override
  int get maxInstanceNameLength => Patcher.maxNameLength;

  /// The name handed to `Patcher(name: ...)` for bus name [name], or `null`
  /// for an anonymous (auto-named) patcher.
  ///
  /// The engine refuses names over [Patcher.maxNameLength] by throwing, but a
  /// valid project address can be longer (issue #452). Such a patch falls
  /// back to anonymous rather than failing to open at all; the reconciler
  /// checks [maxInstanceNameLength] and surfaces it as a notice.
  static String? nativeNameFor(String name) {
    if (name.isEmpty || name.length > Patcher.maxNameLength) return null;
    return name;
  }

  /// The objects whose saved contents belong to their name, not to the object:
  /// all of one name in one patch share them.
  static const Set<String> _namedStoreTypes = {
    Obj.gColl,
    Obj.gDict,
    Obj.gArray,
  };

  @override
  void renameInstance(int instanceId, String name) {
    final inst = _inst(instanceId);
    _settleClosing();
    // The engine renames a patcher while it plays, but the new name starts with
    // empty stores unless somebody already holds them. So a second, silent
    // patcher opens the saved contents under the new name first, and lets go
    // once the renamed one has joined them.
    final stores = _namedStoresOf(inst);
    final nativeName = nativeNameFor(name);
    if (stores.isEmpty) {
      inst.patcher.name = nativeName;
      return;
    }
    final carrier = Patcher(name: nativeName ?? _autoNameOf(inst.patcher));
    try {
      carrier.parseJson(jsonEncode(stores));
      inst.patcher.name = nativeName;
    } finally {
      carrier.dispose();
    }
  }

  /// The name the engine gives [patcher] when it has none of its own. Asking
  /// empties its named stores.
  static String _autoNameOf(Patcher patcher) {
    final name = patcher.name;
    patcher.name = null;
    final auto = patcher.name;
    patcher.name = name;
    return auto;
  }

  /// The records of [inst]'s dump that hold named contents, without cables or
  /// container, so they load on their own.
  static Map<String, Object?> _namedStoresOf(_PatcherInstance inst) {
    final dump = jsonDecode(inst.patcher.dumpJson());
    if (dump is! Map) return const {};
    return {
      for (final MapEntry(:key, value: record) in dump.entries)
        if (record is Map &&
            _namedStoreTypes.contains(record['type']) &&
            record['state'] != null)
          key as String: {
            for (final field in const ['ID', 'type', 'parms', 'state'])
              field: record[field],
          },
    };
  }

  /// The instances that left [_instances] but whose patcher is not gone yet,
  /// each with the future that completes when it is. It is still played by the
  /// audio thread (issue #675) or has file requests in flight (issue #611).
  final Map<_PatcherInstance, Future<void>> _closing = {};

  @override
  void disposeInstance(int instanceId) {
    final inst = _instances.remove(instanceId);
    if (inst != null) _close(inst);
  }

  void _close(_PatcherInstance inst) {
    inst.letGo();
    if (inst.patcher.isMounted && _audioPeriod() > Duration.zero) {
      _track(inst, _closeWhenSilent(inst));
    } else {
      _closeSilent(inst);
    }
  }

  /// Close [inst], which no audio thread renders: now, or once its file
  /// requests are finished.
  void _closeSilent(_PatcherInstance inst) {
    final closed = inst.close();
    if (closed != null) _track(inst, closed);
  }

  void _track(_PatcherInstance inst, Future<void> closed) {
    _closing[inst] = closed.whenComplete(() {
      // Not returned: it is this very future, which would wait for itself.
      unawaited(_closing.remove(inst));
    });
  }

  /// How long a closing patch may keep being rendered before it is closed
  /// anyway. The engine lets go of it within a few audio callbacks.
  static const Duration _silenceTimeout = Duration(seconds: 5);

  /// Keep [inst] until the audio thread has let go of it, then close it.
  ///
  /// Disposing the patcher sooner only detaches it: the engine keeps the graph
  /// with all its named stores, and nothing on this side can tell any more
  /// when they are gone ([_settleClosing]).
  Future<void> _closeWhenSilent(_PatcherInstance inst) async {
    final waited = Stopwatch()..start();
    while (inst.patcher.isMounted && waited.elapsed < _silenceTimeout) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    await inst.close();
  }

  /// Make sure no closed patch still holds the names a new one may use (issue
  /// #675).
  ///
  /// A `.coll`, `.dict`, `.array` or `.value` is shared by every patch of the
  /// same name, and a `~buffer` by every patch there is. One that joins an
  /// existing store takes over its contents instead of its own saved ones. A
  /// patch that was sounding lives on until the audio thread has let go of it,
  /// which takes a few audio callbacks, so wait for that here: a project
  /// switch closes the old patches and opens the new ones in one turn.
  ///
  /// Only a patch opened right after a sounding one closed waits, about three
  /// [_audioPeriod]s. The wait is bounded, for a device that stalled.
  void _settleClosing() {
    if (_closing.isEmpty) return;
    bool rendering() => _closing.keys.any((inst) => inst.patcher.isMounted);
    final period = _audioPeriod();
    if (period > Duration.zero && rendering()) {
      final limit = period * 6 + const Duration(milliseconds: 100);
      final waited = Stopwatch()..start();
      // One update per audio callback: the engine takes a step for each, and
      // more would count as callbacks the device missed.
      var nextUpdate = Duration.zero;
      while (rendering() && waited.elapsed < limit) {
        if (waited.elapsed >= nextUpdate) {
          System.instance.update();
          nextUpdate = waited.elapsed + period;
        }
        sleep(const Duration(milliseconds: 1));
      }
    }
    // Frees every patcher that is silent now and has no file to finish. The
    // others give up their name, which leaves only a `~buffer` shared.
    for (final inst in _closing.keys.toList()) {
      unawaited(inst.close());
    }
  }

  @override
  int get fileRequestsInFlight {
    var count = 0;
    for (final inst in _instances.values.followedBy(_closing.keys)) {
      count += inst.patcher.fileRequestsInFlight;
    }
    return count;
  }

  @override
  Future<void>? closeAll() {
    // The session closes next and takes the sounds with it, so only the files
    // are worth waiting for. Nor does a new patch need the names.
    final waiting = <Future<void>>[];
    for (final inst in [..._closing.keys, ..._instances.values]) {
      final closed = inst.close(keepName: true);
      if (closed == null) {
        unawaited(_closing.remove(inst));
        continue;
      }
      waiting.add(closed);
      if (!_closing.containsKey(inst)) _track(inst, closed);
    }
    _instances.clear();
    return waiting.isEmpty ? null : Future.wait(waiting);
  }

  @override
  void disposeAll() {
    final lost = fileRequestsInFlight;
    if (lost > 0) {
      _log('patcher: $lost unfinished file request(s) lost with their patches');
    }
    for (final inst in [..._instances.values, ..._closing.keys]) {
      inst.dispose();
    }
    _instances.clear();
    _closing.clear();
  }

  @override
  int createObject(int instanceId, String type, {String args = ''}) {
    final inst = _inst(instanceId);
    final h = inst.patcher.createObject(type, args: args);
    final id = h.id;
    if (id == null) {
      throw StateError('RealPatcherGateway: "$type" was created without an id');
    }
    inst.handles[id] = h;
    return id;
  }

  @override
  void deleteObject(int instanceId, int handleId) {
    final inst = _inst(instanceId);
    final h = inst.handles[handleId];
    if (h == null) return;
    // Deleting a subpatch deletes its contents with it (yse 0.2.0), and so
    // does deleting a ~pfft or a ~poly (issues #608, #622), so their handles
    // would dangle: drop them from the table first.
    if (PatchContainers.isContainer(h.type)) {
      for (final id in _descendantsOf(inst, h)) {
        inst.handles.remove(id);
      }
    }
    inst.handles.remove(handleId);
    inst.waveforms.remove(handleId);
    inst.patcher.deleteObject(h);
  }

  /// The handle ids of every object inside [box], at any depth.
  List<int> _descendantsOf(_PatcherInstance inst, PHandle box) {
    final out = <int>[];
    for (final MapEntry(key: id, value: h) in inst.handles.entries) {
      if (_isInside(h, box)) out.add(id);
    }
    return out;
  }

  static bool _isInside(PHandle h, PHandle box) {
    for (var c = h.container; c != null; c = c.container) {
      if (c == box) return true;
    }
    return false;
  }

  @override
  void setContainer(int instanceId, int handleId, int? containerHandleId) {
    final inst = _inst(instanceId);
    final h = inst.handles[handleId];
    if (h == null) return;
    final box = containerHandleId == null
        ? null
        : inst.handles[containerHandleId];
    inst.patcher.setContainer(h, box);
  }

  @override
  PatchConnectResult connect(
    int instanceId, {
    required int fromHandleId,
    required int outlet,
    required int toHandleId,
    required int inlet,
  }) {
    final inst = _inst(instanceId);
    final from = inst.handles[fromHandleId];
    final to = inst.handles[toHandleId];
    if (from == null || to == null) return PatchConnectResult.invalidPin;
    return _connectResult(
      inst.patcher.connect(from, outlet: outlet, to: to, inlet: inlet),
    );
  }

  static PatchConnectResult _connectResult(PatcherConnectResult r) =>
      switch (r) {
        PatcherConnectResult.ok => PatchConnectResult.ok,
        PatcherConnectResult.duplicate => PatchConnectResult.duplicate,
        PatcherConnectResult.linkTarget => PatchConnectResult.linkTarget,
        PatcherConnectResult.linkOccupied => PatchConnectResult.linkOccupied,
        PatcherConnectResult.signalLoop => PatchConnectResult.signalLoop,
        PatcherConnectResult.polyBoundary => PatchConnectResult.polyBoundary,
        PatcherConnectResult.pfftBoundary => PatchConnectResult.pfftBoundary,
        PatcherConnectResult.invalidPin => PatchConnectResult.invalidPin,
        PatcherConnectResult.notInitialized ||
        PatcherConnectResult.invalidHandle ||
        PatcherConnectResult.foreignHandle ||
        PatcherConnectResult.error => PatchConnectResult.failed,
      };

  @override
  void disconnect(
    int instanceId, {
    required int fromHandleId,
    required int outlet,
    required int toHandleId,
    required int inlet,
  }) {
    final inst = _inst(instanceId);
    final from = inst.handles[fromHandleId];
    final to = inst.handles[toHandleId];
    if (from == null || to == null) return;
    inst.patcher.disconnect(from, outlet: outlet, to: to, inlet: inlet);
  }

  @override
  PatcherNodeSnapshot inspect(int instanceId, int handleId) {
    final inst = _inst(instanceId);
    return _snapshotOf(inst, inst.handles[handleId]!);
  }

  /// Port topology of one native [PHandle] — shared by [inspect] and
  /// [enumerate]. A subpatch has no pins of its own (`inputs` / `outputs`
  /// answer 0), so its topology is read from its boundary objects.
  PatcherNodeSnapshot _snapshotOf(_PatcherInstance inst, PHandle h) {
    if (h.type == Obj.patcher) return _subpatchSnapshotOf(inst, h);
    return _objectSnapshotOf(h);
  }

  PatcherNodeSnapshot _objectSnapshotOf(PHandle h) => PatcherNodeSnapshot(
    inputs: h.inputs,
    outputs: h.outputs,
    inputKinds: [
      for (var i = 0; i < h.inputs; i++)
        h.isDspInput(i) ? PatchPortKind.audio : PatchPortKind.control,
    ],
    outputKinds: [for (var i = 0; i < h.outputs; i++) _outputKind(h, i)],
  );

  /// A link outlet reports a buffer too, so it is asked about first.
  static PatchPortKind _outputKind(PHandle h, int pin) {
    if (h.isLinkOutput(pin)) return PatchPortKind.link;
    return h.outputDataType(pin) == OutType.buffer
        ? PatchPortKind.audio
        : PatchPortKind.control;
  }

  /// A subpatch's pins: the counts the engine reports, and per pin the kind of
  /// the boundary object claiming it — audio for a `~inlet` / `~outlet`,
  /// control for a `.inlet` / `.outlet` and for an index nothing claims.
  PatcherNodeSnapshot _subpatchSnapshotOf(_PatcherInstance inst, PHandle box) {
    final inputs = box.subpatcherInlets;
    final outputs = box.subpatcherOutlets;
    final inputKinds = List.filled(inputs, PatchPortKind.control);
    final outputKinds = List.filled(outputs, PatchPortKind.control);
    for (final h in inst.handles.values) {
      final type = h.type;
      final isInlet = type == Obj.dInlet || type == Obj.gInlet;
      final isOutlet = type == Obj.dOutlet || type == Obj.gOutlet;
      if (!isInlet && !isOutlet) continue;
      if (h.container != box) continue;
      final index = PatchBoundary.indexOf(h.params);
      final kind = type == Obj.dInlet || type == Obj.dOutlet
          ? PatchPortKind.audio
          : PatchPortKind.control;
      if (isInlet && index < inputs) inputKinds[index] = kind;
      if (isOutlet && index < outputs) outputKinds[index] = kind;
    }
    return PatcherNodeSnapshot(
      inputs: inputs,
      outputs: outputs,
      inputKinds: inputKinds,
      outputKinds: outputKinds,
    );
  }

  @override
  PatcherGraphSnapshot enumerate(int instanceId) {
    final inst = _inst(instanceId);
    final objects = <PatcherObjectSnapshot>[];
    final connections = <PatcherConnectionSnapshot>[];
    // Iterate the table's entries: the key is the handle's id, so no
    // nullable re-read of `PHandle.id` is needed.
    for (final MapEntry(key: handleId, value: h) in inst.handles.entries) {
      objects.add(
        PatcherObjectSnapshot(
          handleId: handleId,
          type: h.type,
          args: h.params,
          position: _positionOf(h),
          ports: _snapshotOf(inst, h),
          container: h.container?.id,
        ),
      );
      // Read every connection leaving each outlet — the native side is the
      // source of truth for the loaded graph's topology.
      for (var outlet = 0; outlet < h.outputs; outlet++) {
        final count = h.connectionCount(outlet);
        for (var c = 0; c < count; c++) {
          // `null` is the engine's "nothing here" sentinel (yse 0.2.0); IDs
          // are 0-based, so 0 is a real target.
          final toHandleId = h.connectionTargetId(outlet, c);
          final inlet = h.connectionTargetInlet(outlet, c);
          if (toHandleId == null || inlet == null) continue;
          connections.add(
            PatcherConnectionSnapshot(
              fromHandleId: handleId,
              outlet: outlet,
              toHandleId: toHandleId,
              inlet: inlet,
            ),
          );
        }
      }
    }
    return PatcherGraphSnapshot(objects: objects, connections: connections);
  }

  @override
  void setNodePosition(int instanceId, int handleId, Offset position) {
    final h = _inst(instanceId).handles[handleId];
    if (h == null) return;
    h
      ..setGuiProperty('x', position.dx.toString())
      ..setGuiProperty('y', position.dy.toString());
  }

  @override
  Offset? getNodePosition(int instanceId, int handleId) {
    final h = _inst(instanceId).handles[handleId];
    if (h == null) return null;
    return _positionOf(h);
  }

  @override
  void setGuiProperty(int instanceId, int handleId, String key, String value) {
    _inst(instanceId).handles[handleId]?.setGuiProperty(key, value);
  }

  @override
  String guiProperty(int instanceId, int handleId, String key) =>
      _inst(instanceId).handles[handleId]?.getGuiProperty(key) ?? '';

  /// The stored `(x, y)` of one native [PHandle], or `null` when either
  /// coordinate is missing or malformed — shared by [getNodePosition] and
  /// [enumerate].
  Offset? _positionOf(PHandle h) {
    final x = double.tryParse(h.getGuiProperty('x'));
    final y = double.tryParse(h.getGuiProperty('y'));
    if (x == null || y == null) return null;
    return Offset(x, y);
  }

  @override
  void sendFloat(int instanceId, int handleId, int inlet, double value) {
    _inst(instanceId).handles[handleId]?.sendFloat(inlet, value);
  }

  @override
  void sendInt(int instanceId, int handleId, int inlet, int value) {
    _inst(instanceId).handles[handleId]?.sendInt(inlet, value);
  }

  @override
  void sendBang(int instanceId, int handleId, int inlet) {
    _inst(instanceId).handles[handleId]?.sendBang(inlet);
  }

  @override
  String guiValue(int instanceId, int handleId) =>
      _inst(instanceId).handles[handleId]?.guiValue ?? '';

  @override
  void sendList(int instanceId, int handleId, int inlet, String list) {
    _inst(instanceId).handles[handleId]?.sendList(inlet, list);
  }

  @override
  void sendMessage(int instanceId, int handleId, int inlet, String message) {
    // yse has no separate selector call: a list whose first token is a symbol
    // is dispatched by that selector (the wrapper's own `setGuiValueAt` sends
    // `set <i> <v>` exactly this way).
    _inst(instanceId).handles[handleId]?.sendList(inlet, message);
  }

  @override
  int guiValueCount(int instanceId, int handleId) =>
      _inst(instanceId).handles[handleId]?.guiValueCount ?? 0;

  @override
  String guiValueAt(int instanceId, int handleId, int index) {
    if (index < 0) return '';
    return _inst(instanceId).handles[handleId]?.guiValueAt(index) ?? '';
  }

  @override
  bool guiValueIsSettable(int instanceId, int handleId) =>
      _inst(instanceId).handles[handleId]?.guiValueIsSettable ?? false;

  @override
  bool restoreGuiValue(int instanceId, int handleId, String state) {
    final h = _inst(instanceId).handles[handleId];
    // The wrapper throws on an unsettable object; the gateway answers false
    // instead, so a body never has to guard an engine exception.
    if (h == null || !h.guiValueIsSettable) return false;
    h.restoreGuiValue(state);
    return true;
  }

  @override
  bool setGuiValueAt(int instanceId, int handleId, int index, String value) {
    final h = _inst(instanceId).handles[handleId];
    if (h == null || !h.guiValueIsSettable) return false;
    if (index < 0 || index >= h.guiValueCount) return false;
    h.setGuiValueAt(index, value);
    return true;
  }

  // ─── display objects (issue #571) ────────────────────────────────────

  /// [handleId]'s handle when it is an object of [type], else null — the
  /// wrapper's readers throw on another type, the gateway answers null.
  PHandle? _display(int instanceId, int handleId, String type) {
    final h = _inst(instanceId).handles[handleId];
    return h != null && h.type == type ? h : null;
  }

  static PatchMeterReading _meter(MeterState m) =>
      PatchMeterReading(level: m.level, heldPeak: m.heldPeak, clip: m.clip);

  @override
  PatchMeterReading? readMeter(int instanceId, int handleId) {
    final h = _display(instanceId, handleId, Obj.dMeter);
    return h == null ? null : _meter(h.readMeter());
  }

  @override
  PatchMeterReading? readLevelMeter(int instanceId, int handleId) {
    final h = _display(instanceId, handleId, Obj.dLevelmeter);
    return h == null ? null : _meter(h.readLevelMeter());
  }

  @override
  PatchGridMeterReading? readGridMeter(int instanceId, int handleId) {
    final h = _display(instanceId, handleId, Obj.dGridmeter);
    if (h == null) return null;
    final g = h.readGridMeter();
    return PatchGridMeterReading(levels: g.levels, muted: g.muted);
  }

  @override
  PatchSignalNumberReading? readSignalNumber(int instanceId, int handleId) {
    final h = _display(instanceId, handleId, Obj.dNumber);
    if (h == null) return null;
    final n = h.readSignalNumber();
    return PatchSignalNumberReading(
      value: n.value,
      monitoring: n.monitoring,
      canOutput: n.canOutput,
      canMonitor: n.canMonitor,
    );
  }

  @override
  PatchScopeTrace? readScope(int instanceId, int handleId) {
    final h = _display(instanceId, handleId, Obj.dScope);
    if (h == null) return null;
    final t = h.readScope();
    return PatchScopeTrace(
      xy: t.mode == ScopeMode.xy,
      traceNumber: t.traceNumber,
      first: t.first,
      second: t.second,
    );
  }

  @override
  PatchSpectrumFrame? readSpectrum(int instanceId, int handleId) {
    final h = _display(instanceId, handleId, Obj.dSpectroscope);
    if (h == null) return null;
    final f = h.readSpectrum();
    return PatchSpectrumFrame(
      phase: f.mode == SpectrumMode.phase,
      fftSize: f.fftSize,
      frameNumber: f.frameNumber,
      sampleRate: f.sampleRate,
      bins: f.bins,
    );
  }

  static PatchPlotAxis _axis(PlotAxis a) =>
      PatchPlotAxis(start: a.start, end: a.end, log: a.scale == PlotScale.log);

  @override
  double get sampleRate => System.instance.sessionSampleRate;

  @override
  PatchPlotFrame? readPlot(int instanceId, int handleId) {
    final h = _display(instanceId, handleId, Obj.dPlot);
    if (h == null) return null;
    final f = h.readPlot();
    return PatchPlotFrame(
      points: f.points,
      frameNumber: f.frameNumber,
      subplots: [
        for (final s in f.subplots)
          PatchPlotSubplot(
            domain: _axis(s.domain),
            range: _axis(s.range),
            xOrigin: s.xOrigin,
            yOrigin: s.yOrigin,
            decibels: s.filter == PlotFilter.atodb,
            values: s.values,
          ),
      ],
    );
  }

  @override
  PatchWaveformView? readWaveform(int instanceId, int handleId) {
    final inst = _inst(instanceId);
    final h = _display(instanceId, handleId, Obj.dWaveform);
    if (h == null) return null;
    final w = h.readWaveform();
    final buffer = w.bufferId == 0 ? null : SampleBuffer.findById(w.bufferId);
    try {
      // Both counts before the columns: a write made while they are read then
      // shows as a difference on the next poll.
      final version = buffer?.version ?? 0;
      final writes = buffer?.writes ?? 0;
      final now = _clock();
      final read = inst.waveforms[handleId];
      final last = read?.view;
      final samePart =
          last != null &&
          last.bufferId == w.bufferId &&
          last.bufferVersion == version &&
          last.channel == w.channel &&
          last.displayStart == w.displayStart &&
          last.displayLength == w.displayLength;
      // Written in place since (`~record`, `~poke`, a stroke drawn), the
      // columns are read again, a long part no more often than its scans may
      // run. Until then the view keeps the old columns and their write count,
      // so a later poll still sees the difference.
      final sameColumns =
          samePart &&
          (last.bufferWrites == writes ||
              buffer == null ||
              now - read!.at <
                  PatchWaveformRescan.interval(_shownSamples(w, buffer)));
      if (sameColumns && last.changeNumber == w.changeNumber) return last;
      // The columns of the part shown — read again only when that part or the
      // buffer moved or was written, since a long buffer takes a while
      // to scan; a selection dragged across the view reuses them.
      final peaks = sameColumns
          ? (minima: last.minima, maxima: last.maxima)
          : buffer == null
          ? (minima: Float32List(0), maxima: Float32List(0))
          : buffer.peaksMs(
              w.channel > 0 ? w.channel - 1 : 0,
              buckets: PatchWaveformView.columns,
              startMs: w.displayStart,
              lengthMs: w.displayLength,
            );
      final view = PatchWaveformView(
        changeNumber: w.changeNumber,
        bufferId: w.bufferId,
        bufferVersion: version,
        bufferWrites: sameColumns ? last.bufferWrites : writes,
        bufferLengthMs: buffer?.lengthMs ?? 0,
        channel: w.channel,
        displayStart: w.displayStart,
        displayLength: w.displayLength,
        selectionStart: w.selectionStart,
        selectionEnd: w.selectionEnd,
        lineMs: _lineMs(w, buffer),
        mode: _waveformMode(w.mode),
        verticalZoom: w.verticalZoom,
        verticalOffset: w.verticalOffset,
        minima: peaks.minima,
        maxima: peaks.maxima,
      );
      inst.waveforms[handleId] = (view: view, at: sameColumns ? read!.at : now);
      return view;
    } finally {
      // A found handle is a share of the buffer, not the buffer: disposing it
      // frees no samples.
      buffer?.dispose();
    }
  }

  /// How many samples of [buffer] the part [w] shows holds: what reading its
  /// columns scans.
  static int _shownSamples(WaveformViewState w, SampleBuffer buffer) {
    final perMs = buffer.sampleRate / 1000;
    final rest = buffer.frames - (w.displayStart * perMs).round();
    final shown = w.displayLength > 0
        ? math.min(rest, (w.displayLength * perMs).round())
        : rest;
    return math.max(0, shown);
  }

  /// A `~waveform`'s play line in milliseconds, from whatever unit the view
  /// counts it in; negative (hidden) stays negative.
  static double _lineMs(WaveformViewState w, SampleBuffer? buffer) {
    if (w.line < 0) return w.line;
    return switch (w.unit) {
      WaveformUnit.ms => w.line,
      WaveformUnit.samples =>
        buffer == null || buffer.sampleRate <= 0
            ? -1
            : w.line / buffer.sampleRate * 1000,
      WaveformUnit.phase => w.line * (buffer?.lengthMs ?? 0),
      // Counted in beats at the view's tempo.
      WaveformUnit.bpm => w.bpm <= 0 ? -1 : w.line * 60000 / w.bpm,
    };
  }

  static PatchWaveformMode _waveformMode(WaveformMode m) => switch (m) {
    WaveformMode.none => PatchWaveformMode.none,
    WaveformMode.select => PatchWaveformMode.select,
    WaveformMode.loop => PatchWaveformMode.loop,
    WaveformMode.move => PatchWaveformMode.move,
    WaveformMode.draw => PatchWaveformMode.draw,
  };

  @override
  void setParams(int instanceId, int handleId, String args) {
    _inst(instanceId).handles[handleId]?.setParams(args);
  }

  @override
  bool passBang(int instanceId, String to) =>
      _inst(instanceId).patcher.passBang(to);

  @override
  bool passInt(int instanceId, int value, String to) =>
      _inst(instanceId).patcher.passInt(value, to);

  @override
  bool passFloat(int instanceId, double value, String to) =>
      _inst(instanceId).patcher.passFloat(value, to);

  @override
  bool passString(int instanceId, String value, String to) =>
      _inst(instanceId).patcher.passString(value, to);

  @override
  void mountAsSource(int instanceId, {int? busChannelId, double volume = 1.0}) {
    final inst = _inst(instanceId);
    inst.unmount();
    final bus = busChannelId == null ? null : _busResolver(busChannelId);
    // At the default spread of 0 the engine pans both channels of a patch to
    // the centre, so left and right would come out summed on both sides. At 1
    // they go to the left and the right output alone, at full level. The √½
    // is the pan law's, which every centred mono source gets (issue #710).
    inst.mounted =
        Sound.fromPatcher(
            inst.patcher,
            channel: bus,
            volume: volume * math.sqrt1_2,
          )
          ..spread = 1
          ..play();
  }

  @override
  void unmountSource(int instanceId) => _inst(instanceId).unmount();

  /// Whether [instanceId] is mounted and its [Sound] is ready, so that the
  /// next rendered block carries its output.
  ///
  /// libyse finishes setting a new sound up on a worker thread, in wall-clock
  /// time. A live device renders in real time, so the delay is never heard.
  /// An offline session can render hundreds of blocks in the few milliseconds
  /// that takes, all before the sound joins the mix. Tests that measure an
  /// offline render wait on this first (issue #525).
  bool isSourceReady(int instanceId) =>
      _instances[instanceId]?.mounted?.isReady ?? false;

  @override
  Patcher? patcherFor(int patchInstanceId) =>
      _instances[patchInstanceId]?.patcher;

  @override
  String dumpJson(int instanceId) => _inst(instanceId).patcher.dumpJson();

  @override
  Map<String, Object?>? objectState(int instanceId, int handleId) {
    // libYSE's dump is one record per object, `"object <n>": {"ID": ...}`,
    // with its saved contents nested under `state` when it has any.
    final dump = jsonDecode(dumpJson(instanceId));
    if (dump is! Map) return null;
    for (final record in dump.values) {
      if (record is! Map || record['ID'] != handleId) continue;
      final state = record['state'];
      return state is Map ? state.cast<String, Object?>() : null;
    }
    return null;
  }

  @override
  int parseJson(int instanceId, String content) {
    final inst = _inst(instanceId);
    inst.patcher.parseJson(content);
    // Rebuild the handle table — ids may have shifted across parse.
    inst.handles.clear();
    for (var i = 0; i < inst.patcher.objects; i++) {
      final h = inst.patcher.getHandleAt(i);
      final id = h.id;
      if (id != null) inst.handles[id] = h;
    }
    var restored = 0;
    for (final h in inst.handles.values) {
      for (var outlet = 0; outlet < h.outputs; outlet++) {
        restored += h.connectionCount(outlet);
      }
    }
    final saved = savedCableCount(content);
    return saved > restored ? saved - restored : 0;
  }

  /// How many cables a libYSE dump records: every `"output <n>"` record of
  /// every object holds one entry per cable leaving that outlet, numbered from
  /// `"0"`, beside its `"Count"`. A dump that does not decode holds none.
  static int savedCableCount(String content) {
    if (content.isEmpty) return 0;
    final Object? dump;
    try {
      dump = jsonDecode(content);
    } on FormatException {
      return 0;
    }
    if (dump is! Map) return 0;
    var count = 0;
    for (final record in dump.values) {
      if (record is! Map) continue;
      final outputs = record['outputs'];
      if (outputs is! Map) continue;
      for (final outlet in outputs.values) {
        if (outlet is! Map) continue;
        for (final cable in outlet.values) {
          if (cable is Map && cable.containsKey('Object')) count++;
        }
      }
    }
    return count;
  }

  @override
  PatchClock? publishClock(String name, {required double tempo}) {
    try {
      return RealPatchClock(DomainClock(name, tempo: tempo, hostOwned: true));
    } on YseException {
      return null;
    }
  }

  @override
  List<PatchObjectDescriptor> objectTypes() => [
    // Every type, the subpatcher included: since issue #481 a subpatch opens
    // in its own window, so it is no longer hidden (design §10 decision 2).
    for (final t in PatcherRegistry.types()) _descriptorFor(t),
  ];

  PatchObjectDescriptor _descriptorFor(PatcherObjectType t) =>
      PatchObjectDescriptor(
        type: t.name,
        description: t.description,
        category: _category(t.category),
        isDsp: t.isDsp,
        inlets: [
          for (final i in t.inlets())
            PatchInletDescriptor(
              label: i.label,
              doc: i.doc,
              range: i.range,
              accepts: {for (final a in i.accepts) _accept(a)},
            ),
        ],
        outlets: [
          for (final o in t.outlets())
            PatchOutletDescriptor(
              label: o.label,
              doc: o.doc,
              range: o.range,
              type: o.isLink ? PatchOutletType.link : _outletType(o.type),
            ),
        ],
        params: _params(t.params()),
      );

  /// The engine's parameter docs as descriptors, the last one marked when it
  /// takes the rest of the argument line (issue #633) — the engine gives the
  /// remainder to the last parameter only.
  List<PatchParamDescriptor> _params(List<PatcherParam> params) => [
    for (var i = 0; i < params.length; i++)
      PatchParamDescriptor(
        name: params[i].name,
        doc: params[i].doc,
        defaultValue: params[i].defaultValue,
        range: params[i].range,
        takesRest:
            i == params.length - 1 &&
            PatchParamRest.reads(
              name: params[i].name,
              defaultValue: params[i].defaultValue,
              range: params[i].range,
              doc: params[i].doc,
            ),
      ),
  ];

  PatchObjectCategory _category(PCategory c) => switch (c) {
    PCategory.unset => PatchObjectCategory.unset,
    PCategory.oscillator => PatchObjectCategory.oscillator,
    PCategory.filter => PatchObjectCategory.filter,
    PCategory.math => PatchObjectCategory.math,
    PCategory.generic => PatchObjectCategory.generic,
    PCategory.gui => PatchObjectCategory.gui,
    PCategory.time => PatchObjectCategory.time,
    PCategory.midi => PatchObjectCategory.midi,
    PCategory.routing => PatchObjectCategory.routing,
    PCategory.control => PatchObjectCategory.control,
    PCategory.list => PatchObjectCategory.list,
    PCategory.string => PatchObjectCategory.string,
    PCategory.collection => PatchObjectCategory.collection,
    PCategory.dict => PatchObjectCategory.dict,
    PCategory.array => PatchObjectCategory.array,
    PCategory.random => PatchObjectCategory.random,
    PCategory.io => PatchObjectCategory.io,
    PCategory.encapsulation => PatchObjectCategory.encapsulation,
    PCategory.sequence => PatchObjectCategory.sequence,
    PCategory.analysis => PatchObjectCategory.analysis,
    PCategory.dynamics => PatchObjectCategory.dynamics,
    PCategory.sampling => PatchObjectCategory.sampling,
    PCategory.spectral => PatchObjectCategory.spectral,
    PCategory.delay => PatchObjectCategory.delay,
  };

  PatchOutletType _outletType(OutType t) => switch (t) {
    OutType.invalid => PatchOutletType.invalid,
    OutType.bang => PatchOutletType.bang,
    OutType.float => PatchOutletType.float,
    OutType.integer => PatchOutletType.integer,
    OutType.buffer => PatchOutletType.buffer,
    OutType.list => PatchOutletType.list,
    OutType.any => PatchOutletType.any,
  };

  PatchInletAccept _accept(InletAccepts a) => switch (a) {
    InletAccepts.buffer => PatchInletAccept.buffer,
    InletAccepts.float => PatchInletAccept.float,
    InletAccepts.integer => PatchInletAccept.integer,
    InletAccepts.bang => PatchInletAccept.bang,
    InletAccepts.list => PatchInletAccept.list,
    InletAccepts.link => PatchInletAccept.link,
  };
}

/// One open patcher: its native [Patcher], handle table, and at most one
/// [Sound] mounting it on a mix bus.
class _PatcherInstance {
  _PatcherInstance(this.patcher, this.files);

  final Patcher patcher;

  /// Which folder this patch's files live in.
  final PatchFileScope files;

  final Map<int, PHandle> handles = {};
  Sound? mounted;

  /// The last view [RealPatcherGateway.readWaveform] read for each
  /// `~waveform`, so an unchanged view reuses its columns (issue #571), and
  /// when those columns were read.
  final Map<int, ({PatchWaveformView view, Duration at})> waveforms = {};

  /// False from [letGo] on.
  bool isOpen = true;

  /// Whether the [patcher] is disposed.
  bool isGone = false;

  Future<void>? _closed;

  void unmount() {
    mounted?.stop();
    mounted?.dispose();
    mounted = null;
  }

  /// Let the patch's file requests finish and then dispose the patcher (issue
  /// #611). The future completes once it is gone; null means nothing was in
  /// flight and it is gone already. Calling it again changes nothing.
  ///
  /// Call it once no audio thread renders the patcher: giving up the name
  /// swaps the stores its objects use in place. With [keepName] it may still
  /// be rendered, but a patch opened under the name meanwhile joins it.
  Future<void>? close({bool keepName = false}) {
    if (isGone) return null;
    final closing = _closed;
    if (closing != null) return closing;
    letGo();
    final writing = patcher.fileRequestsInFlight > 0;
    // Give the name back now if the native patcher outlives this call, for
    // its files or because its sound is not gone yet. A patch opened under it
    // meanwhile would share this one's slots and named stores, and take over
    // a `.coll`'s contents instead of its own saved ones (issue #675). A
    // request carries its data, so renaming changes nothing about what is
    // written.
    if (!keepName && (writing || patcher.isMounted)) patcher.name = null;
    if (!writing) {
      dispose();
      return null;
    }
    return _closed = patcher.close().whenComplete(() => isGone = true);
  }

  void dispose() {
    if (isGone) return;
    isGone = true;
    letGo();
    patcher.dispose();
  }

  /// Stop the sound and drop what belongs to it on this side.
  void letGo() {
    isOpen = false;
    // Sound before patcher: the audio thread renders the patcher *through*
    // the sound, so the sound must be gone first.
    unmount();
    handles.clear();
    waveforms.clear();
  }
}
