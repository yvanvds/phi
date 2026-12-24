# Instruments and effects

> Design record, 2026-12-24. Decisions in §9. Epics in §8.
>
> **Builds on** [tracks.md](tracks.md): an instrument or effect is a device on
> a track. It fills in what §12 there leaves for later: instrument racks,
> macros and patches as instruments.

## 1. The problem

Phi has the layout of Ableton Live, but not what makes Live fun: a large
choice of instruments and effects that sound finished and look like something
you want to touch. Today a track can hold a sine, a virtual-analog synth, a
DX7-style FM synth or a sampler, each shown as a list of engine parameters.
There is no reverb device, no clarinet and no piano.

## 2. Technique, instrument, content

| Layer | Where | Examples |
|---|---|---|
| **Technique** | yse | sampler, FM, analog, physical models, filters, reverbs |
| **Instrument** | Phi | a technique or a patch, a few chosen controls, a face |
| **Content** | packs the user downloads | samples, wavetables, presets |

Much of the variety comes from the middle layer. An electric piano is the FM
engine with one patch, a chorus, and four knobs that mean something to a
player.

An emulation of real hardware is different. Its filter, drift and saturation
are DSP of their own, and belong in yse.

## 3. Patch or engine

**Each idea goes where it fits best.** The user should not notice the
difference, except that a patch can be opened.

| A patch | The engine |
|---|---|
| Delays, modulation, spectral effects, rhythmic effects, unusual synths | Ladder filters, tape, compressors, amps, physical models |
| Feedback of one block or longer is enough | Needs feedback on every sample |
| | Needs oversampling around a nonlinear stage |

The shortest feedback loop in a patch is one engine block: 128 samples, about
3 ms.

**Patches are always open.** A factory instrument or effect that is a patch
can be taken apart, changed and kept.

## 4. Every note has its own place

yse can place each note of a synth in space, because every voice is rendered
by itself before it is mixed. New engines must keep that. It leads to three
choices:

- **A patch as an instrument is one copy of the patch per voice**, hosted by
  the synth. `~poly` also has voices, but adds them up inside the patch, where
  their positions are lost.
- **We build instruments ourselves instead of hosting plugins.** A plugin
  usually returns one mixed signal. Hosting CLAP or VST3 may come later, as an
  extra.
- **An effect after the mix works on all notes together**, as in any mixer.
  Later, each note can feed the reverb of the zone it is in.

## 5. Real instruments

**Samples come first.** SFZ is the format; yse has a sampler for it. Two
libraries are in the public domain (CC0) and cover an orchestra and much more:
VSCO 2 Community Edition and VCSL.

A comparison of their files with the sampler (2026-12-24) shows that many can
play now, such as the sustained clarinet (59 MB), flute, cello section and
upright piano (254 MB). Others need features the sampler skips: release
samples, random layers and key switches. The largest pianos, up to 1.3 GB,
need streaming from disk.

**Physical models come next.** Samples stay static in long, exposed lines. A
model can change breath, bow pressure and position while a note sounds, which
suits an instrument whose notes move through space.

## 6. The sound library

- Packs are installed **once per user**, outside projects. A project refers to
  them and can collect what it uses to travel by itself.
- A **Library** page shows the packs with size, licence and credits. The
  settings only hold the folder.
- Phi ships a catalogue of known packs. Every file has a fixed URL and a hash.
  Nothing is downloaded without the user asking.
- We offer packs under CC0 and CC-BY, and show the credits CC-BY asks for.

| Source | Licence | Offer |
|---|---|---|
| VSCO 2 CE, VCSL | CC0 | yes, first |
| Karoryfer basses, guitars, saxes and others; Virtuosity Drums; FreePats upright | CC0 | yes |
| Salamander piano, Headroom Piano, Greg Sullivan E-Pianos | CC-BY | yes, with credits; Salamander after streaming |
| Virtual Playing Orchestra, Sonatina | mixed; Sampling Plus, CC-BY-SA | not at first |
| jRhodes | non-commercial | no |
| DX7 factory banks | never released by Yamaha | no; importing `.syx` stays |

Each licence is checked again, per pack, when it enters the catalogue.

## 7. Open code

**Look before we write.** For every device we first look for good open code,
use it and credit it. We write our own where nothing fits or we can do better.
Having everyone's AI rebuild the same software is a waste.

yse and dart-yse move to **GPL-3.0-or-later**, so what is built on them is
shared as well, and GPL code can be used. Phi stays GPL-3.0-only.

| Code | Licence | For |
|---|---|---|
| Airwindows | MIT | saturation, tape, compression, consoles |
| `chowdsp_wdf` | BSD-3 | circuit modelling |
| RTNeural, NeuralAmpModelerCore | BSD-3, MIT | amps and pedals |
| Plaits, Rings, Elements | MIT | synthesis and modal models, without the maker's name |
| STK | permissive | physical models |
| DaisySP | MIT, check per module | drums, effects |
| Surge XT, Dexed, ChowTape | GPL-3 | filters, wavetables, FM, tape |

**Commercial products:** we may model the same hardware and offer the same
kind of sound. We do not take their code, samples, presets, names or artwork.

**What is free of the GPL:** music made with Phi belongs to the musician.
Factory patches and presets are CC0. The instrument format is documented and
free for anyone to implement.

## 8. The work

| Epic | Issue |
|---|---|
| Instruments and effects: library, patch instruments, format, first instruments | #761 |
| SFZ sampler | yvanvds/yse-soundengine#1460 |
| Patches as instruments | yvanvds/yse-soundengine#1461 |
| Physical modelling | yvanvds/yse-soundengine#1462 |
| Richer voices: modulation, unison, glide, MPE | yvanvds/yse-soundengine#1463 |
| Missing engines: wavetable, granular, drums, additive | yvanvds/yse-soundengine#1464 |
| Analog quality and hardware | yvanvds/yse-soundengine#1465 |
| Reverb per note | yvanvds/yse-soundengine#1466 |
| Dart wrapper | yvanvds/dart-yse#176 |

Order:

1. The licence change (yvanvds/yse-soundengine#1467, yvanvds/dart-yse#177),
   and the effects yse already has (#762).
2. The sampler with the library, and patches as instruments, side by side.
3. The instrument format (#770), tested with a sampled clarinet, an
   analog-style synth and an effect made as a patch (#771).
4. Physical modelling.
5. The other engines and the hardware emulations.

Only steps 1 to 3 are split into issues. What patch instruments and the format
turn out to be decides how the rest is cut.

**A hardware emulation** starts with a named target and what makes it
recognisable. It ends with a listening test by the maintainer, at equal
loudness, against recordings of the real thing.

**Artwork** is our own. It should be as convincing as hardware, without the
name, logo or layout of an existing product.

## 9. Decisions (2026-12-24)

1. Techniques live in yse, instruments in Phi, content in packs (§2).
2. Patch or engine is decided per idea (§3).
3. Patches are always open (§3).
4. Every engine keeps a position per note (§4).
5. No plugin hosting for now (§4).
6. Samples first, physical modelling next (§5).
7. Reuse open code before writing our own (§7).
8. yse and dart-yse become GPL-3.0-or-later; factory patches and presets are
   CC0 (§7).
9. Emulations of hardware next to instruments of our own, with our own artwork
   (§8).

Chosen while writing this, and easy to change:

10. A project refers to library instruments and copies them only on request
    (§6).
11. The library is a page of its own, not a settings item (§6).
12. The DX7 factory banks are no longer offered, also not in yse's optional
    content pack (§6).
