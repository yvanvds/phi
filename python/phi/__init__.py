"""The ``phi`` live-coding library — the friendly object layer over the engine
bus.

Design: ``docs/design/live-coding.md`` §3, §4 (epic #228, issue #230).

Shipped as **plain Python source** in the Phi repo (review decision 4) and
exec'd into the engine's embedded CPython at boot. The host then keeps the
name table in sync with the Dart registry by calling the ``_sync_*`` functions
(issue #231), and the performer types verb-first vocabulary against dot-access
namespaces::

    bass = track.bass            # bind the entry, not the address
    bass.play(clip.intro, transpose=7)
    every(1, lambda: bass.note(60))
    bass.fade(0.6, 4)            # fade the volume over four ticks
    bass.filter.cutoff = 800     # a parameter of a device on the track
    track.drums.stop()           # every track in the group
    var.section = "b"

``track`` takes over from ``voice``, ``mix`` and ``fx``, and from the verbs of
``clip`` (``docs/design/tracks.md`` §10). Those still work until issue #697.

Two command planes, both invisible at the call site (design §4):

* **Engine-direct** — ``mix``/``patch`` and a track's volume publish straight to an engine-owned
  bus prefix (``channel.<addr>.<param>`` / ``patcher.<addr>.<slot>``); the
  engine consumes them with no host round-trip.
* **Host-mediated** — every structural verb (track play/launch/stop/note/off and
  device parameters, clip play/stop/pause/loop, voice note/off, ``state.fire``, ``var`` assignment, ``domain`` tempo, ``fx``
  params) publishes to the reserved ``phi.ctl.*`` prefix; the host taps that
  address and dispatches to the owning controller (issue #233).

**Rename-following by construction.** A proxy references a *table entry* (a
mutable object), never an address string. When ``_sync`` mutates an entry's
address in place — a rename or regroup — every bound proxy follows, so a
running script survives a rename mid-performance ("resolve once, bind the
object").

Boot / bootstrap (the host does this in every new interpreter, with
``PhiLibraryScript`` in ``lib/domain/code/``; issue #718)::

    import sys, types
    mod = types.ModuleType('phi')
    exec(PHI_SOURCE, mod.__dict__)   # PHI_SOURCE = this file's text
    sys.modules['phi'] = mod         # so ``import phi`` works
    script_globals['phi'] = mod      # so the host's ``phi._sync_*`` calls work
    mod.install(script_globals)      # expose track/clip/... at global scope
"""

import sys

__all__ = [
    'track',
    'voice',
    'clip',
    'mix',
    'fx',
    'patch',
    'domain',
    'var',
    'state',
    'every',
    'after',
]

#: The dot-access namespaces mirroring the registry (design §3).
NAMESPACES = ('track', 'voice', 'clip', 'mix', 'fx', 'patch', 'domain', 'var', 'state')

#: Reserved host-mediated control-plane prefix (design §4).
CTL_PREFIX = 'phi.ctl'

#: Engine-owned bus prefixes per engine-direct kind (design §2, §4). Both were
#: verified live against yse's DSL spec for issue #234 (``channel.`` →
#: yse-soundengine #123, ``patcher.`` → #122), so these verbs stay engine-direct
#: with no ``phi.ctl`` fallback. Reaching a phi patcher over ``patcher.`` also
#: needs the native instance named after its entity address — tracked in #318.
_ENGINE_PREFIX = {'mix': 'channel', 'patch': 'patcher'}

#: The single implicit parameter for kinds whose verbs take a value with no
#: explicit slot (a mix strip's only continuous parameter is its volume).
_DEFAULT_PARAM = {'mix': 'volume'}


# --------------------------------------------------------------------------- #
# The bus handle                                                              #
# --------------------------------------------------------------------------- #
_yse = None


