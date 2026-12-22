# Tracks — clips, devices and mix on one surface

> Detail doc #11 of [phase2-direction.md](../phase2-direction.md), covering
> §4.3–§4.5 again. Design record, 2026-12-19; decisions in §13. Leads to
> epic #680 on `yvanvds/phi`.
>
> **Replaces** the Racks, MIDI and Mix surfaces, and with them:
> [racks-and-voices.md](racks-and-voices.md) entirely, the surface and
> strip model of [mix.md](mix.md), and the library, session and launch
> model of [midi-clips.md](midi-clips.md). The piano roll's own ergonomics
> (midi-clips §5) and the bus-tree semantics (mix §3–§6) carry over.
> **Amends** [state-graph.md](state-graph.md) §4,
> [live-coding.md](live-coding.md) §3–§4,
> [midi-recording.md](midi-recording.md) §2–§5 and
> [patcher.md](patcher.md) §4.

## 1. The problem

Phi has clips, but nothing to move them between. Making one sound takes
five linked things in three tabs: a `synth.` definition, a `voice.` that
points at it, a `mix.` strip the voice outputs to, an `fx.` placed on that
strip, and a routing transform on a clip that names the voice. Nowhere can
you see that setup as one line.

Ableton Live solves this with the track: clips on top, a device chain from
left to right, a mixer strip below, and a detail panel that follows the
selection. Phi takes that layout and keeps its own ideas inside it: clips
that are interpreted, several time domains, states, live code, and space
instead of pan.

## 2. The model

| Piece | What it is |
|---|---|
| **Track** | A device line (MIDI effects → instrument → audio effects), a mixer strip, a time domain, a colour, and a list of slots. Plays one clip at a time. |
| **Clip** | Raw notes and a length: the motif. Knows nothing about sound. |
| **Slot** | Points at a clip. Has its own transpose, start offset, loop and launch quantisation. |
| **Time domain** | One shared clock with a tempo and a metre. Launches wait for its next bar. |
| **State** | The global layer: which slots play, levels, variables, tempos. |
| **Scene** | A button that launches a row of slots. Nothing else depends on rows. |

**The clip is the motif; the track is the interpretation.** The transform
chain moves from the clip to the track. The same clip on three tracks is
heard three ways, and each way is visible as one line of devices.

## 3. The track entity

`track.` is a new registry kind. It takes over from `voice.`, `synth.`,
`fx.` and `mix.`, which are removed.

```json
{ "type": "track", "color": "amber", "domain": "domain.main",
  "volume": 0.8, "muted": false, "soloed": false,
  "sends": [{ "to": "track.verb", "level": 0.4, "preFader": false }],
  "midi": [{ "name": "scale", "kind": "scale", "active": true }],
  "instrument": { "name": "keys", "kind": "va" },
  "effects": [{ "name": "delay", "kind": "lowpassDelay", "active": true }],
  "slots": [{ "id": "s1", "clip": "clip.intro", "transpose": 0,
              "offset": 0, "loop": true, "launch": "bar" }, null] }
```

(Device parameters are left out above. They sit in a `params` object on the
device; an effect's patch and a MIDI rack's `chains` sit next to it. Every
device has `active`, the instrument included.)

- **Groups are tracks.** A registry group in `track.` is a group bus, as
  `mix.` groups are today, and carries a group payload: strip and effects,
  but no slots, MIDI effects or instrument. Moving a track into a group
  re-routes it.
- **Returns** are `"type": "return"`: strip and effects only, top level
  only, the only valid send target, exempt from solo.
- **Master** stays implicit, in the project manifest.
- **The instrument may be empty.** Such a track is a plain bus, for a patch
  to play on.
- **External MIDI** is an instrument kind (`external`, with a channel
  1–16), so a hardware synth is a track like any other. It makes no audio
  in Phi.
- **No pan.** Placement is the Scene's job (mix §6).

### Devices belong to their track

A device is part of the track's payload, not a separate entity. Editing it
affects that track only. This is the opposite of today's shared `synth.`
definitions: a sound that changes on a track you are not looking at is a
surprise, whereas a shared *clip* is a deliberate choice that the ghost
look makes visible.

To reuse a sound, save it as a **preset**: a `preset.` entity holding one
device's kind and parameters. Dragging a preset onto a track **copies** it;
there is no link afterwards.

Every device has a name, unique within its track and following the registry
name rule, so live code can address it: `track.bass.filter.cutoff`. Names
are made from the kind (`filter`, `filter_2`) and can be changed. On a
group, a device may not share a name with a child track. Names that `phi`
uses for verbs and strip properties (`play`, `stop`, `note`, `volume`, …)
are refused.

