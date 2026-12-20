# Tracks

The Tracks surface (`Ctrl+8`) shows the project's tracks side by side, one
column each, with their mixer strips. The returns and the master stay at the
right. Below them are the devices of the track you select.

This surface is new and still growing. It will take over from the MIDI, Racks
and Mix surfaces, which keep working until then. For now it has the columns,
strips and devices. You cannot launch clips here yet. A track you add has no
instrument until you [choose one](#devices). A new project starts with one track
that has one, `lead`.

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
  number. Everything that refers to the track follows the new name.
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

## The strip

- **Fader and meter.** Drag the fader, or click to set it.
- **`M`** mutes. **`S`** solos: only soloed tracks are heard. Returns have no
  solo, and stay audible while something else is soloed.
- **Time domain** (the list at the bottom, on tracks only): the clock the track
  runs on. New tracks use `main`.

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

Select a track to see its devices in the detail area at the bottom. They work
from left to right, in three sections:

1. **MIDI effects** change the notes before they are played.
2. **Instrument** plays them: a sine, VA, FM or sampler synth, or `external
   MIDI`, which sends the notes to a hardware synth on a channel you set.
3. **Audio effects** change the sound, before the fader.

A group or a return has no notes of its own, so it only shows audio effects.

| Action | How |
|---|---|
| Add | `+` next to the section's title. A new instrument replaces the old one. |
| Switch on or off | The switch on the device. |
| Rename | Click the name. |
| Reorder | Drag the grip at the left. A device stays in its own section. |
| Remove | `×` on the device. |
| Change a parameter | In the device itself. It works at once. |

- **Names** must differ within the track, because live code finds a device by
  its name. A few names, such as `volume` and `play`, belong to the track itself.
  The device says so when a name cannot be used.
- **`clip only`** marks a MIDI effect that needs the whole clip, such as
  `reverse`. Notes you play live skip it.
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

To let a patch *make* sound on a track, pick the track in the Patcher. See
[Placing a patch](patcher.md#placing-a-patch).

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

## The other areas

Open and close the detail area with its arrow, and drag its top edge to resize
it. Selecting another track opens it too. The browser at the left is empty for
now.

## Undo

`Ctrl+Z` and `Ctrl+Shift+Z` undo and redo what you did on this surface while it
has the focus. One drag of a fader or a parameter is one step, and so is what you
type in a field in one go. The master fader is not part of it.