def _bus():
    """Return the live ``yse`` bus module.

    Resolved lazily from ``sys.modules`` on every call so the engine's real
    module and a test's fake are equally reachable, and swapping the fake
    between tests just works.
    """
    global _yse
    mod = sys.modules.get('yse')
    if mod is not None:
        return mod
    if _yse is not None:
        return _yse
    try:
        import yse as resolved  # noqa: WPS433 (deliberate lazy import)
    except Exception as exc:  # pragma: no cover - only when the engine is absent
        raise RuntimeError('phi: the yse bus module is not available') from exc
    _yse = resolved
    return resolved


# --------------------------------------------------------------------------- #
# The name table                                                             #
# --------------------------------------------------------------------------- #
class _Entry:
    """One node in the name table — a registry entity or group.

    The **address is mutable**: ``_sync`` rewrites it in place on a rename or
    regroup, which is exactly what lets a bound proxy follow the change.
    """

    __slots__ = (
        'address',
        'kind',
        'children',
        'params',
        'saved',
        'type',
        'slots',
        'devices',
    )

    def __init__(self, address, kind):
        self.address = address
        self.kind = kind
        self.children = {}  # name -> _Entry (insertion-ordered)
        self.params = {}  # param -> value as it stands now
        # The rest is for ``track.`` only; ``_sync_track`` fills it.
        self.saved = {}  # param -> value in the project
        self.type = None  # 'track', 'group' or 'return'
        self.slots = None  # per row, whether it holds a clip
        self.devices = {}  # name -> _Device


class _Device:
    """A device on a track. Its ``name`` is mutable, like an entry's address."""

    __slots__ = ('track', 'name', 'params', 'saved')

    def __init__(self, track, name):
        self.track = track  # the _Entry it is on
        self.name = name
        self.params = {}  # param -> last value set or synced
        self.saved = {}  # param -> value in the project


_roots = {name: _Entry(name, name) for name in NAMESPACES}


def _split(address):
    parts = address.split('.')
    return parts[0], parts[1:]


def _join(head, tail):
    return head + '.' + tail


def _strip_kind(address):
    """Drop the leading ``<kind>.`` — the entity address the engine prefix
    expects (``mix.drums.sub`` -> ``drums.sub``)."""
    _, path = _split(address)
    return '.'.join(path)


def _find(address):
    kind, path = _split(address)
    node = _roots.get(kind)
    for seg in path:
        if node is None:
            return None
        node = node.children.get(seg)
    return node


def _ensure_group(kind, path):
    """Walk/create the intermediate groups for ``path`` under ``kind`` and
    return the deepest node."""
    node = _roots[kind]
    acc = kind
    for seg in path:
        acc = _join(acc, seg)
        child = node.children.get(seg)
        if child is None:
            child = _Entry(acc, kind)
            node.children[seg] = child
        node = child
    return node


# --------------------------------------------------------------------------- #
# The _sync protocol (host -> interpreter; issue #231 drives it)             #
# --------------------------------------------------------------------------- #
def _sync_create(address):
    """Add ``address`` to the table (creating any missing parent groups).

    A kind phi does not model (``synth.``, and anything else outside
    :data:`NAMESPACES`) is silently ignored, so the host mirror can forward
    registry events *across all kinds* without knowing which ones phi exposes —
    the same tolerance :func:`_sync_replace` already applies (issue #231)."""
    kind, path = _split(address)
    if kind not in _roots:
        return None
    return _ensure_group(kind, path)


def _sync_delete(address):
    """Remove ``address`` (and its subtree) from the table. A kind phi does not
    model is ignored (see :func:`_sync_create`)."""
    kind, path = _split(address)
    if kind not in _roots or not path:
        return
    parent = _roots[kind]
    for seg in path[:-1]:
        parent = parent.children.get(seg)
        if parent is None:
            return
    parent.children.pop(path[-1], None)


def _rebase(entry, new_address):
    """Rewrite ``entry``'s address (and every descendant's) **in place**."""
    entry.address = new_address
    entry.kind = _split(new_address)[0]
    for name, child in entry.children.items():
        _rebase(child, _join(new_address, name))