Tracks, groups and returns may not have those names either: a track `stop`
would hide `track.stop()`, and a track `volume` in a group the group's own
volume. Such a name gets a number, as a taken name does: `stop` becomes
`stop_2`. The list (`DeviceNames.reserved`) is the same at every level, so a
track keeps its name when it moves in or out of a group.

### No more 16-voice ceiling

Voices needed unique MIDI channels because one transport broadcast to every
synth. A track's transports connect only to that track's own instrument, so
the channel table and its limit go away.

## 4. The device line

**MIDI effects** are today's transforms: transpose, scale, inversion,
spectral map, quantise, stretch, humanise, skip/repeat, loop, reverse,
conditional mute, velocity → parameter, agent spawn, and custom (live-coded)
transforms. Three are dropped:

- **Route** and **split**: the track is the destination now. To send one
  motif to two sounds, ghost it on a second track. Key and velocity zones
  come back with instrument racks (§12).
- **Domain subscription**: the time domain is a track property. It chooses
  the clock and does nothing to the notes.

**The MIDI rack** replaces the transform graph and its separate canvas. It is
one MIDI effect holding parallel chains, each a list of MIDI effects. Every
chain gets the same input, and the outputs are merged. Each chain has an
optional **condition**, reusing the graph's edge conditions: always, a state
is live, or a runtime variable has a value. When no chain's condition holds,
the rack is silent; a rack without chains passes the notes through. Racks may
nest. Arbitrary graphs
no longer fit; a custom transform covers the odd case.

**Order of evaluation:** clip notes → slot offset → slot transpose → the MIDI
effects in order → instrument. The slot comes first, so a motif raised a
fifth still lands in the track's scale. A track transpose moves every clip on
the track; a slot transpose moves that one placement; they add up.

**Live input** runs through the devices that work on single notes
(transpose, scale, inversion, spectral map, conditional mute). Devices that
need the whole clip are skipped for live notes and marked *clip only* in the
device line. A MIDI rack passes live notes if all its devices can.

**Audio effects** keep the engine's insert chain: in order, before the
fader.

## 5. Clips and ghosts

A `clip.` payload shrinks to its notes, bars and beats per bar. Loop moves to
the slot. `MidiNote.voice` is removed: notes no longer name a destination.

**There is no separate ghost type.** Slots point at clips. A clip used in one
slot looks normal. A clip used in two or more looks like a ghost in all of
them, with a count. None of them is "the original": editing any of them edits
the motif everywhere, and the editor says so ("used in 3 slots").

| Gesture | Result |
|---|---|
| Drag a slot | Moves it to another slot or track |
| `Ctrl`+drag | Independent copy: a new clip |
| `Alt`+drag | Ghost: a new slot on the same clip |
| *Make unique* | Gives this slot its own copy of the clip |
| `Delete` | Empties the slot |

Dropping on an occupied slot replaces what was there. Each gesture is one
undo step.

Emptying the last slot of a clip **keeps the clip**. It stays in the browser,
marked as unused, because live code may still play it. *Delete unused clips*
in the browser clears them out.

Clips made in a slot are named after the track (`clip.bass_1`), so nobody has
to name an ordinary clip.

## 6. Time domains and launching

### One clock per domain

Today each clip session has a private clock. Subscribing to a domain only
copies its tempo, so two clips on `domain.drum` run equally fast but are not
aligned. From now on **every track in a domain runs on that domain's one
engine clock**, the one `DomainClockPublisher` already publishes for patches.

- Those clocks must be created **host-owned** (available since yse 0.4.0).
  Otherwise a patch's `.transport` could bend every track in the domain.
- A domain gains a **metre**: `beatsPerBar`, default 4.
- A new project has one domain, `domain.main` (120 BPM, 4/4), used by every
  new track. Playing together means sharing a domain. The toolbar tempo and
  the tempo fader keep working; the toolbar shows `domain.main`.
- A clip's length is free. A 5-beat loop in a 4/4 domain launches on the bar
  and then moves against it.

### Launching

- A launch waits for the next boundary of the **track's own domain**: `bar`
  (default), `beat`, or `none`, set per slot.
- Launching replaces what the track is playing, at that boundary. Until then
  the slot is **queued** and blinks. Launching another slot first replaces
  the queued one.
- **Stopping a track** follows the same boundary. *Stop all* and panic are
  immediate.
- **When nothing is playing in a domain**, the launch is immediate and that
  moment becomes the domain's bar 1. You never wait for a bar nobody hears.
  The bar origin is kept in Phi; the engine clock itself is not reset, so a
  patch reading it still counts from when the clock was published.
