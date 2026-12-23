# The patcher

The Patcher surface (`Ctrl+2`) is a node-and-cable editor in the spirit of
Max and Pure Data. You build a patch from the audio engine's own objects. A
patch can make sound on a track or another bus, or be an audio effect there.

What every object does, with its inlets, outlets and arguments, is documented
in the engine's object reference:
<https://yvanvds.github.io/yse-soundengine/patcher/objects/index.html>. The
same documentation is built into Phi's reference panel (see below).

The surface has these parts:

- **Patches strip** (far left, collapsible): the project's patches.
- **Palette** (left): the OBJECTS and TUTORIALS tabs.
- **Placement bar** (top): where the patch plays, start/stop, snap, and the
  `EDIT` / `RUN` mode.
- **Canvas** (centre).
- **Reference panel** (right).

## Patches

Every patch is a named project item. The patches strip lists them in a tree
(open it with the `show patches` chevron). Use `+` to make a new patch or
group. The `…` menu on a patch duplicates, renames or deletes it. Drag a patch
to reorder it or move it between groups. Renaming refactors, and deleting
warns you when an insert still uses the patch. A project that has no patch
gets an empty one to start with. It stays empty and silent until you add
objects and press `START`.

A patch that plays goes on playing when you rename it, move it, or do that with a
group around it. Your edits come along too, and so does its undo history: `Ctrl+Z`
still undoes what you did before the rename or move. A `.value` with a name goes
back to its initial value.

One patch is open on the canvas at a time. Click another patch to switch. When
a project opens, or when you delete the open patch, Phi opens the first patch in
the strip, also when it is in a group. With no patch left, the canvas says so and
you make a new one from the strip.

## Edit mode and run mode

The canvas is in one of two modes. The placement bar shows which one: `EDIT`,
or `RUN` lit up. Toggle it with `Ctrl+E` or by clicking that indicator.

- **Edit mode** is for building the patch. A press anywhere on an object
  drags it, including faders and buttons. You can marquee-select, connect
  cables, delete, duplicate, copy, paste, nudge and undo.
- **Run mode** is for playing the patch. The controls (sliders, toggles,
  bangs, number boxes, …) answer the mouse, and nothing on the canvas moves
  or gets edited. Undo and redo are off too. You can still pan, zoom and use
  `Ctrl+0` to frame the patch.

Entering run mode clears the selection. The mode is not saved, so a patch
always opens in edit mode.

## Inserting objects

There are three ways to add an object (all in edit mode):

- **Drag from the palette.** The OBJECTS tab lists every engine object,
  grouped by category, with a search field that matches names and
  descriptions. Drop an entry on the canvas to create it there with its
  default arguments.
- **Double-click empty canvas.** An object box opens at that spot.
- **Press `N`.** The object box opens under the mouse pointer, or in the
  middle of the view if the pointer is not over the canvas.

In the **object box**, type the object's name, optionally followed by its
arguments, for example `metro 250` or `sine 440`.

- Completions appear as you type. They match the name with or without its
  `~`/`.` prefix (`sine` finds `~sine`), and they match descriptions.
  `Up`/`Down` move through them and `Tab` accepts one.
- `Enter` creates the object. If the name is already exact, that object is
  created. Otherwise the highlighted completion is.
- A few names belong to both a control and an audio object (`+`, `-`, `*`,
  `/`). Then the box asks you to `pick one`. Move the highlight with an arrow
  and press `Enter` again, or type the full id (`.*` or `~*`).
- Arguments are checked before the object is created. An unknown name or a
  wrong argument keeps the box open with the reason under it, so you can fix
  the typo.
- Some objects take a list of any length as their last argument, one word
  per element: `pack 0 0 0` makes three inlets, `unpack 0. sym` a float and a
  symbol outlet, and `prepend note 60` puts both words in front. The
  reference shows the whole list as that argument's value.
- `Esc`, or a click elsewhere, closes the box without creating anything.

Creating an object is one undo step.

## Objects

An engine object is drawn as a one-line box with its name and arguments, for
example `metro 250`. The `~`/`.` prefix is not drawn. Colour says what kind of
object it is: **audio (DSP) objects are blue**, control objects are grey.
Inlets are the dots on the top edge and outlets the dots on the bottom edge.

**Edit or retype an object** by double-clicking it in edit mode. The box turns
into a text field holding its line, already selected:

- Change the arguments and press `Enter`. The object updates in place.
- Type a different name, for example `saw 300` over `sine 440`, to **retype**
  it. The object is replaced, keeping its position and every cable that still
  fits the new object. If some cables do not fit, a banner says how many were
  dropped (`retyped · 2 cables dropped`). One `Ctrl+Z` brings back the old
  object, its arguments and its cables.

**GUI objects** (bang, toggle, number boxes, message box, sliders, menus,
keyboard, grid, breakpoint editor, presets, …) are drawn as the control
itself, with no box around it. Operate them in run mode, and drag them
anywhere in edit mode. In run mode, dragging a number box up or down changes
its value, and holding `Shift` makes the steps finer. While you type into a number box,
`Esc` puts back the previous value. Controls follow values that arrive over
cables, too.

In run mode a screen reader raises and lowers a slider, a dial and a mixer
fader in steps, and moves the note of the staff by a semitone. On the stepper,
a step is the same as a click on its upper or lower half. On the keyboard, each
step plays the next key for a moment.

A **message box** shows the message it holds now, which is what a click sends.
A list or a word message arriving on its inlet replaces that message without
sending it, and the box shows the new message. The replacement is not saved:
the patch keeps the text you typed, so the box shows that text again when the
patch is reopened or when you edit its text. A message box typed with several
words, such as `60 64 67`, sends them all as one list, and one that starts with
a word, such as `note 60 100`, sends a command. The box widens to show a long
message in full.

A **mixer fader** (`~gain`) is an audio object, but it is drawn as an upright
fader rather than a box: its left inlet takes the signal and its left outlet
sends it out, scaled by where the fader stands. Position 0, at the bottom, is
silence, and the tick beside the track marks unity gain (position 128 of the
default 158). In run mode, drag the fader, or click it to jump to where you
click. It moves in whole steps, 0.6 dB each by default. The gain glides to the
new position, and the right outlet sends the position. The fader also moves
when a number arrives on its left inlet. The position is not saved with the
patch, so a fader starts at 0.

The patch's **audio switch buttons** (`~ezdac` and `~ezadc`) are a `~dac` and
an `~adc` drawn as a button rather than a box: a speaker for `~ezdac`, a
microphone for `~ezadc`. The button is lit while the patch's audio is on. In
run mode, click it to turn the audio off, and again to turn it back on. Every
`~dac`, `~adc`, `~ezdac` and `~ezadc` in a patch turns the same switch, so the
buttons also go dark when a `stop` or a `0` reaches any of them. The inlets
and outlets carry audio as on `~dac` and `~adc`.

The **filter editors** (`~filtergraph` and `~zplane`) are drawn as the
editor rather than a box. Both send what you change as the list of
coefficients `~biquad` and `~cascade` take, and both keep their settings
when the patch is saved.

- `~filtergraph` draws the response of all its bands: frequency across, from
  20 Hz to 20 kHz on a logarithmic scale, and gain up and down, ±24 dB around
  the 0 dB line in the middle. Each band has a numbered handle; the band you
  edit has a filled one. In run mode, drag a handle sideways to change the
  band's frequency, and up or down to change its gain. A lowpass, highpass,
  bandpass, bandstop or resonant band has no gain unless its `gainmode` is
  on, so its handle stays on the 0 dB line and moves only sideways. Hold
  `Alt` and drag up or down, or turn the mouse wheel over a handle, to raise
  or lower the band's Q. The strip under the curve shows which band you edit:
  the arrows step to the band before or after it, and the menu sets its type
  (lowpass, peak/notch, low shelf, …). A band set from five coefficients has
  no handle. The number of bands is the `nfilters` argument, 1 by default.