def _move(old_address, new_address):
    """Move an existing entry to ``new_address``, mutating the *same* entry
    object in place so bound proxies follow. Rename (same parent) and regroup
    (new parent) are the same operation over the table."""
    entry = _find(old_address)
    if entry is None:
        # Tolerate a move of something we never saw — best-effort resync.
        return _sync_create(new_address)

    okind, opath = _split(old_address)
    old_parent = _roots[okind]
    for seg in opath[:-1]:
        old_parent = old_parent.children[seg]
    old_parent.children.pop(opath[-1], None)

    nkind, npath = _split(new_address)
    if nkind not in _roots:
        # Moved out of a namespace phi models — the old entry is already
        # detached, so there is nothing left to add.
        return None
    new_parent = _ensure_group(nkind, npath[:-1])
    new_parent.children[npath[-1]] = entry
    _rebase(entry, new_address)
    return entry


#: Rename and regroup share ``_move`` but stay distinct entry points so the
#: host mirror's ``onRename`` / ``onRegroup`` classification maps 1:1.
_sync_rename = _move
_sync_regroup = _move


def _take_over(params, saved, values):
    """Update ``params`` to the project's ``values``. What a script has set stays
    until that same parameter changes in the project, as on the host."""
    for name in set(params) - set(values):
        del params[name]
    for name, value in values.items():
        if name not in params or saved.get(name) != value:
            params[name] = value
    saved.clear()
    saved.update(values)


def _sync_track(address, type, volume, slots, devices, renamed=None):
    """Host push: what is on the track, group or return at ``address``.

    ``slots`` tells per row whether it holds a clip. ``devices`` maps each name to
    its parameters. ``renamed`` maps old to new for devices that only changed
    name: the same objects go on under the new one, so held references follow.
    """
    entry = _sync_create(address)
    entry.type = type
    entry.slots = list(slots)
    _take_over(entry.params, entry.saved, {'volume': volume})
    known = {
        (renamed or {}).get(name, name): device
        for name, device in entry.devices.items()
    }
    entry.devices = {}
    for name, params in devices.items():
        device = known.get(name) or _Device(entry, name)
        device.name = name
        _take_over(device.params, device.saved, params)
        entry.devices[name] = device


def _sync_volume(address, volume):
    """Host push: the fader at ``address`` moved, and not because of code. A state
    or a drag did it, so the project may still hold another volume."""
    entry = _find(address)
    if entry is not None:
        entry.params['volume'] = volume


def _collect(entry, out):
    for child in entry.children.values():
        out[child.address] = child
        _collect(child, out)


def _sync_replace(addresses):
    """Full-table replace (boot sync / re-init re-sync, issue #231).

    Rebuilds the table from ``addresses`` while **preserving surviving entry
    objects** — so a proxy bound before a full re-sync keeps following as long
    as its address still exists. What scripts have set on them does not survive:
    it was for the project that was there before.
    """
    survivors = {}
    for root in _roots.values():
        _collect(root, survivors)
    for root in _roots.values():
        root.children.clear()

    # Shallowest first, so a parent group is rebuilt before its children.
    for address in sorted(addresses, key=lambda a: a.count('.')):
        kind, path = _split(address)
        if kind not in _roots:
            continue
        node = _roots[kind]
        acc = kind
        for seg in path:
            acc = _join(acc, seg)
            child = node.children.get(seg)
            if child is None:
                child = survivors.get(acc)
                if child is not None:
                    child.children.clear()  # repopulated by deeper addresses
                    child.address = acc
                    child.kind = kind
                    child.saved.clear()  # so _sync_track sets every value
                    for device in child.devices.values():
                        device.saved.clear()
                else:
                    child = _Entry(acc, kind)
                node.children[seg] = child
            node = child


def _reset():
    """Clear the whole table — test/boot convenience."""
    global _state_current
    for root in _roots.values():
        root.children.clear()
        root.params.clear()
    _state_current = None


# --------------------------------------------------------------------------- #
# The live state (host -> interpreter; issue #246)                            #
# --------------------------------------------------------------------------- #
#: The live state's path under ``state.`` (``'verse'``, ``'songs.verse'``) —
#: what ``state.current`` reads. ``None`` until the host pushes one.
_state_current = None