- **A scene** launches its row: every track on its own domain's boundary. An
  empty slot in the row leaves that track alone. A row across two domains
  therefore starts at two moments, and that is intended.
- **Changing a track's domain while it plays** relaunches the slot on the new
  domain's next bar.
- **Toolbar Play** relaunches the slots that were playing at the last stop.
  If there are none, it launches the selected slot. **Toolbar Stop** stops
  every track.
- **Pause is removed.** A shared clock cannot be frozen for one track.

### What the engine must add

`ClipTransport` starts at the clock's current beat, and counts its loop from
the clock's **beat 0** (`clipTransport.h`, `evaluateWindow`). On a long-running
shared clock, a launched clip would come in mid-loop, and a non-looping clip
would never sound, since its start beats are already in the past. The engine
therefore needs:

- **play at beat B**: silent until B; the clip's beat 0 is at B.
- **stop at beat B**: no note starts at or after B; sounding notes are
  released at B.
- When one clip stops and another starts at the same B on the same synth, the
  releases come **before** the new notes.

Each track then uses two transports and alternates between them: the old one
stops at B, the new one plays at B, on the audio thread.

## 7. The Tracks surface

One surface replaces three. `SurfaceId` goes from seven to five: Scene,
Patcher, Code, State, Tracks (`Ctrl+5`). It is the surface a new project opens
with.

```text
┌─────────┬──────────────────────────────────┬──────────────┐
│ BROWSER │  bass    keys    ┌ drums ─────┐  │ verb  MASTER │
│         │                  │ kick  hat  │  │              │
│ clips   │ ▶ intro ▶ pad    │ ▶ k1  ▶ h1 │  │          ▶ 1 │
│ devices │ ▶ walk  ◌ intro  │ ▶ k2       │  │          ▶ 2 │
│ presets │   +       +      │   +     +  │  │              │
│ patches │ ■ 2.3   ■ 1.1    │ ■      ■   │  │       ■ ALL  │
│         │ sends · fader · meter · M S ●    │              │
├─────────┴──────────────────────────────────┴──────────────┤
│ CLIP | DEVICES   piano roll, or the track's device line   │
└───────────────────────────────────────────────────────────┘
```

- **Columns.** One per track: name, slots, a status row, the strip. Groups
  are frames around their tracks. Returns and master are pinned right.
- **Status row.** Always visible, also when the playing slot is scrolled
  away: which clip plays, its position, what is queued, and a stop button.
  Tracks play independently, so this matters more than rows.
- **Strip.** Sends, fader, meter, mute, solo, arm, domain. As now: no solo on
  returns, a meter per output on master.
- **Detail area.** Follows the selection. Selecting a slot shows **Clip**: the
  piano roll plus the slot's settings, with the track's interpretation behind
  the notes as a dim layer. Selecting a track header shows **Devices**. Tabs
  switch between them. The area can be resized and collapsed.
- **Device line.** Devices from left to right in three sections: MIDI effects,
  instrument, audio effects. Each has a name, an on/off switch and its
  parameters. Drag to reorder; a device only goes where its type fits.
- **Browser.** Clips, devices, presets and patches, with a search field. Drag
  onto a track, a slot or the device line. It can be collapsed. An instrument
  dropped beside the tracks makes a new track.

## 8. Recording and playing in

The keyboard is for getting notes in and trying sounds. It is not designed as
a live-performance path.

- **Arm** one track at a time, on its strip. The armed track plays from MIDI
  input through its single-note devices (§4).
- **Recording stores the raw notes**, before any device, as now.
- **Recording into an empty slot** of the armed track makes a new clip.
  Recording on a playing slot overdubs. Loop passes, per-pass undo and
  auto-extend are unchanged (midi-recording §3).
- **Metronome and count-in** use the armed track's domain, its clock, metre
  and bar origin.
- Clicking a note in the roll previews it through the selected track.

