# Tracks

The Tracks surface (`Ctrl+8`) shows the project's tracks side by side, one
column each, with their mixer strips. The returns and the master stay at the
right.

This surface is new and still growing. It will take over from the MIDI, Racks
and Mix surfaces, which keep working until then. For now it has the columns and
strips. You cannot launch clips here yet, or edit a track's instrument and
effects. A track you add has no instrument, so it makes no sound yet. A new
project starts with one track that has one, `lead`.

## Tracks, groups and returns

Press `+` at the top to add one of these:

- **Track**: a column with a strip and a time domain.
- **Group**: a frame around its tracks, with a strip of its own that they all
  run through.
- **Return**: a strip that other strips send to, for example for a shared
  reverb. A return cannot be in a group.

| Action | How |
|---|---|
| Rename | Click the name. Press `Enter` or click elsewhere to confirm. |
| Change the colour | Open the column's `⋯` menu and pick one. |
| Duplicate | `⋯` menu. A group is copied with everything in it. |
| Delete | `⋯` menu. A group goes with everything in it. |
| Move | Drag the grip at the left of the name. |

A right-click on the name row opens the same menu.

- **Names** are made lowercase, with `_` for spaces. A name that is taken gets a
  number. Everything that refers to the track follows the new name.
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

## The other areas

The browser at the left and the detail area at the bottom can be opened with
their arrows. Drag the top edge of the detail area to resize it. Both are empty
for now.

## Undo

`Ctrl+Z` and `Ctrl+Shift+Z` undo and redo what you did on this surface while it
has the focus. One drag of a fader is one step. The master fader is not part of
it.