def _sync_state_current(path):
    """Host push (issue #246): record the live state so ``state.current``
    reads it.

    ``path`` is the live state's path under ``state.`` (``'verse'``,
    ``'songs.verse'``); ``None`` or ``''`` clears it. The host re-pushes on
    every live-state change — fires, loads, renames — so the value tracks the
    performance the way the ``_sync_*`` table calls track the registry.
    """
    global _state_current
    _state_current = path or None


# --------------------------------------------------------------------------- #
# Emission helpers                                                            #
# --------------------------------------------------------------------------- #
def _emit_ctl(subaddress, value):
    """Host-mediated publish to ``phi.ctl.<subaddress>``."""
    _bus().send(_join(CTL_PREFIX, subaddress), value)


def _emit_engine(entry, param, value):
    """Engine-direct publish to ``<prefix>.<entity>.<param>``."""
    body = _strip_kind(entry.address)
    if not body:
        raise TypeError(
            'cannot set %r on the %s namespace root' % (param, entry.kind),
        )
    entry.params[param] = float(value)
    _bus().send(
        '%s.%s.%s' % (_ENGINE_PREFIX[entry.kind], body, param),
        float(value),
    )


def _emit_param(entry, param, value):
    """Route a parameter set to the right plane for ``entry``'s kind."""
    if entry.kind in _ENGINE_PREFIX:
        _emit_engine(entry, param, value)
    else:  # fx (and any future param-bearing host-mediated kind)
        entry.params[param] = float(value)
        _emit_ctl(_join(entry.address, param), float(value))


def _fade(start, target, ticks, emit):
    """Call ``emit`` once per tick with a value that goes from ``start`` to
    ``target`` in ``ticks`` steps."""
    ticks = int(ticks)
    if ticks < 1:
        raise ValueError('fade ticks must be >= 1')
    for step in range(1, ticks + 1):
        value = start + (target - start) * (step / ticks)
        _bus().schedule(step, lambda bound=value: emit(bound))