- `~zplane` draws its filter as zeroes (rings) and poles (crosses) around the
  unit circle. In run mode, drag a pole or a zero to move it. Its partner, the
  mirror image across the horizontal axis, moves with it, so the filter stays
  real. A root dragged close to the horizontal axis lands on it. Tick
  **stable** in the strip below to keep the poles you move inside the circle,
  where the filter is stable.

**Right-click** an object for its context menu: *duplicate* and *delete*,
*encapsulate*, *open subpatch*, *make abstraction* and *de-encapsulate* on a
subpatch, and *open definition*, *open instance* and *detach* on an instance of
an abstraction (see below).

## Cables

- Drag from an outlet (bottom edge) to an inlet (top edge). You can also drag
  the other way, from an inlet back to an outlet. While you drag, the ports
  that would accept the connection light up. A connection that cannot work
  (for example audio into a control-only inlet) is refused, with a short
  banner saying why.
- Several audio cables into one inlet are added together, so you can mix
  without a `~+`.
- An audio cable that would close a loop, feeding a signal back into an object
  it came from, is refused (`signal loop`): such a loop can never play. Feed a
  signal back through `~tapin` and `~tapout` instead. The inlet does not light
  up while you drag.
- The cable from a `~tapin` is a link to its delay line, not audio, and is
  drawn as a grey double line. It goes only into the left inlet of a `~tapout`,
  the only inlet that lights up for it, and a `~tapout` takes one such link. A
  cable from the `~tapout` back into the `~tapin` is
  allowed, and that is how a patch makes echoes and feedback.
- A patch saved with a cable the audio engine refuses, such as one that closes
  a signal loop, opens without that cable, and a warning names the patch. The
  next save stores the patch without it.
- Cables are coloured by the kind of data their outlet sends:

  | Colour | Data |
  |---|---|
  | blue | audio signal |
  | lime green | float |
  | orange | integer |
  | magenta | bang |
  | violet | list |
  | grey | any |
  | grey, double line | link from a `~tapin` to its `~tapout` |

- Click a cable to select it, and press `Delete` to remove it.
- To **re-route** a cable, press just beside the port at one of its ends and
  drag. Drop it on another port to reconnect it there, or on empty canvas to
  delete it.

## Subpatches

A **subpatch** is a box that holds a patch of its own, like Max's `p`. Type
`patcher` into the object box, optionally followed by a name: `patcher gain`.
The name is shown on the box and in the window title.

**Open a subpatch** in its own window:

- in run mode, double-click the box;
- in edit mode (where a double-click edits the box's text), right-click it and
  pick *open subpatch*, or select it and press `OPEN SUBPATCH` in the
  reference panel.

Opening a subpatch that is already open brings its window to the front. The
window shows the objects inside the box on a full canvas, with the same
gestures as the main one: insert, connect, move, delete, copy and paste, in
the same `EDIT` / `RUN` mode as the main canvas (the window's bar shows it and
toggles it). A subpatch can hold subpatches of its own; the window title is
the path from the top, for example `fx › gain`.

**Inlets and outlets.** A subpatch has no pins of its own. Its inlets are the
`.inlet` (messages) and `~inlet` (audio) objects inside it, and its outlets
the `.outlet` and `~outlet` objects. Each takes one argument, the pin number,
and messages and audio share one numbering: `~inlet 0` and `.inlet 1` give the
box two inlets, the first for audio. Add, remove or renumber them and the box
changes with them. Inside the subpatch an inlet object shows only its outlet
(what comes in), and an outlet object only its inlet. A pin number that no
object claims is drawn but cannot be connected. A message sent into a
`~inlet` is dropped, so audio and messages need their own inlets.

Cables from the parent connect to the box like to any object. They belong to
the inlet or outlet object behind the pin: renumber that object and the cable
moves with it, delete it and the cable goes too.

**Editing.** Everything you do in a subpatch window is on the patch's one
undo history: `Ctrl+Z` in either window undoes the last edit, wherever it was
made. Deleting, duplicating, copying or pasting a subpatch box takes
everything inside it along. A subpatch with objects inside cannot be retyped
into another object (a banner says so). The contents are saved with the
patch.

**Encapsulate.** Select some objects and press `Ctrl+Shift+E` (or pick
*encapsulate* from the context menu) to move them into a new, unnamed
`patcher` box in their place. Cables between the selected objects stay as they
are. Each cable that ran between a selected object and one outside the
selection now goes through a new pin of the box: a `~inlet` or `~outlet` for
audio, a `.inlet` or `.outlet` for messages. Cables leaving the same outlet
share one pin. Pins are numbered left to right by where the outside end of
their cables sits. Inside, the objects move to the top left of the window,
with the inlets in a row above them and the outlets below. A selection that
holds an inlet or outlet object cannot be encapsulated (a banner says so),
because that object is a pin of the window it is in. A `~tapin` and the
`~tapout` it feeds have to move together: selecting only one of them is refused
too, because the link between them cannot go through a pin.

**De-encapsulate** is the reverse. Select a subpatch box and press
`Ctrl+Shift+D` (or pick *de-encapsulate*) to put the objects inside it back
in the window, where the box was. The box and its inlet and outlet objects
go, and every cable that ran through one of its pins now connects straight
from where it came from to where it went. Both are one step on the undo
history: `Ctrl+Z` puts everything back as it was.

The `patcher` tutorial (see [Tutorials](#tutorials)) is a gain subpatch to
play with and open.

A subpatch window closes when its box is deleted, when you switch to another
patch or open a tutorial, and when Phi closes. The reference panel shows a
selected subpatch's name and how many inlets and outlets it has.

### Spectral subpatches: `~pfft`

A `~pfft` is a box whose contents run once per spectral frame: each of its
signal inlets is cut into overlapping frames and transformed, the objects
inside work on the bins, and the result is transformed back to its outlets.
Type it with a name, a size and an overlap, for example `~pfft fx 1024 4`. The
window title is its name.

It opens and edits like a subpatch: double-click it in run mode, or pick
*open subpatch* or press `OPEN SUBPATCH` in edit mode. Undo, delete,
duplicate, copy and paste work the same, and take what is inside along.

What is different:

- **Its pins are its arguments**, not objects inside it: one signal inlet
  and one outlet unless its `inlets` and `outlets` arguments say otherwise.
  Inside, `~fftin 0` puts out the spectrum of inlet 0 (real part, imaginary
  part, bin index) and `~fftout 0` takes the spectrum outlet 0 is made from.
  `~fftin 0` wired to `~fftout 0`, real to real and imaginary to imaginary,
  passes the input through, `size` samples later.
- **No inlet or outlet objects inside.** `.inlet`, `~inlet`, `.outlet` and
  `~outlet` typed into a `~pfft`'s window are refused in the object box, and
  a paste that holds one is refused with a banner. A `patcher` inside a
  `~pfft` still takes its own pins from them.
- **No `~poly` inside**, at any depth: the engine refuses it.
- **No `~dac` or `~adc` inside**, at any depth: they do nothing there. The
  sound leaves through `~fftout` and the box's outlets.
- **No cord reaches inside.** A cord from the patch around it ends on the
  box's pins. To set an object inside, send a message by name: an
  `s cutoff` outside reaches an `r cutoff` inside, as in the `~pfft`
  tutorial.
- A `~pfft` is not de-encapsulated, and is not made an abstraction: those
  are for `patcher` boxes.

### Voices: `~poly`

A `~poly` plays several copies of what is inside it, called voices: the voices
of a polyphonic instrument, or several copies of an effect. What you build
inside is one voice. The `~poly` copies it, gives each copy its own state, and
adds up what the copies put out. Type it with a name, the number of voices and
its pins: `~poly <name> <voices> <inlets> <outlets> <messages> <steal>`. For
example, `~poly synth 8 1 1` is eight voices with one inlet and one signal
outlet. The window title is its name.

It opens and edits like a subpatch: double-click it in run mode, or pick
*open subpatch* or press `OPEN SUBPATCH` in edit mode. Undo, delete,
duplicate, copy and paste work the same, and take the voice along. Every
edit inside rebuilds the voices from the new contents, so what they hold
while they play, such as an envelope's level, starts over.

What is different:

- **Its pins are its arguments**, not objects inside it: `inlets` inlets,
  then `outlets` signal outlets, `messages` message outlets, and a last
  outlet that sends the number of the voice whose `.out` speaks, just before
  its message.
- **Inside, four objects reach the pins.** `~in 0` puts out the signal on
  inlet 0, the same in every voice. `.in 0` puts out the messages that reach
  this voice on inlet 0. `~out 0` adds the voice's signal to signal outlet 0.
  `.out 0` sends a message out of message outlet 0. No cable crosses the box:
  cables connect objects inside it to each other, and objects outside it to
  its pins.
- **Messages are routed to voices.** `midinote 60 100` goes to a free voice,
  and `midinote 60 0` goes to the voice playing 60. `note <message>` goes to a
  free voice. `target 2` sends what follows to voice 2, and `target 0` sends
  it to every voice, which is the default. A voice is busy while its
  `~thispoly` says so: send it the note's velocity, or an envelope, so the
  next note goes to another voice. `midievent` passes MIDI bytes to the
  `.polymidiin` objects in the voices. The `~poly` reference lists all its
  messages.
- To play it from a keyboard: `.notein` → `.pack` → `.prepend midinote` → the
  `~poly`'s inlet. Inside, `.in 0` → `.unpack` splits each note into pitch and
  velocity.
- **No inlet or outlet objects directly inside.** `.inlet`, `~inlet`,
  `.outlet` and `~outlet` typed into a `~poly`'s window are refused in the
  object box, and a paste that holds one is refused with a banner. A
  `patcher` inside a voice still takes its own pins from them.
- **No `~poly` inside another `~poly` or a `~pfft`**, at any depth: the engine
  refuses it. A `patcher` or a `~pfft` inside a voice is fine.
- **No `~dac` or `~adc` inside**, at any depth: they do nothing in a voice.
  Wire the `~poly`'s outlet to a `~dac` instead.
- A `~poly` is not de-encapsulated, and is not made an abstraction: those
  are for `patcher` boxes.

## Abstractions

An **abstraction** is a patch you use inside other patches, as many times as you
like. Each use is an **instance**: a subpatch box that holds a copy of the patch
and changes when the patch changes. Any patch can be used this way. Its `.inlet`,
`~inlet`, `.outlet` and `~outlet` objects become the pins of every instance.

**Make an instance** in any of three ways:

- type the patch's address into the object box: `patch.gain`, or
  `patcher patch.gain`. The completion list offers it;
- drag it from the *subpatchers* section of the palette;
- right-click an ordinary subpatch and pick *make abstraction* (or press
  `MAKE ABSTRACTION` in the reference panel). This makes a new patch named after
  the box, holding a copy of what it holds, and the box becomes its first
  instance. Its objects and cables stay as they were. `Ctrl+Z` makes the box
  ordinary again and leaves the new patch in the strip.

The box's name is what makes it an instance: `patcher patch.gain` follows
`patch.gain`. Retype the name to follow another patch.

**Edit the patch, not the box.** Right-click an instance and pick *open
definition* (or press `OPEN DEFINITION` in the reference panel). The patch opens
in its own window, titled with its address, with its own undo history. As soon as
you make an edit, every instance in every patch of the project follows, and so
does anything nested in them. `Ctrl+Z` in that window undoes the edit everywhere.
Objects that did not change keep their sound and their values: changing one
argument does not restart the others.

Cables from the parent stay connected through an edit. A cable moves to a new
inlet or outlet object when that object takes the same pin number and can carry
the same signal. If not, the cable goes and a banner on the parent's canvas says
how many went.

**Play one instance.** Each instance has its own objects, so a slider inside one
is not the slider inside another. In run mode, double-click an instance to open
its own window (or pick *open instance*). That window plays the instance and
stays in run mode, because its contents come from the patch. The patch's own
window plays the patch's objects, which are not the ones you hear unless that
patch is placed on a bus itself.

**Detach.** Right-click an instance and pick *detach* (or press `DETACH`) to keep
what the box holds and stop following. It becomes an ordinary subpatch named after
the patch. `Ctrl+Z` makes it an instance again, and it catches up with any change
it missed.

**A patch cannot contain itself.** The object box and the palette do not offer a
patch that would, directly or through another patch. If you type one anyway, the
box stays as it is and a banner says why.

**Renaming and deleting.** Renaming or moving a patch updates every instance.
If you then undo a step from before the rename that brings an instance back, that
box has the old address and is marked *not followed*. Retype its name.
Before deleting a patch that is in use, Phi lists the patches using it. Afterwards
their instances keep what they hold and keep sounding, but they can only be played,
and the reference panel marks the definition *not followed*. Detach one to edit it.
Undo the delete, or make a new patch at that address, and they follow again.

**Names of its own: `#0`.** Instances share a patch, so a plain name inside a
definition is one name across all of them: an `s pitch` in one instance reaches
the `r pitch` of another. Put `#0` in the name to give each instance its own.
`s pitch#0` in the patch reads `s pitch#3` in instance 3, and `r pitch#0` reads
`r pitch#3`, so they only reach each other. It works in any object's arguments,
anywhere in a name, for anything that shares by name: `value`, `coll`, `table`,
a `forward` target. It does not work where an argument has to be a number, and a
note keeps its text as you wrote it.

Select an instance to see its number in the reference panel, under *instance*.
Each box in a patch has its own number, and keeps it: through a save, through
edits to the patch, and through a detach. A duplicate or a paste gets a new one.
Each patch counts for itself, so two patches can both have an instance 3.

- The patch's own window shows and runs `pitch#0` as you typed it. An instance's
  own window shows the name it really uses.
- An ordinary subpatch inside the patch shares its instance's number. An instance
  nested inside the patch has a number of its own.
- To reach one instance from outside, use its number: `s pitch#3` in the parent,
  or `patch.song.send('pitch#3', 67)` from the Code surface.
- Detaching leaves the names as they are (`pitch#3`). *Make abstraction* on that
  box turns them back into `pitch#0`. In an ordinary subpatch that never was an
  instance, `#0` is only part of a name, until *make abstraction* makes it count.
- Don't use `#` and a number for anything else in a patch you nest inside another:
  it can be taken for an instance's number.

**Limits.** What an object saves beyond its arguments, such as a `.preset`'s slots
or a `.function`'s points, is not copied into a new instance. A name without `#0`
still reaches across instances, as it does across subpatches. A shared name can be
at most 63 characters long, and that counts the number in an instance.

## Selecting, moving and the grid

- Click an object to select it, `Shift+click` to add to the selection, and
  drag on empty canvas to marquee-select. `Esc` clears the selection.
- Drag a selection to move it. The arrow keys nudge it by one grid cell, and
  `Shift` with an arrow by one major cell.
- `Ctrl+D` duplicates the selection. `Ctrl+C` / `Ctrl+V` copy and paste it.
  `Delete` removes it along with its cables.
- The `SNAP` toggle in the placement bar snaps dropped objects to the grid.
- Pan with `Space`+drag or a middle-drag, zoom with the wheel, and press
  `Ctrl+0` to frame the whole patch. On a touchpad, move two fingers to pan and
  pinch to zoom about the pointer, in edit and in run mode, also over an object.

## Notes

A note is a comment on the canvas. It is the engine's `.text` object, so type
`text` followed by your words into the object box. Everything after `text`
is the note's text, not arguments.

- `Shift+Enter` starts a new line. `Enter` still creates the note.
- A line that starts with `# ` is shown as a heading.
- Text wraps. A short note stays small, and a long one wraps at a readable
  width. In edit mode, drag a note's right edge to make it wider or narrower.

Double-click a note to edit its text, the same as any other object.

## Display objects

The objects that show a signal or hold data to look at are drawn as their
display, not as a box. Each one is redrawn while the patcher is on screen,
and only when the object has something new to show.

- **Peak meter** (`~meter`) and **level meter** (`~levelmeter`): an upright
  bar of segments with a held-peak mark and a clip lamp on top. A peak meter
  covers 60 dB up to 0 dBFS. A level meter shows its reading in dB against
  its own 0, with 6 dB above it in amber. In run mode, a click on the meter
  sends `clear`, which turns the clip lamp off and drops the held peak.
- **Grid meter** (`~gridmeter`): a row of cells, one per signal inlet, as
  bright as their signals and red above 0 dB. A muted cell is struck
  through. In run mode, a click on a cell mutes it, and a second click
  unmutes it.
- **Signal number box** (`~number`): a number box led by `~` while it shows
  a sample of its input signal (monitor mode) or `→` while it shows the
  number it outputs (output mode). In run mode, when the object allows both
  modes, a click on a box in monitor mode switches it to output mode, and a
  click on the `→` switches it back. In output mode you set the number it
  outputs the way you set a float number box: drag the number up or down
  (hold `Shift` for finer steps), or click it, type a number and press
  `Enter` (`Escape` cancels). The object keeps the number within its range
  and ramps to it over its ramp time.
- **Oscilloscope** (`~scope`): the newest trace. One signal is drawn as the
  band between each point's lowest and highest sample, from -1 to 1. With a
  cable in the right inlet too, it draws X against Y.
- **Spectrum analyser** (`~spectroscope`): the newest frame, frequency across
  on a logarithmic scale up to half the sample rate, and amplitude up from
  -90 dB to 0 dB (or the phase, with `phasespect 1`).
- **Plot** (`~plot`): every subplot as a line across its own axes, each in
  its own colour, with its origin lines behind it. A subplot in decibels
  (`definefilter atodb`) is drawn in the decibels the object works out, and
  silence drops off the bottom of its range.
- **Waveform** (`~waveform`): the samples of the `~buffer` it names, its
  selection and its play line. In run mode the mouse goes to the object, so
  dragging does what its `setmode` says: select (the default), move the
  nearer selection edge, scroll and zoom, or draw into the samples. The
  object sends the new selection from its outlets. A stroke writes the
  amplitude drawn under the pointer, whatever the view's vertical zoom
  (`vzoom`) and zero line (`voffset`); with `clipdraw 1`, a stroke dragged
  past the top or bottom edge is held to what the view shows. The view redraws
  as the samples change: a stroke drawn into them, a `~record` recording while
  it is made, what `~poke` or `~peek` writes. A view of more than about half a
  minute follows a recording in small steps.
- **Playlist** (`~playlist`): its clips, a row each, with the clip's name and
  length. The part of a clip's file it plays is shaded when it plays only
  part of it, and a line moves across the row that plays (grey while it is
  paused). In run mode, click a clip to play it, drag across a clip to play
  only that part of its file, and drag a clip by the dots on its left onto
  another row to move it there. When the list is longer than the panel, the
  wheel or two fingers on a touchpad scroll it. Drag sound files (WAV, AIFF,
  FLAC, Ogg, Opus or MP3) from
  your file manager onto the list to add them: a line shows where they go in,
  before the clip under the pointer, or at the end below the last clip. A file
  that is not in the patch's files folder yet is copied there first (see
  [Files a patch reads and writes](#files-a-patch-reads-and-writes)), so the
  patch still finds it when you open it again. Spaces in its name become `_`
  in the copy. A patch in a project that was never saved has no files folder,
  so save the project before you drop files on it.

## List boxes

A list box (`l`) shows the list it holds on one line, about ten characters
wide when you place it. A longer list ends in `…`. To read all of it:

- In edit mode, drag the list box's right edge to make it wider or narrower.
  The width is saved with the patch, and `Ctrl+Z` undoes the resize.
- In run mode, hover over a cut-off list to see the whole list in a tooltip.

## The reference panel

The right-hand panel documents the selected palette entry or the selected
object on the canvas, straight from the engine: its description, what each
inlet accepts, what each outlet sends, and its arguments with their defaults
and ranges. For an object on the canvas it also shows the current value of
each argument (`= 250`). When the object type has a tutorial, the panel shows
an `OPEN TUTORIAL` button.
For a subpatch, a `~pfft` or a `~poly` it adds a SUBPATCH section with the
name, the inlet and outlet counts, and an `OPEN SUBPATCH` button.

## Tutorials

Tutorials are example patches that come with Phi, each demonstrating an
object. Find them in the palette's TUTORIALS tab (grouped by category,
searchable), through the reference panel's `OPEN TUTORIAL` button, or with
the command palette's `Open Patcher Tutorial…`. Most objects have one.
Of the audio objects libYSE 3.2 added, the oscillators and envelopes, the
phasor rhythm and signal sequencing objects, the filters, the delay family,
the dynamics objects, the sampling objects that work in memory, the
spectral objects outside and inside a `~pfft`, the analysis objects that
turn a signal into numbers, a level or events, read a phasor clock or show
what they measure, the signal arithmetic, comparison
and range objects, the signal math functions and conversions, the signal
bit and lo-fi objects, the signal routing, subpatch switching and DSP
I/O objects, the `~poly` and the objects that work inside one, and the
sound file objects have tutorials so far; the other families do not have
them yet.
The tutorials cover:

- **GUI basics:** the button (`b`), the toggle (`t`), the slider (`slider`),
  the number boxes (`i` and `f`, which share one tutorial), the message box
  (`m`) and notes (`text`).
- **Single-value controls:** the dial (`dial`), the stepper (`incdec`), the
  lamp (`led`), the labelled button (`textbutton`), the text field
  (`textedit`) and the list box (`l`).
- **Selection and slider controls:** the menu, radio buttons and tabs
  (`umenu`, `radiogroup` and `tab`, which share one tutorial), the range
  slider (`rslider`), the XY pad (`xyslider`) and the slider bank
  (`multislider`).
- **Structured controls:** the grid (`matrixctrl`), the breakpoint editor
  (`function`), the interpolation field (`nodes`), the preset bank
  (`preset`), the keyboard (`kslider`) and the staff (`nslider`).
- **Audio basics:** the oscillators (`~sine`, `~saw`, `~noise`), signal
  ramps (`~line`), the audio input and output (`~adc` and `~dac`, which share
  one tutorial), signal arithmetic (`~+`, `~-`, `~*`, `~/` and `~clip`, which
  share one tutorial), the lowpass and highpass (`~lp` and `~hp`) and the
  bandpass and resonant filter (`~bp` and `~vcf`).
- **Oscillators and envelopes:** a cosine table and its phase ramp
  (`~cycle` and `~phasor`), triangle and pulse waves (`~tri` and `~rect`),
  shapes read by a phase (`~triangle` and `~trapezoid`), a bent phase and an
  envelope on a ramp (`~kink` and `~shape`), pink noise and smooth random
  (`~pink` and `~rand`), impulses and pulse trains (`~click` and `~train`),
  numbers as signals (`~sig`), banks of sines (`~oscbank` and `~ioscbank`),
  the synth envelope (`~adsr`), ramps that bend (`~curve` and `~ramp`), a
  looping breakpoint function (`~zigzag`) and a drifting particle
  (`~snowfall`). Each pair shares one tutorial. Several draw their signals
  on a `~scope` or a `~number` as they play.
- **Phasor rhythm and signal sequencing:** faster and slower clocks from one
  `~phasor` (`~rate`), tuplets and skipped steps (`~subdiv`), swing and a
  bent clock (`~swing` and `~twist`), steps of any length and glides between
  values (`~stepdiv` and `~stepfun`), notes chopped without a click
  (`~updown`), a ramp on the beat from a tempo, taps or a domain clock
  (`~sync`), a sample counter (`~count`), events on a phasor cycle (`~seq`)
  and a step sequencer at signal rate (`~techno`). Each pair shares one
  tutorial. Most make every ramp a note, so the rhythm is heard on master.
- **Filters:** a gentle and a resonant lowpass (`~onepole` and `~lores`), a
  resonator and a four-way filter (`~reson` and `~svf`), a filter from five
  coefficients (`~biquad` and `~filtercoeff`), steep filters designed and
  plotted (`~cascade`, `.filterdesign` and `.filterdetail`), an equaliser band
  and its poles and zeroes (`~filtergraph` and `~zplane`), filters that change
  only the phase (`~allpass` and `~phaseshift`), frequency shifting
  (`~freqshift` and `~hilbert`), smoothing a jump (`~rampsmooth`, `~slide` and
  `~deltaclip`), sample and hold (`~sah` and `~sash`, and `~stash`) and
  splitting into bands (`~cross` and `~fffb`). Each group shares one
  tutorial, and most show what they do on a `~spectroscope`. The
  `~filtergraph` and `~zplane` tutorial has you drag a band's handle and the
  poles and zeroes. A `~cascade` is cleared before it gets a new design,
  so it applies the design at once.
- **Dynamics:** a compressor, with a sidechain that ducks a drone under a
  kick (`~comp`), limiters that hold a signal under a ceiling, their
  lookahead heard as latency (`~limi` and `~peaklim`), a mixer fader and a
  normalizer (`~gain` and `~normalize`) and a compressor per frequency band
  (`~multiband`). Each pair shares one tutorial, and the compressors show
  their gain reduction in a number box. The `~gain` tutorial has you drag
  its fader.
- **Sampling:** a named buffer filled, shaped, resized, saved and loaded
  back, and what it holds (`~buffer` and `~info`), playing it whole, in
  part, backward, faster or slower, in a loop or wherever a ramp points
  (`~play`), recording into it (`~record`), a sampler voice at any speed and
  a loop locked to a ramp (`~groove` and `~phasegroove`), single samples by
  message and by signal (`~peek`, `~index` and `~poke`), a cycle in a buffer
  as an oscillator and rows of cycles morphed (`~wave` and `~2d.wave`) and
  waveshaping with a curve (`~lookup`). Each group shares one tutorial. A
  tutorial saves its files in a scratch folder of its own, never in the
  project.
  Six more sampling tutorials, one object each: a buffer read as a table at
  an index, stepped through on triggers or drawn from at random by weight
  (`~table`), a buffer as the taps of a filter (`~buffir`), a buffer made
  longer or higher in the background (`~stretch`), a fragment of a running
  sound caught and repeated (`~stutter`), a numbered set of buffers filled by
  message and played by name (`~polybuffer`), and the view of a buffer:
  selecting with the mouse, moving an edge, scrolling and zooming, two views
  in step, and drawing into the samples while they play, zoomed out and
  held to the view (`~waveform`).
- **Sound files:** one tutorial each for the objects that work with files on
  disk. Playing a file as it streams from disk, faster, slower or backward,
  from a point, paused, looped, and cues of parts of it (`~sfplay`); cues kept
  under a name and played by two players at once (`~sflist`); recording a
  tone to a file, until stopped, for a set time or with fades, and playing it
  back (`~sfrecord`); asking a file's channels, sample size, rate, length,
  sample type and name (`~sfinfo`); a list of clips played one at a time,
  each with a speed and a selection of its own (`~playlist`); and a sampled
  instrument played by key and velocity (`~sfizz`). Each tutorial fills a
  buffer when it opens; click its `write` message first to save the buffer as
  the sound file the tutorial plays, in its scratch folder. The `~sfizz`
  tutorial makes its SFZ instrument file too: a `.textfile` collects the line
  of text, and a click saves it. In the `~playlist` tutorial you click its
  clips to play them and drag across one to play part of it.
- **Spectral:** a signal's spectrum drawn bin by bin, a sawtooth taken apart
  and put back together keeping only its loudest harmonics (`~fft` and
  `~ifft`), a spectrum steadied frame by frame and given a tail (`~vectral`),
  a spectrum averaged over frames and across its bins (`~frameaverage` and
  `~framesmooth`), and a tone drawn from a list of harmonics and a block of a
  wave frozen (`~frame` and `~framesnap`). Each group shares one tutorial,
  and the spectra are drawn on a `~scope`, one frame across it. These
  tutorials work outside a `~pfft`, on the frames a `~fft` puts out or a
  block at a time, and the last two then show the same objects inside a
  `~pfft`, where a frame is the `~pfft`'s own and a double-click opens each
  box: bursts averaged over eight hops, a smoothing across the bins that is
  centred there, so every harmonic stays on its bin and spreads to both
  sides, a spectrum drawn bin by bin, where only every fourth bin sounds as
  itself at an overlap of 4 and `mirror 1` fills the upper half of a full
  spectrum, and a spectrum frozen whole by a `~framesnap` and a `~frame` for
  the real parts and another pair for the imaginary parts.
- **Spectral, inside a `~pfft`:** a brick-wall lowpass built inside a
  `~pfft`, whose window opens with a double-click: `~fftin` puts out each
  bin's real and imaginary part and its number, `~fftout` turns the bins back
  into sound, a test on the bin number keeps the bins below a cutoff, and
  `~fftinfo` reports the frame size, the bins the objects see, the hop and
  the full-spectrum flag (`~pfft`, `~fftin`, `~fftout` and `~fftinfo`, which
  share one tutorial); a sawtooth moved a fifth up or an octave down and
  staying harmonic, against the same sawtooth moved by a number of Hz and
  turning metallic, a shift below 0 Hz folded back or clipped, and Hz added
  to the moved peaks (`~gizmo` and `~fbinshift`); and the two halves of a
  phase vocoder, which give the frames back with nothing between them, make
  a robot voice on the hop rate when the phases stop, smear the sound when
  the phase steps are scaled, and start again on `clear` (`~framedelta` and
  `~frameaccum`). A signal cord cannot cross a `~pfft`'s edge, so the
  controls reach the objects inside by name, through `s` and `r`.
- **Analysis:** a signal read as numbers on a bang or every interval, and a
  number box for signals that shows a signal and glides to each number it
  puts out (`~snapshot` and `~number`), the peak as a number and as a column
  of lights with a clip light (`~peakamp` and `~meter`), the level averaged
  on a bang or as a moving average, rms, mean magnitude or plain mean (`~avg`
  and `~average`), the lowest and highest sample so far (`~minmax`), and a
  level in dB on a VU, fast or DIN meter, the loudness in LUFS and a true
  peak between the samples (`~levelmeter` and `~loudness`). Each group shares
  one tutorial. Then the events: the pitch, peak and new notes of a sound,
  read an octave low for a moment right after a change (`~fzero`), zero
  crossings counted in each block as a rough pitch or a measure of noise
  (`~zerox`), bangs when a signal switches on and off, and the time between
  switch-ons with a refractory period (`~edge` and `~spike`, one tutorial), a
  threshold that does not chatter on a noisy signal (`~thresh`), the
  direction a signal moves in (`~change`), and the samples themselves,
  dumped into a list box or written to a text file (`~capture`). Last, the
  objects that read a phasor clock: plucks at chosen phases of each cycle, a
  3 + 3 + 2 rhythm or four even beats, passed rising, falling or either way,
  with a new rhythm waiting for the downbeat (`~what`), the milliseconds since
  a cycle began and those left in it, with a beep 30 ms before every
  downbeat at any tempo (`~where`), and a sequence of durations counted in
  beats, 2 1 3, with the jumps that count, a fresh start and the moment a
  new sequence takes over (`~stepcounter`). Each has its own tutorial.
  Then the displays, one tutorial each: an oscilloscope with the samples per
  point and the points per trace, a trigger that holds a sine still, a wait
  between traces, and X against Y for a circle and a Lissajous figure
  (`~scope`); a spectrum where a sine reads its own amplitude, two close
  sines parted by a large FFT and merged by a small one, a slower frame
  rate and the phase (`~spectroscope`); a row of meters for four sines,
  whose mute, solo and list messages, or a click on a cell, come out of the
  grid to mute the sines themselves, with the range in dB, the attack and
  the release (`~gridmeter`); and a graph of a list, frames of a signal and
  part of a buffer, with its axes set, two subplots and a view in decibels
  (`~plot`).
- **Signal math:** more arithmetic, with the operands swapped, a remainder,
  a running sum and the difference from the sample before (`~!-`, `~!/`,
  `~%`, `~+=` and `~delta`), comparisons that switch between 0 and 1, a
  pulse wave among them, and the larger or smaller of two signals (`~==`,
  `~!=`, `~<`, `~<=`, `~>`, `~>=`, `~maximum` and `~minimum`), signs and
  steps, a sine turned into a staircase and folded an octave up (`~abs`,
  `~round` and `~trunc`), and folding, wrapping and clipping into a range,
  a wrapped angle and a range mapped onto a pitch (`~pong`, `~phasewrap` and
  `~scale`). Each group shares one tutorial, and the numbers are shown on
  signal number boxes as they change.
- **Signal math functions:** a phase in cycles against an angle in radians,
  one ramp turned into a cosine both ways and an octave up, and a sine of a
  sine folded into a brighter tone (`~cos`, `~cosx`, `~sinx` and `~tanx`);
  angles back from a sine, a cosine or a tangent, the angle of a point and a
  sine turned into a triangle wave (`~asin`, `~acos`, `~atan` and
  `~atan2`); the hyperbolic functions and their limits, and a sine driven
  into a soft clipper until it is nearly square (`~sinh`, `~cosh`, `~tanh`,
  `~asinh`, `~acosh` and `~atanh`); and roots, logarithms and powers, an
  envelope curved by an exponent and a pitch that climbs evenly by octaves
  (`~pow`, `~sqrt` and `~log`). Each group shares one tutorial, and its
  notes say where the signal object differs from its control twin: `~cos`
  counts a turn as 1, `.cos` as 2 pi, and `~pow` takes its exponent on the
  left, `.pow` on the right.
- **Signal conversions:** note numbers turned into Hz and back, retuned with
  `base` and `ref`, a glide and a vibrato in semitones (`~mtof` and
  `~ftom`); decibels turned into an amplitude and back, a fade in dB that
  sounds even against a straight one in amplitude (`~dbtoa` and `~atodb`);
  milliseconds turned into samples and back, numbers and lists converted at
  once from the right outlet, and a delay in samples swept in milliseconds
  (`~mstosamps` and `~sampstoms`); and a point turned into its distance and
  angle and back, and a spectrum taken apart into magnitudes and phases and
  put back with its phases kept, zeroed or turned around (`~cartopol` and
  `~poltocar`). Each pair shares one tutorial, and its notes say where the
  signal object differs from its control twin: `~dbtoa` and `~atodb` count
  an amplitude of 1 as 0 dB, `.dbtoa` and `.atodb` as 100 dB; `~mtof` and
  `~ftom` can be retuned, `.mtof` and `.ftom` are always at 440 Hz; and both
  inlets of `~cartopol` and `~poltocar` count at once, where `.cartopol` and
  `.poltocar` have a cold right inlet.
- **Signal bits and lo-fi:** whole numbers combined bit by bit, a sine's
  floats masked into a bitcrusher with even steps in every octave, and a
  sine broken into glitches by flipping and setting its mantissa bits
  (`~bitand`, `~bitor`, `~bitxor` and `~bitnot`, which share one tutorial);
  numbers doubled and halved by a shift, and a bitcrusher made of two
  shifts (`~bitshift`); infinity and NaN made by a product too large for a
  float, told apart from 0 and kept off the output (`~bitsafe`); a sine
  crushed to fewer bits and a lower sample rate, and held for a period that
  sweeps (`~degrade` and `~downsamp`, which share one tutorial); and a sine
  driven from clean into distortion, its tops flattening while its peak
  stays at 1 (`~overdrive`). The notes say how each bit object reads a
  sample: in mode 0, the default, as the float's own 32 bits, and in mode 1
  as a whole number, cut toward zero. None of them sends NaN or infinity.
- **Signal routing:** a signal sent to one of several outlets, or one of
  several signals passed on, by number or by a signal, with a crossfade
  (`~gate` and `~selector`), a patchbay that connects any input to any
  output at a gain of its own (`~matrix`), signals sent by name without a
  cord, added up and looped back (`~send` and `~receive`), and a signal and
  messages taken apart from one inlet (`~typeroute`). Each pair shares one
  tutorial.
- **Switching audio off:** a subpatch and the one nested in it muted and
  brought back (`~mute`, `~pass` and `~begin`), and the patch's own audio
  switch, turned off and on from `~ezdac` or `~ezadc` and read by
  `~dspstate`, with the audio processed and the time it costs (`~dsptime`
  and `~dspstress`). Each group shares one tutorial. The audio switch
  tutorial has you click the `~ezdac` button.
- **Delay:** echoes and feedback through a delay line (`~tapin` and
  `~tapout`), a delay in samples (`~delay`), comb filters (`~comb` and
  `~teeth`) and pitch shifting and correction (`~pitchshift` and `~retune`).
  Each pair shares one tutorial. A loop of signal cords is refused; feedback
  goes from a `~tapout` back into its `~tapin`, as the first tutorial shows.
- **Control math:** arithmetic (`+`, `-`, `*`, `/`, `%`, `!-` and `!/`),
  comparisons (`==`, `!=`, `<`, `<=`, `>` and `>=`), logic and bits (`&&`,
  `||`, `&`, `|`, `<<` and `>>`), ranges (`abs`, `round`, `clip`, `scale` and
  `zmap`), math functions (`sin` to `atanh`, `atan2`, `pow` and `sqrt`),
  expressions (`expr` and `vexpr`) and pitch and level conversions (`mtof`,
  `ftom`, `dbtoa` and `atodb`). Each group shares one tutorial.
- **Stateful math:** the counter (`counter`), the accumulator (`accum`),
  change detection (`change` and `togedge`), thresholds and records (`past`,
  `peak`, `trough`, `maximum` and `minimum`), running statistics (`mean`,
  `histo` and `anal`), smoothing and curves (`slide` and `linedrive`), whole
  division, swapping and folding (`div`, `swap` and `pong`) and polar
  coordinates (`cartopol` and `poltocar`). Each group of two or more shares one
  tutorial.
- **Time:** the clock (`metro`), delays (`delay`, and `pipe` for numbers and
  lists), control ramps (`line` and `bline`), rate limiting (`speedlim` and
  `qlim`), measuring time (`timer` and `clocker`) and grouping notes into
  chords (`thresh` and `quickthresh`). Each pair shares one tutorial.
- **Transport, tempo and domain clocks:** starting, stopping and reading a
  named clock (`transport`), counting notes on it (`tempo`), a bang at a beat
  (`timepoint`), a clock for `metro` and `delay` to count beats on
  (`setclock`), asking where a clock is (`when`) and converting between
  milliseconds, beats, ticks and Hz (`translate`). These clocks belong to the
  patch: `START` does not start them. A patch can also follow one of Phi's
  time domains by its address, such as `domain.drum` (see
  [Following a time domain](#following-a-time-domain)); the `transport` and
  `setclock` tutorials show how.
- **Control flow and ordering:** doing things right to left (`trigger` and
  `bangbang`), a loop in one message (`uzi`), conditions (`if`), setting a
  patch up as it opens (`loadbang` and `loadmess`), a one-shot (`onebang`),
  values that belong together (`buddy` and `bondo`), and events and patterns
  (`next` and `match`). Each pair shares one tutorial.
- **Routing:** branching on the first item (`route` and `routepass`), a
  bang for a matching value (`sel`), one way through (`gate` and `switch`), a
  patchbay for messages (`router` and `matrix`), ranges (`split`), spreading
  over outlets (`spray`, `funnel` and `cycle`), and shifting and selecting
  (`bucket` and `decode`). Each group of two or more shares one tutorial.
- **Randomness:** a random number (`random`), a random walk (`drunk`), every
  number once before any repeats (`urn`), weighted chains of states (`prob`)
  and a coin flip (`decide`). Each of them takes a seed that replays the same
  numbers.
- **Lists:** building a list from several inlets (`pack` and `pak`),
  splitting one into outlets (`unpack`), one item at a time (`iter`), whole
  lists end to end and fixed-size chunks (`join` and `unjoin`), adding items
  before or after (`prepend` and `append`), the list Swiss-army knife (`zl`),
  and numbering items or swapping one value (`listfunnel` and
  `substitute`). Each pair shares one tutorial. These tutorials type their
  lists into message boxes.
- **Strings and symbols:** formatting numbers and words into a message
  (`sprintf`), matching and replacing with a regular expression (`regexp`),
  a list as one word and back, and parsing typed text (`tosymbol` and
  `fromsymbol`), text and character codes (`atoi` and `itoa`), joining items
  into a name (`combine`), spelling a message out as codes (`spell`) and
  changing case (`tolower` and `toupper`). Each pair shares one tutorial.
- **I/O, messaging and values:** sending without a cord (`s` and `r`, which
  share one tutorial), sending to a name chosen as the patch runs (`forward`),
  one value shared by name (`value`) and writing messages to the log panel
  (`print`). A name belongs to its patch, and every `r` of a name hears an `s`
  in the same patch. The `s` and `r` tutorial also shows how to reach
  an `r` from the Code surface: copy it to the project, then
  `patch.tutorials.s_r.send('pitch', 67)`.
- **Subpatches:** a gain subpatch (`patcher`, `.inlet`, `.outlet`, `~inlet`
  and `~outlet`, which share one tutorial). The inlet and outlet objects
  inside the box are its pins, numbered by their argument, with messages and
  audio sharing one numbering. A message sent into a `~inlet` is dropped.
  Double-click the box to open it, read-only, in its own window.
- **Voices in a `~poly`:** a four-voice synth whose voice is built inside the
  box, where `.in` brings the notes in and `~out` adds the voice to the
  outlet: a chord of `midinote` messages on free voices, a note-off that
  ends its own voice, an envelope that keeps a voice busy while it fades,
  voice stealing, and a keyboard on MIDI input port 0 playing the same
  voices (`~poly`, `.in` and `~out`, which share one tutorial); a voice that
  says busy or free with `~thispoly`, the busy and muted voices shown as a
  list (`busymap` and `mutemap`), a bang that has each voice report its
  number, one voice picked with `target`, and voices muted by hand or, with
  `automute`, while idle (`~thispoly`); three voices as three resonant filters on
  one sawtooth that `~in` gives every voice, tuned one at a time with
  `setvalue` and `target`, each reporting through `.out` with its voice
  number first (`~in` and `.out`, which share one tutorial); and voices
  played with MIDI bytes (`midievent`), read inside by `.polymidiin`, with
  poly pressure reaching only the voice that holds its key (`.polymidiin`).
  Double-click a `~poly` to open its voice, read-only, in its own window.
  Only the first tutorial opens a MIDI port; every one of them plays from
  its message boxes.
- **Data stores and sequencers:** messages stored at addresses (`coll`), an
  array of ints read as steps or as weights (`table`), a function stored as
  points (`funbuff`), the notes held down (`bag`), a record of what went past
  (`capture`), lines of text (`textfile`), recorded MIDI played back, also on
  a domain clock (`seq`), a timed score that sends to `r` names (`qlist`) and
  a multi-track recorder (`mtr`). The `coll` and `textfile` tutorials write a
  file (`cues.txt`, `lines.txt`) and read it back. See
  [Files a patch reads and writes](#files-a-patch-reads-and-writes) for where
  such a file is kept.
- **Dictionaries:** a named store of keys and values that is saved with the
  patch and shared by name (`dict`), a dictionary built from inlets and taken
  apart again (`dict.pack` and `dict.unpack`), routing on the keys it holds
  and comparing two (`dict.route` and `dict.compare`), walking, splitting and
  trimming one (`dict.iter`, `dict.slice` and `dict.strip`), merging and
  grouping (`dict.join` and `dict.group`), and dictionaries as JSON text and
  in the log panel (`dict.serialize`, `dict.deserialize` and `dict.print`).
  A cord carries only a reference (`dictionary <name>`), never the
  dictionary itself. A dictionary that is loaded with a patch, or read from
  JSON, keeps its keys in the order they were written.
- **Arrays:** an ordered list of values that is saved with the patch and
  shared by name, read by position and searched (`array`, `array.at`,
  `array.length`, `array.index`, `array.indexof` and `array.indexmap`), built
  and edited step by step (`array.push`, `array.pop`, `array.shift`,
  `array.unshift`, `array.insert`, `array.remove`, `array.replace` and
  `array.fill`), cut, joined and reshaped (`array.slice`, `array.subarray`,
  `array.split`, `array.wrap`, `array.concat`, `array.flatten`,
  `array.join`, `array.group` and `array.thin`), worked on element by element
  (`array.map`, `array.filter`, `array.reduce`, `array.foreach`,
  `array.every`, `array.some`, `array.expr`, `array.iter`, `array.stream` and
  `array.tuplewise`), reordered and picked from at random (`array.sort`,
  `array.reverse`, `array.rotate`, `array.shuffle`, `array.scramble` and
  `array.random`), summed up (`array.max`, `array.min`, `array.mean`,
  `array.median`, `array.mode` and `array.stddev`), compared as sets
  (`array.union`, `array.sect`, `array.unique`, `array.sub`,
  `array.compare`, `array.change` and `array.routepass`) and converted
  (`array.tolist`, `array.tostring`, `array.tosymbol`, `array.deserialize`
  and `array.regexp`). Each group shares one tutorial. A cord carries only a
  reference (`array <name>`), never the array itself, and where Max sends
  each element out to a callback, Phi's objects take an expression instead.
- **MIDI input:** raw bytes from a MIDI input port, one at a time or framed
  into messages, and taken apart into notes, controllers and the rest
  (`midiin`, `xmidiin` and `midiparse`), notes from a keyboard playing a saw,
  with the release velocity (`notein` and `xnotein`), knobs and faders into
  a filter and a level, also at 14 bits (`ctlin` and `xctlin`), the pitch
  wheel at 7 and 14 bits, and key pressure (`bendin`, `xbendin`,
  `xbendin2`, `touchin` and `polyin`), program changes recalling `preset`
  slots, MIDI clock, start and stop, and SysEx (`pgmin`, `rtin` and
  `sysexin`), parameter messages (`rpnin` and `nrpnin`) and the machine's
  MIDI ports (`midiinfo`). Each group shares one tutorial. The objects
  listen on port 0, the first input `midiinfo` lists. To use another port,
  type its number after the object's name. Without a keyboard they stay
  silent, but you can feed `midiparse` bytes by hand. On Windows a port can
  be open in only one place at a time, so untick it under Settings › MIDI
  for a patch to hear it. Up to 64 MIDI input objects in all open patches can
  listen to one port.
- **MIDI output:** notes on a channel, released with a velocity of 0 or with
  a release velocity (`noteon`, `noteoff` and `xnoteout`), a dial as the
  modulation wheel at 7 bits and at 14 (`controlchange` and `xctlout`),
  program changes and pressure (`programchange`, `channelpressure` and
  `polypressure`), the pitch wheel at 7 and 14 bits (`bendout`, `xbendout`
  and `xbendout2`), the pitch-bend range and other parameters (`rpnout` and
  `nrpnout`), byte lists, readable messages and SysEx with a checksum
  (`midiout`, `midiformat` and `sxformat`), and releasing stuck notes
  (`flush` and `midiflush`). Each group shares one tutorial. The builders
  (`noteon` and the rest) take the channel counted from 0, so `noteon 0`
  plays on channel 1, and `midiout` sends what they build to output port 0.
  You hear the notes only when a synthesizer listens on that port. `midiout`
  opens its port on the first message it receives, and that message is
  lost, so each tutorial sends it `allnotesoff` as it opens. To see what is
  sent, each tutorial shows what comes back on input port 0. On Linux, port
  0 is usually `Midi Through` both ways, which sends back whatever it
  receives. Elsewhere, set both ports to a loopback port. Byte lists, such
  as `144 60 100`, are typed into message boxes.
- **MIDI processing:** a metro line of notes that end by themselves
  (`makenote`), counting only note-ons (`stripnote`), giving each note a
  voice for a three-voice saw, with overflow and voice stealing (`poly`), a
  sustain pedal (`sustain`), note statistics such as voices, durations and
  the time between notes (`borax`), number pairs that are read once
  (`offer`), and MPE: a zone, notes with their own pitch bend, pressure and
  slide, and reading them back (`mpeconfig`, `mpeformat` and `mpeparse`,
  which share one tutorial). These objects work on numbers, not on a port,
  and the tutorials play them from keyboards and message boxes on a saw on
  the master bus. The MPE tutorial sends to output port 0 and reads input
  port 0, as the MIDI output tutorials do.

Each tutorial is a small working patch, with numbered notes that walk you
through it. Where Phi's object differs from the Max object of the same name,
the tutorial says so.

A tutorial opens read-only, in run mode. A banner reads
`TUTORIAL — READ-ONLY · <title>` instead of the placement bar, and `Ctrl+E`
does nothing. A tutorial runs while it is open, so its ramps (`line`) and
delays (`delay`, `pipe`) move without you pressing `START`. If it contains an
audio output, you hear it on the master bus. Your own patch is left as it was:
opening a tutorial does not start it. Use `COPY TO PROJECT` to get an editable copy under
`patch.tutorials`. Use `CLOSE` to go back to your own patch. Opening a
project patch also closes it. A tutorial is never saved with the project
unless you copy it.

## Following a time domain

Each of the project's time domains has a clock a patch can follow. Its name is
the domain's address: `domain.main` for the `main` domain every project
has, `domain.drum` for the `drum` domain. Use that name wherever a clock object
takes one: `when domain.drum` reports the domain's beat and tempo,
`timepoint domain.drum 32` bangs at beat 32, `translate ms beats domain.drum`
converts at its tempo, and `metro`, `delay` and `clocker` count beats on it
after `clock domain.drum`.

- **Tempo.** The clock runs at the tempo the domain is played at: its own
  tempo, or the tempo a state applied to it, bent by the tempo fader. When that
  tempo changes, everything on the clock follows.
- **Beats.** The clock counts beats from the moment the project opens, or the
  domain is created. It always runs: `START` and `STOP` do not start, stop or
  reset it, and it has no seek. When Phi restarts audio, for a new device or
  sample rate, the count starts again from 0.
- **Read it, don't drive it.** Only Phi sets the clock's tempo. A `start`,
  `stop` or tempo sent to `domain.drum` from `transport`, `setclock` or `tempo`
  is ignored, and the object logs one warning that names the clock. Give the
  patch a clock of its own to drive instead.
- **Lifetime.** The clock exists for as long as the domain does. Remove the
  domain and objects on its clock stop moving. If a patch named a clock
  `domain.<name>` itself before that domain existed, Phi cannot take that name
  over: the domain's clock appears the next time Phi restarts audio or is
  started again.

## Placing a patch

A patch makes no sound until it is placed. There are two ways to place it.

**As a source on a bus.** In the placement bar, pick where it plays from the
`SRC ›` selector: the master, a track, a group or a return. Then press `START`.
`STOP` silences it, and the `×` beside the bus removes the placement. The
placement is saved with the project. Running is not: a project always opens
with every patch stopped.

You can also drag the patch from the [browser](tracks.md#the-browser) of the Tracks
surface to a track, and pick `play here`. Then press `START` here.

On a track, the patch runs through that track's audio effects and fader. It
follows the track when you rename or move it, and stops when you delete it. Under
*mix*, the selector also lists the strips of the old Mix surface.

**As an audio effect.** On the [Tracks surface](tracks.md#patches), select a
track, group or return, press `+` next to AUDIO EFFECTS and pick the patch under
*patches*, or drag it there from the browser. It then processes that track's
audio. `open in Patcher` on the device brings you back here. The device runs the
same patch you see on the canvas, so an edit is heard at once. Deleting the patch
warns you when it is still in use.

A patch can be an effect in only one place. Picking it somewhere else moves it
there, after a warning.

On the old Mix surface, a strip's INSERTS picker offers patches too, as
`patcher · <name>`. That counts as a place as well, so a patch cannot be an insert
there and a device on a track at the same time.

### Left and right

A patch, like a tutorial, has two audio channels. The left inlet of its `~dac`
is the left channel and the right inlet the right. The left and right outlets of
its `~adc` are the two channels that come in.

- **Wire both inlets** of the `~dac`. A channel with nothing wired to it is
  silent. That also goes for an effect: wire only the left inlet, and the right
  side of the track goes silent rather than passing through unchanged.
- **For one sound in the middle,** wire the same signal to both inlets. It then
  plays as loud as any mono sound in the middle, because a source plays each side
  3 dB (0.71 times) below what reaches the inlet. An effect changes no levels of
  its own.
- **For an effect on both sides,** give each `~adc` outlet its own objects, up to
  the matching `~dac` inlet. Anything you wire across mixes or swaps the sides.
- **With more than two speakers,** an effect changes the first two outputs. The
  others pass through unchanged. A patch that plays as a source is spread over
  all the speakers, its left channel to the left and its right channel to the
  right.
- **With a single output** (mono), a source plays both channels added together.
  An effect gets its sound on the left `~adc` outlet and is heard from the left
  `~dac` inlet only.

A number, `start` or `stop` sent to a `~dac` or `~adc` switches the patch's
audio: `0` or `stop` silences it (its messages and timers keep running), and
`start` or any other number turns it back on.

A patch's edits, placement and the positions of its objects are saved with
the project.

## Files a patch reads and writes

Some objects read or write files: `read` and `write` on a `coll`,
`textfile`, `qlist`, `seq` or `mtr`, a `~buffer` or `~sfrecord` sound file,
and so on. A patch names such a file by a relative name, such as `cues.txt`
or `takes/one.wav`. Where it is kept depends on the patch:

- **A patch in a saved project** keeps its files in the project's `files`
  folder: `write cues.txt` writes `<project>.phi/files/cues.txt`, and
  `read cues.txt` reads it back from there, wherever Phi was started from.
  The folder is made by the first write, along with any folder the name has
  (`takes/` above). It travels with the project. Phi never loads it as part of
  the project or deletes anything in it when it saves.
- **A tutorial** keeps its files in a scratch folder outside every project
  (`phi-tutorial-files` in the system's temporary folder), so trying one out
  never adds a file to your project.
- **A patch in a project that was never saved** has no project folder yet.
  Its files go to the folder Phi was started from, until you save the project.

A file a patch has just been told to write is still written when you close the
patch, switch projects or quit Phi right after. It lands in the project the
patch belongs to. Quitting waits for it, for at most five seconds.

A sound file dropped on a `~playlist` from your file manager is copied into
the same folder, unless it is in there already.

A file name must stay inside that folder. A name that is absolute (`/tmp/x`,
`C:\x`) or climbs out with `..` is refused, and the log panel says so. Both
`/` and `\` separate folders, so a project made on Windows finds its files on
Linux too.
