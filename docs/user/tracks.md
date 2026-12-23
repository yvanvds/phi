# Tracks

The Tracks surface (`Ctrl+8`) shows the project's tracks side by side, one
column each, with their clips and mixer strips. The returns and the master stay
at the right. Below them is the clip or the track you select.

This surface is new and still growing. It will take over from the MIDI, Racks
and Mix surfaces, which keep working until then. A track you add has no instrument
until you [choose one](#devices). A new project starts with one track that has
one, `lead`.

## Tracks, groups and returns

Press `+` at the top to add one of these:

- **Track**: a column with a strip and a time domain.
- **Group**: a frame around its tracks, with a strip of its own that they all
  run through.
- **Return**: a strip that other strips send to, for example for a shared
  reverb. A return cannot be in a group.

| Action | How |
|---|---|
| Select | Click the name row. |
| Rename | Click the name of the selected track. Press `Enter` or click elsewhere to confirm. |
| Change the colour | Open the column's `⋯` menu and pick one. |
| Duplicate | `⋯` menu. A group is copied with everything in it. |
| Delete | `⋯` menu. A group goes with everything in it. |
| Move | Drag the grip at the left of the name. |

A right-click on the name row opens the same menu.

- **Names** are made lowercase, with `_` for spaces. A name that is taken gets a
  number, and so does one that live code uses itself, such as `stop` or `volume`:
  `stop` becomes `stop_2`. Everything that refers to the track follows the new
  name.
- **A patch that plays on a track** follows it too when you rename or move it. When
  you delete the track, the patch stops.
- **A duplicated track** uses the same clips as the original. A patch used as an
  effect is not copied, because a patch can be an effect in only one place.
- **Deleting** something that is still used shows what uses it first. Deleting a
  return also removes the sends to it.

### Dragging

A line or a frame shows where the column will go:

- on the left or right half of a column: in front of it or after it;
- on the right half of a group's own column: first in the group;
- on the right edge of a group's frame: last in the group;
- on the free room next to the tracks: out of the group, after the others.

Returns can only be moved among the returns.

## Clips

Each track has a column of slots, and a slot holds a clip: a motif. The track
decides how it sounds, so the same clip sounds different on another track. A slot
shows the clip's name and its length in bars (`4b`).

| Action | How |
|---|---|
| Launch | `▶` on the slot. |
| Launch a whole row | `▶` with the row's number, in the master column. Tracks with an empty slot in that row play on. |
| Make a new clip | `+` in an empty slot. |
| Record | `●` on a slot of the armed track. See [Playing and recording](#playing-and-recording). |
| Edit | Click the slot. See [Editing a clip](#editing-a-clip). |
| Import a MIDI file | Drop it on a slot. It replaces what was there. |
| Move | Drag the slot to another slot or track. |
| Copy | `Ctrl`+drag. The copy is a new clip. |
| Ghost | `Alt`+drag. See [Ghosts](#ghosts). |
| Rename, empty and more | Right-click the slot. |

While you drag, the label at the pointer says `move`, `copy` or `ghost`. You can
press or let go of `Ctrl` and `Alt` until you drop. That helps when your desktop
uses `Alt`+drag to move windows: start the drag, then press `Alt`. A slot you drop
on is replaced.

Click a slot to use the keys: the arrows select another slot, `Enter` launches it,
`Delete` empties it, and `Ctrl+D` copies it into the next empty row. See
[Keyboard shortcuts](keyboard-shortcuts.md#tracks).

Emptying a slot does not delete its clip. You still find it in the
[browser](#the-browser).

### When a clip starts

A track plays one clip at a time. A clip you launch waits for the next bar of the
track's time domain, and blinks until then. It then takes over from the clip that
was playing. When nothing plays in that domain, it starts at once.

The slot's menu sets what it waits for: `launch on the bar`, `launch on the beat`
or `launch at once`. With `loop` off, the clip plays once.

### When the time domain is gone

A track whose time domain no longer exists cannot play. The `▶` and `●` on its clips
are disabled, and `▶` says why when you point at it. The list at the bottom of the
column shows, for example, `drum is gone`.

Choose another time domain in that list, and the clips play again. `main` comes back
by itself when you open a project without it, also one from before Phi had `main`.
It then runs at 120 BPM in 4/4.

### What plays

Below its slots, every track shows:

- the clip that plays, and where it is: bar and beat, so `2.3` is the third beat
  of the second bar;
- after `→`, the clip that comes next, or `stop`;
- a stop button. The track stops where a launch of that slot would start: on the
  next bar, unless its menu says otherwise.

`■ ALL` in the master column stops every track at once. `Play` in the toolbar then
starts the same clips again. If nothing was playing, it launches the selected slot.

### Ghosts

A clip can be in several slots. Those slots are ghosts of each other: they have an
outline instead of a fill, and `×3` says how many there are. None of them is the
original. A change to the notes changes all of them, and so does a new name. Point
at one or select it to light up the others.

`make unique` in the slot's menu gives that slot its own copy of the clip.

### Editing a clip

Click a slot to open its clip in the detail area at the bottom, under *CLIP*. The
notes are in a piano roll with a velocity lane, which works as on the
[MIDI surface](surfaces.md#midi-ctrl5):

- click to add a note, drag a note to move it, and drag its edges to resize it. You
  hear a note you click or add, as the track plays it live;
- `Shift`+drag selects several notes;
- `Ctrl+C`, `Ctrl+X` and `Ctrl+V` copy, cut and paste them, also into another clip;
- the wheel scrolls to higher and lower pitches. The clip opens on the pitches of
  its notes;
- the row above sets the length of the clip, in bars and beats per bar, and the
  snap. With `auto-extend` on, a note past the end makes the clip longer.

The keys are on the [shortcuts page](keyboard-shortcuts.md#piano-roll).

Behind your notes you see, dimly, what the track plays: the notes after the slot's
settings and the track's MIDI effects. When they are much higher or lower than
your own, scroll to see them. Select another ghost of the clip to see what
that track makes of it. A line moves through the notes while this slot plays.

At the left are the settings of the slot. They change only this slot, not the clip:

- **transpose**, in semitones;
- **start at beat**: where in the clip it starts. A loop continues with what came
  before that beat, a clip that plays once leaves it out;
- **loop** and **launch**, as in the slot's menu.

When the clip is in more slots, it says so there: `used in 3 slots`. A change to the
notes or the length changes all of them. Press `make unique` first to change only
this one.

`import` puts a MIDI file in the slot, as a new clip. You can also drop the file on
the editor. `export` saves the clip as a MIDI file: the notes you wrote, without
what the slot and the track do to them.

## Playing and recording

Press `●` on a track's strip to **arm** it. The track then plays from your MIDI
input, with its own instrument and MIDI effects. One track can be armed at a time.
Press `●` again to disarm it. Which track is armed is not saved.

The slots of the armed track have a `●` too. Press it to record:

- **in an empty slot**: this makes a new clip, and recording starts on the next bar.
  The slot blinks until then;
- **in the slot that plays**: what you play goes on top, from that moment on;
- **in another slot with a clip**: the slot is launched, and what you play goes on
  top from its start.

`●` is red while it records. Press it again to stop recording: the clip plays on.
Recording also ends when the track stops or plays another clip, when you arm another
track, and on `PANIC`. The notes are kept.

- **Your notes are saved as you played them**, before the MIDI effects. Change an
  effect later, and the recording changes with it.
- **At the end of the clip**, `auto-extend` in the [piano roll](#editing-a-clip)
  decides. When it is on, the clip gets longer and you keep going. When it is off, the
  clip starts over and you add to it on every pass.
- **Undo** takes back one pass at a time. With `auto-extend` on, a recording is one
  pass. The new clip in an empty slot is a step of its own.
- **You hear a recorded note** from the next time the clip comes round. In the piano
  roll it is dim until its pass is saved.

While a track is armed, the [metronome](workstation.md#top-toolbar) clicks in that
track's time domain, on its bars. The count-in works when nothing plays in that
domain yet: the click counts one or two bars, and then recording starts. Otherwise
you come in on the next bar.

Starting a clip on another track does not disturb the recording, whether you do it by
hand, with a state or from code. A state you capture while recording remembers that
this slot plays, not that you were recording.

## The strip

- **Fader and meter.** Drag the fader, or click to set it. A screen reader raises
  and lowers it, and the level of a send, in steps of 5 %.
- **`M`** mutes. **`S`** solos: only soloed tracks are heard. Returns have no
  solo, and stay audible while something else is soloed.
- **`●`** arms a track. See [Playing and recording](#playing-and-recording).
- **Time domain** (the list at the bottom, on tracks only): the clock the track
  runs on. New tracks use `main`. If it is gone, the list says so: `main is gone`.
  See [When the time domain is gone](#when-the-time-domain-is-gone).

### Sends

A send feeds part of a strip to a return. `+ send` appears once there is a return
to send to. Each send has:

- the **return** it goes to;
- a **level** bar: drag it up or down;
- **`POST`** or **`PRE`**: taken after the fader, so it follows it, or before;
- **`×`** to remove it.

A return can send to another return, but not in a circle.

### Master

Everything ends up in the master. It has a fader and one meter per speaker
output. Its level is saved with the project.

## Devices

Select a track to see its devices in the detail area at the bottom, under
*DEVICES*. They work
from left to right, in three sections:

1. **MIDI effects** change the notes before they are played.
2. **Instrument** plays them: a sine, VA, FM or sampler synth, or `external
   MIDI`, which sends the notes to a hardware synth on a channel you set.
3. **Audio effects** change the sound, before the fader.

A group or a return has no notes of its own, so it only shows audio effects.

| Action | How |
|---|---|
| Add | `+` next to the section's title, or drag it from the [browser](#the-browser). A new instrument replaces the old one. |
| Switch on or off | The switch on the device. |
| Rename | Click the name. |
| Reorder | Drag the grip at the left. A device stays in its own section. |
| Save as a preset | `save` on the device. See [Presets](#presets). |
| Remove | `×` on the device. |
| Change a parameter | In the device itself. It works at once. A screen reader moves a slider in steps. |

- **Names** must differ within the track, because live code finds a device by
  its name. A few names, such as `volume` and `play`, belong to the track itself.
  The device says so when a name cannot be used.
- **`clip only`** marks a MIDI effect that needs the whole clip, such as
  `reverse`. Notes you play live skip it.
- **From code**, set a parameter with `track.bass.filter.cutoff = 800`. See
  [Playing tracks from code](surfaces.md#playing-tracks-from-code).
- **Live-coded transforms** are in the MIDI effects menu too, under *live code*.
  After opening a project, such a device does nothing until you run the script
  that defines it.
- **Banks, SFZ instruments and samples** are copied into the project, so save the
  project first.

### Patches

A patch can be an audio effect: the `+` of AUDIO EFFECTS lists the project's
patches under *patches*. The device has an `impact` slider, from dry to fully
processed, and `open in Patcher`, which shows the patch on its canvas. It works on
[left and right](patcher.md#left-and-right) separately, so wire both.

A patch can be an effect in only one place. `swirl · on bass` in the menu means
that `swirl` is already used on `bass`: picking it asks first, and then moves it
here. An insert on the Mix surface counts as a place too. If a device's patch is
gone or used elsewhere, the device says so and lets the sound through unchanged.

To let a patch *make* sound on a track, drag it from the browser to the track and
pick `play here`, or pick the track in the Patcher. Then start it in the Patcher.
See [Placing a patch](patcher.md#placing-a-patch).

### The MIDI rack

A `rack` is a MIDI effect with one or more **chains** of MIDI effects below each
other. Every chain gets the same notes, and what comes out is played together.

- `+ chain` adds a chain. The `+` in a chain adds an effect to it. You can also
  drag effects into a chain, out of it, or to another one.
- The list in a chain sets **when it plays**: `always`, while a state is live, or
  while a variable has a certain value. A chain that does not play now is dimmed.
- When none of its chains plays, the rack is silent. An empty chain, or a rack
  without chains, lets the notes through unchanged.

Variables are defined on the MIDI surface for now, in a clip's graph view.

## The browser

`›` at the left opens the browser. It lists the clips, devices, presets and patches
of the project, to drag to the tracks. The field at the top searches all of them.
Click a heading or a group to open or close it.

| Drag | To | Result |
|---|---|---|
| A clip | a slot | The clip is in that slot too: a [ghost](#ghosts) if it was in use already. It replaces what was there. |
| A device or a preset | a track, group or return | It goes last in its section. |
| A device or a preset | the device line | It goes where the line or frame shows. |
| A patch | a track, group or return | A menu asks: `use as an effect` or `play here`. |
| A patch | the device line | It becomes an effect. |
| An instrument, or a preset of one | the free room next to the tracks | A new track with that instrument. |
| A patch | the free room next to the tracks | A new track for the patch to play on. |

On the right edge of a group's frame, the new track goes in the group.

### Clips in the browser

`×2` behind a clip says how many slots use it. A dim clip marked `unused` is in no
slot, and no state uses it either.

- **Rename or delete** a clip or a group: right-click it, or use its `⋯` menu. The
  slots follow a new name. When you delete a clip that is still used, you first
  see what uses it. Its slots stay, without a clip to play.
- **Group clips:** `new group` in the `⋯` menu of *CLIPS* makes a group. Drag clips
  onto it. Drag one onto the *CLIPS* heading to take it out.
- **`delete unused clips`**, in the same menu, deletes all clips marked `unused`. It
  asks first. Live code may still play such a clip, and can no longer do so then.

You can undo all of this.

### Presets

A preset is the sound of one device, saved in the project. Press `save` on a device
to make one, and type a name for it in the browser.

A device made from a preset is a copy. Changing it changes neither the preset nor
other tracks, and it stays the same when you rename or delete the preset. A MIDI rack
is saved with everything in it.

### Patches in the browser

Behind a patch you see where it is used: `fx bass` when it is an effect on `bass`,
`src bass` when it plays there. Its menu opens it in the Patcher. See
[Patches](#patches).

## The detail area

Open and close the detail area with its arrow, and drag its top edge to resize
it. Selecting another track or clip opens it too. Its tabs switch between the
selected clip and the devices of the selected track.

## Undo

`Ctrl+Z` and `Ctrl+Shift+Z` undo and redo what you did on this surface while it
has the focus. One drag of a fader or a parameter is one step, and so is what you
type in a field in one go. The master fader is not part of it.