# --------------------------------------------------------------------------- #
# The proxy                                                                   #
# --------------------------------------------------------------------------- #
class _Proxy:
    """A dot-access handle onto a name-table entry.

    Namespace roots, groups, and leaves are all the same class — differentiated
    only by the entry they wrap. Verbs are real methods (so attribute lookup
    finds them before ``__getattr__``); any other name resolves to a child
    entry, which is what makes ``clip.drums.intro_fill`` and ``dir(clip)`` work.

    Every verb reads ``self._entry.address`` **at call time**, so a rename that
    mutated the entry in place is already reflected.
    """

    __slots__ = ('_entry',)

    def __init__(self, entry):
        object.__setattr__(self, '_entry', entry)

    # -- navigation / introspection ---------------------------------------- #
    def __getattr__(self, name):
        # Reached only for names normal lookup missed → treat as a child entry.
        # Python probes for dunders (copy, pickle); those are never entries. A
        # single leading ``_`` is fine: ``808 kick`` is ``_808_kick`` (#717).
        if name.startswith('__') and name.endswith('__'):
            raise AttributeError(name)
        entry = object.__getattribute__(self, '_entry')
        if name == 'current' and entry is _roots['state']:
            # ``state.current`` — the live state's path, host-pushed (issue
            # #246). Reserved on the state root; a state literally named
            # ``current`` is shadowed by design.
            return _state_current
        child = entry.children.get(name)
        if child is None:
            raise AttributeError(
                '%r has no member %r' % (entry.address, name),
            )
        return _Proxy(child)

    def __dir__(self):
        entry = object.__getattribute__(self, '_entry')
        names = set(entry.children) | set(_VERB_NAMES)
        if entry is _roots['state']:
            names.add('current')  # the live-state readable (issue #246)
        return sorted(names)

    def __iter__(self):
        entry = object.__getattribute__(self, '_entry')
        for child in entry.children.values():
            yield _Proxy(child)

    def __len__(self):
        return len(object.__getattribute__(self, '_entry').children)

    def __contains__(self, name):
        return name in object.__getattribute__(self, '_entry').children

    def __repr__(self):
        entry = object.__getattribute__(self, '_entry')
        return '<phi %s:%s>' % (entry.kind, entry.address)

    # -- assignment sugar (engine-direct + host-mediated params) ----------- #
    def __setattr__(self, name, value):
        entry = object.__getattribute__(self, '_entry')
        kind = entry.kind
        if kind in _ENGINE_PREFIX:  # mix.pads.volume = 0.6 / patch.swirl.cut = ..
            _emit_engine(entry, name, value)
        elif kind == 'fx':
            _emit_param(entry, name, value)
        elif kind == 'domain':  # domain.drum.tempo = 124
            _emit_ctl(_join(entry.address, name), float(value))
        elif kind == 'var':  # var.section = "b"
            _emit_ctl(_join(entry.address, name), value)
        else:
            raise AttributeError(
                'cannot assign %r on the %s namespace (use a verb)'
                % (name, kind),
            )

    # -- clip / group verbs ------------------------------------------------ #
    def play(self):
        _emit_ctl(_join(self._entry.address, 'play'), 1)

    def stop(self):
        _emit_ctl(_join(self._entry.address, 'stop'), 1)

    def pause(self):
        _emit_ctl(_join(self._entry.address, 'pause'), 1)

    def loop(self, on=True):
        _emit_ctl(_join(self._entry.address, 'loop'), 1 if on else 0)

    # -- voice verbs ------------------------------------------------------- #
    def note(self, pitch, velocity=100):
        _emit_ctl(
            _join(self._entry.address, 'note'),
            [float(pitch), float(velocity)],
        )

    def off(self, pitch=None):
        payload = [] if pitch is None else [float(pitch)]
        _emit_ctl(_join(self._entry.address, 'off'), payload)

    # -- state verb -------------------------------------------------------- #
    def fire(self, target=None):
        """Fire the state machine toward a target state.

        ``state.fire('verse')`` — the root form — carries the target name;
        ``state.<machine>.fire('verse')`` addresses a named machine. Without
        a target — ``state.verse.fire()``, issue #246 — the entity *is* the
        target: v1 has one machine, so the entity's own path rides the root
        ``phi.ctl.state.fire`` address.
        """
        entry = self._entry
        if target is not None:
            _emit_ctl(_join(entry.address, 'fire'), str(target))
            return
        kind, path = _split(entry.address)
        if kind != 'state' or not path:
            raise TypeError(
                'fire() without a target needs a state entity '
                '(state.verse.fire()); pass the target state here',
            )
        _emit_ctl(_join('state', 'fire'), '.'.join(path))

    # -- mix / fx / patch parameter verbs ---------------------------------- #
    def set(self, *args):
        entry = self._entry
        if len(args) == 1:
            param = _DEFAULT_PARAM.get(entry.kind)
            if param is None:
                raise TypeError('%s.set expects (slot, value)' % entry.kind)
            value = args[0]
        elif len(args) == 2:
            param, value = args
        else:
            raise TypeError('set expects (value) or (slot, value)')
        _emit_param(entry, param, value)

    #: ``patch.swirl.send("cutoff", 0.4)`` reads naturally for a patcher slot;
    #: it is an alias of ``set`` (design §4).
    send = set

    def fade(self, *args):
        entry = self._entry
        if len(args) == 2:
            param = _DEFAULT_PARAM.get(entry.kind)
            if param is None:
                raise TypeError(
                    '%s.fade expects (slot, target, ticks)' % entry.kind,
                )
            target, ticks = args
        elif len(args) == 3:
            param, target, ticks = args
        else:
            raise TypeError(
                'fade expects (target, ticks) or (slot, target, ticks)',
            )
        start = float(entry.params.get(param, 0.0))
        target = float(target)
        _fade(start, target, ticks, lambda v: _emit_param(entry, param, v))
        entry.params[param] = target


#: Verb names surfaced in ``dir()`` so in-script exploration matches the
#: editor's static method table (design §6).
_VERB_NAMES = (
    'play',
    'stop',
    'pause',
    'loop',
    'note',
    'off',
    'fire',
    'set',
    'send',
    'fade',
)


