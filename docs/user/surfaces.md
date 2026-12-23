# Surfaces

A surface is one of Phi's eight views of the project. Each one has a rail
button and a `Ctrl+<n>` shortcut. They are listed here in rail order. Their
keyboard shortcuts are on the [keyboard shortcuts page](keyboard-shortcuts.md).

Most items you create on a surface are named project items: clips, patches,
scripts, states, synths, effects, voices and mix buses. They share the same
basic actions. You can create them, duplicate them, rename them, delete them,
put them in groups, and drag them to reorder or regroup. Each one also has a
dotted address, for example `clip.drums.intro`.

- **Renaming refactors.** Everything that refers to the item by name follows
  the new name.
- **Deleting warns.** If other items still refer to the one you are deleting,
  Phi lists them first.
- Every such edit can be undone, and it is saved with the project.

Two fingers on a touchpad scroll. On a canvas and in the 3D view they pan, and a
pinch zooms. Over a fader, a slider, a node or the edge between two panes they
change nothing. To move one of those, press and drag.

## Scene (`Ctrl+1`)

The Scene surface shows the spatial field in 3D. A MIDI clip whose
transformation chain has a spawn transform places agents in the field while it
plays, and each agent draws as a glowing dot in its voice colour: a bright core
inside a soft halo. A faint grid marks the ground plane, with the two axes
through the origin a little brighter. Up is +Z.

The view is driven with the mouse:

| Action | What it does |
|---|---|
| Left-click an agent | Select it (a bright shell rings it) and grab it |
| Drag a grabbed agent | Pull it across the screen at its own depth; release to let it go |
| Left-drag empty space | Orbit the camera around its target, and clear the selection |
| Right- or middle-drag, or two fingers on a touchpad | Pan the camera |
| Scroll wheel, or pinch on a touchpad | Zoom in and out |

The 3D view draws through Flutter GPU. If it cannot start on your machine (for
example, when the graphics driver has no Impeller support), the surface shows a
"3D view unavailable" notice instead. The field keeps running either way.

## Patcher (`Ctrl+2`)

The patcher is a node-and-cable editor for the engine's own objects, in the
spirit of Max and Pure Data. A patch can make sound on a track or be an
audio effect there. It has its own page: [The patcher](patcher.md).

## Code (`Ctrl+3`)

The Code surface is a Python editor for live coding against the engine.

- **Script library** (left): the project's scripts. A new project starts with
  a `scratch` script. Select a script to open it in the editor. Your edits are
  saved into the project as you type.
- **Evaluate**: `Ctrl+Enter` runs the block under the cursor. The block
  flashes when it runs. A Python error appears in a strip under the editor,
  and the flash turns red when the error comes from the block you just ran.
  Evaluation only works in a build that includes Python. Otherwise nothing
  runs. What you evaluate is not saved; only the script text is.
  If Phi's own names (`track`, `clip`, …) could not be loaded, the error of
  the first line that uses one says why; other Python still runs.
- **`fresh` toggle** (header): off by default, so each evaluation adds to
  what is already running. When it is on, every evaluation first cancels
  everything earlier evaluations started.
- **Completion**: after a `phi` namespace and a dot (`track.`, `clip.`, …)
  the editor offers the project's actual items. After an item's name and a
  dot, it offers that item's methods. After a track that is its devices too, and
  after a device its parameters. Plain Python lines get no suggestions.
- **Projection mode** (the toolbar toggle) shows the code with whole-line
  comments hidden and blank-line runs collapsed.

### Playing tracks from code

`track` plays the [tracks](tracks.md) of the project. A track in a group is
`track.drums.kick`.

| Code | What it does |
|---|---|
| `track.bass.play(clip.intro)` | Plays a clip, whether it is in a slot of the track or not. |
| `track.bass.play(clip.intro, transpose=7)` | The same, seven semitones up. |
| `track.bass.launch(2)` | Launches the second slot. |
| `track.bass.stop()` | Stops the track. |
| `track.drums.stop()` | Stops every track in the group. |
| `track.stop()` | Stops every track at once. |
| `track.bass.note(60)` | Plays a note through the track's devices. `note(60, 40)` also gives a velocity, from 0 to 127. |
| `track.bass.off(60)` | Releases that note. `off()` releases all notes from `note`. |
| `track.bass.volume = 0.6` | Sets the fader, from 0 to 1. Groups and returns have one too. |
| `track.bass.fade(0.6, 8)` | Moves the fader there in eight ticks. |
| `track.bass.filter.cutoff = 800` | Sets a parameter of the device called `filter`. |
| `track.bass.filter.fade("cutoff", 800, 8)` | Moves it there in eight ticks. |

- **`play`, `launch` and `stop` wait** for the next bar, or for what the slot says.
  `quantize="beat"` or `quantize="none"` waits for the next beat or not at all.
- **Parameters** are the numbers in the device, in lowercase with `_` for spaces.
  Completion lists them. `active` switches the device on (1) or off (0). A value
  outside the range becomes the nearest one inside it.
- **Nothing here changes the project.** A volume or parameter holds until you change
  that same setting yourself. The fader on the track moves along; the knobs in a
  device keep showing the saved value.
- **`track.bass.volume` is where the fader stands now**, also after a state or your
  hand moved it. `fade` starts there. While you drag, code follows a moment behind.
- **A muted track** stays silent when code moves its fader.
- **Names follow the project**: `bass = track.bass` keeps working after you rename
  the track, and so do a clip and a device.
- **A name that does not exist** gives an error that lists what there is.

## State (`Ctrl+4`)

The State surface is a canvas of states (rounded squares) and transitions
(arrows) for moving a performance between sections.

- Right-click empty canvas and choose *new state* to add one there. Right-click
  a state to *duplicate* or *delete* it.
