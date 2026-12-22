/// What a single completion row *is* — the shapes the registry-driven
/// popup offers (design `docs/design/live-coding.md` §6).
///
/// A [group] narrows one level deeper (`clip.drums.` → its members); an [entity]
/// is a concrete leaf (a voice, a clip, a bus …); a [method] is a verb from the
/// static method table one level past an entity (`voice.bells.` → `note`, `off`,
/// …). The widget layer paints each shape differently — a chevron for a group, a
/// colour swatch or bar-length for an entity, a call marker for a method.
///
/// In the `track` namespace a [device] narrows to its parameters, and a
/// [property] is something to read and set: a parameter or a track's volume.
enum PhiCompletionItemKind { group, entity, device, method, property }