# --------------------------------------------------------------------------- #
# The track namespace (docs/design/tracks.md §10)                             #
# --------------------------------------------------------------------------- #
#: What ``track``, a track, a group, a return and a device answer to besides the
#: names in the project. The editor's completion has the same tables, and the
#: host reserves these names, so no track or device can be hidden by one.
_TRACK_ROOT_VERBS = ('stop',)
_TRACK_VERBS = ('play', 'launch', 'stop', 'note', 'off', 'set', 'fade')
_GROUP_VERBS = ('stop', 'set', 'fade')
_RETURN_VERBS = ('set', 'fade')
_TRACK_PROPERTIES = ('volume',)
_DEVICE_VERBS = ('set', 'fade')

#: What a launch or stop can wait for.
_QUANTIZE = ('bar', 'beat', 'none')


def _options(*first, **options):
    """The value of a command: ``first`` and then ``name=value`` for each option
    that was given, with spaces between them."""
    parts = [str(value) for value in first]
    parts += ['%s=%s' % item for item in options.items() if item[1] is not None]
    return ' '.join(parts)


def _check_quantize(quantize):
    if quantize is not None and quantize not in _QUANTIZE:
        raise ValueError(
            "quantize is 'bar', 'beat' or 'none', not %r" % (quantize,),
        )
    return quantize


def _whole(value, what):
    if isinstance(value, (int, float)) and value == int(value):
        return int(value)
    raise ValueError('%s must be a whole number, not %r' % (what, value))


def _one_of(names):
    return ', '.join(sorted(names)) or 'nothing'


