# chimera-core-thextech

[TheXTech](https://github.com/TheXTech/TheXTech) - the C++ port of Super Mario
Bros. X (SMBX 1.3) and its successor engine - as a game core for
[Chimera](https://github.com/ToolAssisted-run/chimera), the tool-assisted
speedrun frontend. It builds one file, `thextech.chimeraCore`, which goes in
Chimera's `Cores` folder.

It is a **game core** (`"kind": "game"`): the engine runs in Chimera's
sandbox (miniBox), one thread on one clock, so a movie plays the same every
time; every step is a frame the engine draws (64.1025 a second); the game's
numbers (coins, lives, score, each player's position and speed, state and
section) are watchable and pokeable by name.

## What you bring

TheXTech has no art, sound or music of its own: the game is the **asset pack**,
and the episodes are what you play. A project gives the core, in its files:

- **Asset pack** (one file, required): the pack's folder, zipped - its
  `gameinfo.ini` and its `graphics/`, `sound/` and `music/` folders (they may
  be inside one folder of the zip) - or the engine's own ISO form of a pack,
  which the engine mounts itself (read in place from the project's file). Super Mario Bros. X's official pack uses
  Nintendo's and fans' work under a licence of its own, so it is not here and
  never will be: you supply it.
- **Episodes** (any number of zips, optional): the episode folders (each with
  its world file and levels) go into the engine's worlds folder, or into the
  `worlds/` and `battle/` folders the zip has. The pack's own episodes are
  there as well.

Both are hashed by the project, so a movie replays only with the same pack
and episodes. What the game saves (its progress, its settings) stays in the
machine's memory and is part of a savestate; nothing is written on your disk.

Settings (all part of the project, as the game reads them): language,
compatibility (modern, classic, vanilla SMBX 1.3), random seed, and
"start in level" - a level to start in instead of the title menu.

## Sound

The engine's own mixer (SDL Mixer X) plays the pack's sound effects and music,
mixed into the core's audio, and what it plays is part of the checks (native =
sandbox). Built in: WAV, AIFF, VOC, Ogg Vorbis, MP3, FLAC and QOA; MIDI (by
libADLMIDI, OPL3 synthesis with the embedded instrument banks); and the game
music formats SPC, GBS, NSF, VGM and others (libgme). Not built: tracker
music (MOD, XM, IT...) and Opus.

## Save data

Export Save Data (the core's own window, from miniBox's kit) lists the engine's
game saves, which it keeps in its save folder in the machine's memory, under
their paths (`settings/gamesaves/...`), as a zip. The project's `savedata` slot
takes such zips back: they are put in place before the game starts.

## What is not there yet

- **The mouse, the keyboard's other keys and the engine's own gamepad
  screens.** The core gives the engine two pads (ten controls each); the
  title menu and every level answer them.
- It runs on x86-64 only (Linux, Windows, Intel Mac); game cores have no
  aarch64 build.

Read [docs/PLAN.md](docs/PLAN.md) for what was decided and measured, and
[docs/BUILDING.md](docs/BUILDING.md) to build it.

## Licence

GPL-3.0-or-later, as TheXTech. See [LICENSE](LICENSE). No patch here was sent
to TheXTech (its AGENTS.md asks that contributions not be written by an AI).
