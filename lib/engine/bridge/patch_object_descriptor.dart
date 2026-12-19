// FFI-free descriptors mirroring the engine's `PatcherRegistry` metadata.
//
// The patcher gateway hands these back from `objectTypes()` so the palette
// and reference panel (later epic issues) can render the engine's own
// object catalogue — categories, per-inlet / per-outlet docs, and creation
// parameters — without ever importing `package:yse`. Each type mirrors one
// `package:yse` metadata type by value; the bridge is the only place the
// mapping from the FFI enums happens (see `real_patcher_gateway.dart`).

/// Documentation category an object type is filed under. Mirrors yse's
/// `PCategory`; drives the section headings on the object reference.
enum PatchObjectCategory {
  unset,
  oscillator,
  filter,
  math,
  generic,
  gui,
  time,
  midi,
  routing,
  control,
  list,
  string,
  collection,
  dict,
  array,
  random,
  io,
  encapsulation,
  sequence,
  analysis,
  dynamics,
  sampling,
  spectral,
  delay,
}

/// Data type an outlet emits. Mirrors yse's `OutType`; the cable layer
/// colours a wire by its source outlet's type.
///
/// `link` is yse's `PatcherOutlet.isLink` (issue #666): a `~tapin`'s outlet,
/// which hands over its delay line. The engine types it `buffer`, but it sends
/// no signal, so here it is a type of its own.
enum PatchOutletType { invalid, bang, float, integer, buffer, list, any, link }

/// One message kind an inlet accepts. Mirrors yse's `InletAccepts`; the set
/// on an inlet drives drag-time compatibility (which inlets light up for a
/// given outlet). `buffer` marks an audio-rate (DSP) inlet. `link` marks one
/// that takes a `~tapin`'s link to its delay line, beside whatever else it
/// takes: a `~tapout`'s left inlet, which accepts a signal and numbers too.
enum PatchInletAccept { buffer, float, integer, bang, list, link }

/// Documentation for one inlet of a [PatchObjectDescriptor].
class PatchInletDescriptor {
  const PatchInletDescriptor({
    required this.label,
    required this.doc,
    required this.range,
    required this.accepts,
  });

  final String label;
  final String doc;
  final String range;
  final Set<PatchInletAccept> accepts;

  /// Whether this inlet takes an audio-rate signal — the `isDspInput`
  /// projection the cable layer colours by. An audio inlet accepts a buffer.
  bool get isDspInput => accepts.contains(PatchInletAccept.buffer);
}

/// Documentation for one outlet of a [PatchObjectDescriptor].
class PatchOutletDescriptor {
  const PatchOutletDescriptor({
    required this.label,
    required this.doc,
    required this.range,
    required this.type,
  });

  final String label;
  final String doc;
  final String range;
  final PatchOutletType type;
}

/// Documentation for one creation parameter of a [PatchObjectDescriptor].
class PatchParamDescriptor {
  const PatchParamDescriptor({
    required this.name,
    required this.doc,
    required this.defaultValue,
    required this.range,
    this.takesRest = false,
  });

  final String name;
  final String doc;
  final String defaultValue;
  final String range;

  /// Whether this parameter takes **every remaining word** of the argument
  /// line instead of one (issue #633): `.pack 0 0 0`'s three words are all
  /// `elements`, `.prepend note 60`'s two are both `message`. Only ever true
  /// on a type's last parameter — the engine hands the remainder to the last
  /// one. Set by the bridge from the engine's metadata (`PatchParamRest`).
  final bool takesRest;
}

/// Full metadata for one registered patcher object type — the FFI-free
/// projection of a `package:yse` `PatcherObjectType`.
class PatchObjectDescriptor {
  const PatchObjectDescriptor({
    required this.type,
    required this.description,
    required this.category,
    required this.isDsp,
    required this.inlets,
    required this.outlets,
    required this.params,
  });

  /// The type identifier (one of the engine's `Obj.*` constants).
  final String type;

  /// One-line human-readable description of the object.
  final String description;

  /// The category the object is filed under.
  final PatchObjectCategory category;

  /// Whether this is a DSP / audio-rate object (the `~` prefix convention).
  final bool isDsp;

  final List<PatchInletDescriptor> inlets;
  final List<PatchOutletDescriptor> outlets;
  final List<PatchParamDescriptor> params;
}