Decided while building it (#693):

- Recording belongs to a slot that plays: it is launched first when it does not. It
  ends when the track stops or plays something else, and goes on when the same slot
  starts again.
- The count-in only applies in a silent domain. When something plays there, the next
  bar is the start.
- A new take in an empty slot is one undo step for the clip and one per pass. With
  auto-extend a take is one pass: the clip grows and never starts over on the player.
- A finished note is heard from the next repeat on, and written when its pass ends.
- The armed track and the recording are performance state: not saved, not in a state.

## 9. States

A state's **clips** slice becomes a **slots** slice, because a ghosted clip no
longer says which track plays it. An entry is a track, or a track plus a slot
ID: "this track plays slot s1" or "this track is stopped". Tracks that are not
listed are left alone. Slots launch through the normal path, so each waits for
its own domain's boundary.

A capture leaves out a track that plays a clip from code in none of its slots
(#739): a state cannot name that clip, and "stopped" would end it. A track that
plays nothing is captured as stopped, also while a launch waits.

A capture during a recording (#693) holds the slot that is recorded into as playing,
because it is a slot of the project like any other. While the recording waits for its
bar, the track is captured as stopped. Entering a state that names the same slot does
not end the recording.

Slot IDs do not change when slots are reordered. Moving a slot to another
track rewrites the states that name it, in the same undo step. A missing slot
is skipped with a notice.

The **mix** slice points at tracks and groups. Variables and tempos are
unchanged. State conditions on MIDI rack chains follow state renames, as graph
guards do now.

## 10. Live code

```python
track.bass.play(clip.intro)               # any clip, slot or not
track.bass.play(clip.intro, transpose=7)
track.bass.launch(2)                      # the second slot
track.bass.stop()
track.drums.stop()                        # every track in the group
track.stop()                              # every track
track.bass.note(60)
track.bass.volume = 0.6
track.bass.filter.cutoff = 800
```

`set` and `fade` work on a track (its volume) and on a device
(`track.bass.filter.fade("cutoff", 800, 8)`). What code sets is not saved, and holds
until that same value changes in the project. A volume goes straight to the engine
channel, which carries the track's address as its bus name while it sounds; the host
listens in for the fader. Everything else goes through `phi.ctl.track.…`.

`voice`, `mix` and `fx` disappear as namespaces. `clip` stays, but only to
name clips: `clip.intro.play()` raises an error that points to
`track.<name>.play(...)`, since a clip alone has no sound. `play` and `launch`
follow launch quantisation; `quantize="none"` overrides it.

On `track`, a verb or property always wins over a track or device of the same
name, so each one must be in the reserved names (§3). The old `pause`, `loop`,
`send` and `fire` are not verbs here: they stay free as names, and a `loop`
device is called `loop` by default.

## 11. Patches

- **As an effect:** a patch is an audio-effect device, dragged from the
  browser. A patch can be an effect in only one place, as now.
- **As a source:** a patch plays on a track's bus. The patcher's bus picker
  lists tracks, groups, returns and master. A patch dropped on a track from the
  browser asks which of the two it is; dropped beside the tracks, it is the source
  on a new track.
- **As an instrument:** not yet. A clip cannot send notes into a patch; that
  needs an engine feature of its own (patcher §4).

## 12. Out of scope

Later, each with its own design:

- **Instrument and effect racks, zones, macros.** The natural next step.
- **Patches as instruments.**
- **Slots remembering values of any device.** Transpose and offset cover the
  common case.
- **Sending one track's MIDI to another**, to layer clips on one instrument.
- **Follow actions, gate/toggle launch, legato launch.** States and live code
  already cover sequencing between clips.
- **App-wide presets.** They are per project for now, because sample and bank
  files live in the project.

Not planned: pan, an arrangement timeline, audio clips.

## 13. Decisions (2026-12-19)

Made in the design discussion:

1. **One Tracks surface** replaces Racks, MIDI and Mix.
2. **Interpretation lives on the track**, not the clip.
3. **Ghosts are shared clips**, with no separate type and no original.
   Ordinary clips need no extra work.
4. **Transpose is both** a track device and a slot setting.
5. **Tracks run in their own time domain.** Playing together means sharing
   one.
6. **States are the global layer.** Scenes are only a row of launch buttons.
7. **One clip at a time per track.**
8. **Devices belong to their track.** Presets are copies.
9. **The keyboard is for input and experimenting**, not live performance.
10. **No compatibility** with existing projects.

Chosen while writing this, and easy to change:

11. The transform graph becomes the MIDI rack with conditional chains (§4).
12. Emptying a clip's last slot keeps the clip in the browser (§5).
13. The first launch in a silent domain is immediate and sets bar 1 (§6).
14. Pause is removed (§6).
15. Presets are stored per project (§3).
16. A track with a name that live code uses gets a number (§3, #707).

## 14. How it is built

The new stack is built **next to** the old one, so `develop` keeps working
after every merge. The `track.` kind, its engine side and the Tracks surface
are added while `voice.`, `synth.`, `fx.`, `mix.` and their surfaces still
run. One final issue removes the old stack, its docs and its tests. Until
then, Tracks sits last in the rail.

The issues and their order are in epic #680.