class _TrackProxy:
    """A handle onto ``track`` itself, a track, a group or a return.

    A verb or property wins over a track or device of the same name. So every
    public name here must be in the host's ``DeviceNames.reserved``. ``pause``,
    ``loop``, ``send`` and ``fire`` are missing on purpose: they are free as
    names, and a ``loop`` device is called ``loop`` by default.
    """

    __slots__ = ('_entry',)

    def __init__(self, entry):
        object.__setattr__(self, '_entry', entry)

    # -- what is in it ------------------------------------------------------ #
    def __getattr__(self, name):
        if name.startswith('__') and name.endswith('__'):
            raise AttributeError(name)
        entry = _now(self)
        if name in entry.children:
            return _TrackProxy(entry.children[name])
        if name in entry.devices:
            return _DeviceProxy(entry.devices[name])
        raise _unknown(entry, name)

    def __dir__(self):
        entry = _now(self)
        return sorted({*_members(entry), *entry.children, *entry.devices})

    def __iter__(self):
        for child in list(_now(self).children.values()):
            yield _TrackProxy(child)

    def __len__(self):
        return len(_now(self).children)

    def __bool__(self):
        return True

    def __contains__(self, name):
        entry = _now(self)
        return name in entry.children or name in entry.devices

    def __repr__(self):
        entry = object.__getattribute__(self, '_entry')
        return '<phi track:%s>' % entry.address

    # -- clips -------------------------------------------------------------- #
    def play(self, clip, transpose=None, quantize=None):
        """Play ``clip`` from the next bar, whether it is in a slot or not.

        ``transpose`` is in semitones. ``quantize`` is what to wait for: ``'bar'``,
        ``'beat'`` or ``'none'``.
        """
        entry = _only_track(self, 'play')
        if not isinstance(clip, _Proxy) or clip._entry.kind != 'clip':
            raise TypeError(
                'play() needs a clip, such as clip.intro, not %r' % (clip,),
            )
        address = clip._entry.address
        found = _find(address)
        if found is None:
            raise LookupError('%s is no longer in the project' % address)
        if found.children or found is _roots['clip']:
            raise TypeError('%s is not one clip but a group' % address)
        if transpose is not None:
            transpose = _whole(transpose, 'transpose')
        _emit_ctl(
            _join(entry.address, 'play'),
            _options(
                address,
                transpose=transpose,
                quantize=_check_quantize(quantize),
            ),
        )

    def launch(self, slot, quantize=None):
        """Launch the clip in ``slot``; 1 is the first one."""
        entry = _only_track(self, 'launch')
        slot = _whole(slot, 'slot')
        slots = entry.slots
        if slot < 1 or (
            slots is not None and (slot > len(slots) or not slots[slot - 1])
        ):
            raise LookupError(
                '%s has no clip in slot %d' % (entry.address, slot),
            )
        _emit_ctl(
            _join(entry.address, 'launch'),
            _options(slot, quantize=_check_quantize(quantize)),
        )

    def stop(self, quantize=None):
        """Stop the track, or every track in the group, on the next bar.

        ``track.stop()`` stops all tracks at once.
        """
        entry = _now(self)
        if entry.type == 'return':
            raise TypeError('%s is a return, which plays no clips' % entry.address)
        if entry is _roots['track'] and quantize is not None:
            raise TypeError('track.stop() stops at once and takes no quantize')
        _emit_ctl(
            _join(entry.address, 'stop'),
            _options(quantize=_check_quantize(quantize)) or 1,
        )

    # -- notes -------------------------------------------------------------- #
    def note(self, pitch, velocity=100):
        """Play a note through the track's devices, until ``off``."""
        entry = _only_track(self, 'note')
        _emit_ctl(
            _join(entry.address, 'note'),
            [float(pitch), float(velocity)],
        )

    def off(self, pitch=None):
        """Release one note of ``note``, or all of them."""
        entry = _only_track(self, 'off')
        payload = [] if pitch is None else [float(pitch)]
        _emit_ctl(_join(entry.address, 'off'), payload)

    # -- volume ------------------------------------------------------------- #
    @property
    def volume(self):
        """The fader, from 0 to 1."""
        return _strip(self).params.get('volume', 1.0)

    def __setattr__(self, name, value):
        if name == 'volume':
            _emit_volume(_strip(self), value)
            return
        entry = _now(self)
        if name in entry.children or name in entry.devices:
            raise AttributeError(
                "%s.%s cannot be replaced; set something on it, such as its "
                "volume or a parameter" % (entry.address, name),
            )
        raise _unknown(entry, name)

    def set(self, *args):
        """``set(0.6)`` or ``set('volume', 0.6)``."""
        if len(args) not in (1, 2):
            raise TypeError("set expects (value) or ('volume', value)")
        entry = _strip(self)
        _only_volume(entry, args[:-1])
        _emit_volume(entry, args[-1])

    def fade(self, *args):
        """``fade(target, ticks)`` or ``fade('volume', target, ticks)``."""
        if len(args) not in (2, 3):
            raise TypeError(
                "fade expects (target, ticks) or ('volume', target, ticks)",
            )
        entry = _strip(self)
        _only_volume(entry, args[:-2])
        target, ticks = float(args[-2]), args[-1]
        start = entry.params.get('volume', 1.0)
        _fade(start, target, ticks, lambda v: _emit_volume(entry, v))


class _DeviceProxy:
    """A handle onto a device: ``track.bass.filter``. Its attributes are its
    parameters."""

    __slots__ = ('_device',)

    def __init__(self, device):
        object.__setattr__(self, '_device', device)

    def __getattr__(self, name):
        if name.startswith('__') and name.endswith('__'):
            raise AttributeError(name)
        return _param_device(self, name).params[name]

    def __setattr__(self, name, value):
        _emit_device(_param_device(self, name), name, value)

    def __dir__(self):
        return sorted({*_DEVICE_VERBS, *_device_now(self).params})

    def __contains__(self, name):
        return name in _device_now(self).params

    def __repr__(self):
        return '<phi device:%s>' % _device_address(
            object.__getattribute__(self, '_device'),
        )

    def set(self, param, value):
        """``set('cutoff', 800)``, the same as ``.cutoff = 800``."""
        _emit_device(_param_device(self, param), param, value)

    def fade(self, param, target, ticks):
        """``fade('cutoff', 800, 8)``: go there in eight ticks."""
        device = _param_device(self, param)
        start, target = device.params[param], float(target)
        _fade(start, target, ticks, lambda v: _emit_device(device, param, v))
        device.params[param] = target