- Drag a state to move it. Drag one of its corner pins onto another state to
  draw a transition.
- Exactly one state is **live**. It is marked `● LIVE`.
- Click a transition arrow to **arm** it. Its target shows an `▲ ARMED`
  capsule. Click that capsule to **fire** the transition, which makes the
  target live and clears every arm.
- Click a state to select it. The inspector on the right then shows its name
  (edit it to rename), its address, the slices it captures, what happens on
  entering it, and its transitions.

A state can hold **slices**: parts of the performance that come back when the
state goes live. *capture* stores a slice as it is now, `×` removes one entry,
and *clear* removes the whole slice. A state changes nothing that it did not
capture.

- **Clips**: the clips that play from the MIDI surface.
- **Slots**: for each track that has clips, the clip that plays, or *stopped*.
  A clip that still waits for its beat does not count. A track is left out while
  code plays a clip on it that is in none of its slots, or plays one with other
  settings than its slot, such as another transpose. When the state goes live, each
  track starts or stops on the next bar or beat of its own time domain. A track that
  already plays the right clip plays on, and the state does not touch a track that
  was left out. Remove the entry of a track to have the state leave it alone too.
- **Mix**: the volume and mute of every strip on the Mix surface and of every
  track, group and return.
- **Variables** and **tempos**: the value of each variable, and the tempo of each
  time domain.

Renaming a track, or moving a clip to another slot or track, does not break a
state. If the state already had an entry for that other track, the moved clip
replaces it. A slot that was deleted is skipped with a notice, and shows as
*missing* in the inspector.

Which state is live and which transitions are armed is performance state. It
is not saved. When a project opens, its first state is live.

## MIDI (`Ctrl+5`)

The MIDI surface is a piano-roll clip editor.

- **Clip library** (left, collapsed by default): the project's clips. Select
  one to edit it, and play or loop clips from the list.
- **Piano roll**: click to add a note, drag a note to move it, drag its edges
  to resize it, and shift-drag to marquee-select. A velocity lane below the
  roll lets you click or drag to paint velocities. The keyboard caret (arrows
  to move, `Enter` to drop a note) is listed on the
  [shortcuts page](keyboard-shortcuts.md#piano-roll).

  A clip opens on the pitches of its notes. Scroll with the wheel, the scrollbar at
  the right or a middle-drag to reach all others, from 0 to 127. The top left
  corner shows which pitches are in view. You can also turn the wheel while you
  drag a note. `Ctrl`+wheel zooms in time, `Ctrl+Shift`+wheel in pitch. Two fingers
  on a touchpad scroll the roll, and over the velocity lane they scroll it in time.

  `Ctrl+C`, `Ctrl+X` and `Ctrl+V` copy, cut and paste the selected notes, also into
  another clip and between this surface and the Tracks surface. Drag over an empty
  part of the other roll first, so that it has the focus. A paste starts at the beat
  of the caret. Without a caret it comes after the copied notes, or at the same beats
  when the clip does not have those notes there. The notes keep their pitches, and
  with `auto-extend` on the clip gets longer when they don't fit.
- **Transformation chain** (right): a sidebar of transforms that turn the
  notes you wrote into the notes that play. Examples are transpose, scale,
  quantise, routing to voices, and loop. The transformed result is drawn dimly
  behind your notes as a "ghost".
- **Recording**: arm recording, then play, to capture incoming MIDI into the
  clip. Arming while the clip is already playing punches in. Stopping or
  disarming ends the take and keeps its notes. The metronome and the count-in
  live in the top toolbar.

## Racks (`Ctrl+6`)

The Racks surface is where you define the instruments and effects that voices
and mix buses use. It has three panes:

- **Definitions** (left): the project's SYNTHS and EFFECTS. Add a synth (sine,
  va, fm, sampler) or an effect from each section's add menu.
- **Editor** (centre): the selected definition's parameters. One slider drag
  is one undo step. A screen reader hears a slider with its unit and moves it in
  steps, each one an undo step. FM synths browse the patches of an imported DX7 bank, and
  samplers import an SFZ file or a single sample. Imported files are copied
  into the project.
- **Voices** (right): one card per voice. Each card has its colour, its name,
  an arm toggle (play the voice from your MIDI input), internal or external
  kind, the synth it plays (internal) or the MIDI channel (external), and the
  mix bus it goes to. A one-octave test strip below the cards plays the armed
  voice from the mouse.

## Mix (`Ctrl+7`)

The Mix surface is the mixer: a rack of channel strips, with master pinned on
the right.

- **Strips** have a fader with a peak meter, mute and solo, and the voice
  colour. Click a strip's name to rename it. Its `×` removes the strip. Master
  can be neither renamed nor removed. Master shows one meter per speaker
  output.
- **`+`** adds a channel, a group, or a return bus.
- **Groups**: drag a strip's handle onto a group to put it in the group, onto
  another strip to reorder, or onto the open rack to take it out of the group.
- **Returns** sit in their own section beside master. They have no solo.
- **SENDS** (under each strip): add an aux send to a return. Each send has a
  level, a pre/post-fader toggle and a remove `×`. A screen reader raises and
  lowers this level, and the fader of a strip, in steps of 5 %.
- **INSERTS** (under each strip): the strip's insert-effect chain. Place an
  effect from the Racks definitions, reorder it, or move it to another bus. A
  patch can also be placed here as an insert. See
  [The patcher](patcher.md#placing-a-patch).

## Tracks (`Ctrl+8`)

The Tracks surface has one column per track, with its clips and mixer strip.
Below them you edit the notes of the selected clip, or the instrument and effects
of the selected track. It will take over from MIDI, Racks and Mix, and is being
built next to them. It has its own page: [Tracks](tracks.md).