def _now(proxy):
    """The table entry a track proxy stands for. After an undone delete that is
    another object at the same address."""
    address = object.__getattribute__(proxy, '_entry').address
    entry = _find(address)
    if entry is None:
        raise AttributeError('%s is no longer in the project' % address)
    return entry


def _only_track(proxy, verb):
    entry = _now(proxy)
    if entry is _roots['track']:
        raise TypeError('%s() needs a track: track.<name>.%s(...)' % (verb, verb))
    if entry.type in ('group', 'return'):
        raise TypeError(
            '%s is a %s; %s() is for a track' % (entry.address, entry.type, verb),
        )
    return entry


def _strip(proxy):
    entry = _now(proxy)
    if entry is _roots['track']:
        raise TypeError('volume needs a track: track.<name>.volume')
    return entry


def _only_volume(entry, names):
    for name in names:
        if name != 'volume':
            raise _unknown(entry, name)


def _members(entry):
    if entry is _roots['track']:
        return _TRACK_ROOT_VERBS
    verbs = {'group': _GROUP_VERBS, 'return': _RETURN_VERBS}
    return verbs.get(entry.type, _TRACK_VERBS) + _TRACK_PROPERTIES


def _unknown(entry, name):
    names = [*entry.children, *entry.devices]
    if entry is not _roots['track']:
        names += _TRACK_PROPERTIES
    return AttributeError(
        '%s has no %r. It has: %s' % (entry.address, name, _one_of(names)),
    )


def _device_address(device):
    return _join(device.track.address, device.name)


def _device_now(proxy):
    """The device a proxy stands for, like :func:`_now`."""
    held = object.__getattribute__(proxy, '_device')
    entry = _find(held.track.address)
    device = None if entry is None else entry.devices.get(held.name)
    if device is None:
        raise AttributeError(
            '%s is no longer in the project' % _device_address(held),
        )
    return device


def _param_device(proxy, param):
    device = _device_now(proxy)
    if param not in device.params:
        raise AttributeError(
            '%s has no parameter %r. It has: %s'
            % (_device_address(device), param, _one_of(device.params)),
        )
    return device


def _emit_volume(entry, value):
    """Straight to the engine channel, which is named after the track. The host
    listens too, so that the fader follows."""
    value = min(max(float(value), 0.0), 1.0)
    entry.params['volume'] = value
    _bus().send('channel.%s.volume' % entry.address, value)


def _emit_device(device, param, value):
    value = float(value)
    device.params[param] = value
    _emit_ctl(_join(_device_address(device), param), value)


# --------------------------------------------------------------------------- #
# every / after — sugar over yse.schedule (design §3)                        #
# --------------------------------------------------------------------------- #
def after(beats, fn):
    """Run ``fn`` once after ``beats`` (domain beats/ticks)."""
    return _bus().schedule(beats, fn)


def every(beats, fn):
    """Run ``fn`` every ``beats``, rescheduling itself after each firing."""

    def _tick():
        fn()
        _bus().schedule(beats, _tick)

    return _bus().schedule(beats, _tick)


# --------------------------------------------------------------------------- #
# Namespace proxies + bootstrap install                                      #
# --------------------------------------------------------------------------- #
track = _TrackProxy(_roots['track'])
voice = _Proxy(_roots['voice'])
clip = _Proxy(_roots['clip'])
mix = _Proxy(_roots['mix'])
fx = _Proxy(_roots['fx'])
patch = _Proxy(_roots['patch'])
domain = _Proxy(_roots['domain'])
var = _Proxy(_roots['var'])
state = _Proxy(_roots['state'])


def install(namespace):
    """Expose the public API (namespaces + ``every``/``after``) into a target
    globals dict — the live script namespace. The host calls this once after
    exec'ing the module so bare ``track`` / ``clip`` / ... work in scripts."""
    module_globals = globals()
    for name in __all__:
        namespace[name] = module_globals[name]
    return namespace
