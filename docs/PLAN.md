# Design log - the TheXTech core

Dated entries: what was decided, why, and what was measured. Written for
someone who has never seen this repository.

## 2026-11-17 - The request and the feasibility answers

Chimera issue 608 asked for SMBX (Super Mario Bros. X). The owner decided: a
game core of TheXTech, taking the person's own asset pack and episodes, with
the core's patches kept in this repository only. The answers below are from
TheXTech's source at commit d963c731 (1.8-dev), not from its website.

- **A new core?** Yes: nothing in Chimera runs a game engine of this kind
  (the nearest are the Retro Engine and SDLPoP2 game cores, whose shape this
  one copies).
- **Licence.** GPL-3.0-or-later (the engine's LICENSE); its libraries are MIT,
  zlib or BSD (package-licenses.json lists each). Modified binary
  redistribution is allowed with the source: this repository and the TheXTech
  commit it pins are that source, and the package names both. TheXTech's
  AGENTS.md forbids AI-written contributions to it: no patch here was sent
  upstream, and the LICENSE says so.
- **One thread on one clock.** The game logic is one thread at 64.1025 steps a
  second (`frame_timer.cpp`: 15.6 ms a step), in fixed point (the engine's
  `THEXTECH_FIXED_POINT`, on by default), with one PCG32 random generator
  seeded in `main()` from `time()`. The engine's own threads (a loader, a
  list builder, a sound thread, a screenshot thread) are compiled out
  (`PGE_NO_THREADING`, patches/0001 for the sound thread). Its recordings
  (.rec) replay to identical state, which is the best sign there is.
- **The picture.** SDL 2's software renderer (the engine's `-r sw`) into a
  window of the dummy video driver, read back after each step. No GPU.
- **Recompilation.** None.
- **What the user brings.** The asset pack (the game: pictures, sounds, music,
  its gameinfo.ini) and the episodes. The official pack is Nintendo's and
  fans' work under a licence of its own: never downloaded, never committed.
- **What a public runner can run.** A placeholder pack made on the runner and
  the engine's own test levels (see "Tests"). Nothing of a real game.
- **Size.** A state of a test level in play is 20 MB. The pack and the
  episodes sit in sealed memory (declared 1.5 GiB), outside every state.

## The shape (decisions)

- **The engine's main runs on a coroutine** (`coro.c`, copied from the
  SDLPoP2 core). GameMain is one blocking function with loops of its own for
  the menu, the levels, the world map and the credits; the core takes control
  back each time the engine presents a picture (`SDL_RenderPresent`) or waits
  (`SDL_Delay`), so a **step is one frame the engine draws**, and that needs
  no change to the engine. The coroutine's stack is guest memory, so a state
  taken between steps carries the whole program.
- **No waiting.** The command line carries the engine's "unlimited frame
  rate" (`-x`), so every pass of its loop is a step, and no frame skipping
  (`--no-frameskip`: it depends on how long a frame took).
- **Time is the step count.** SDL's tick and performance counters, the
  engine's microsecond counter and `time()` answer from the step count (at
  64.1025 a second) and the randomSeed setting; a wait is a step. The host's
  clock reaches the machine nowhere that matters (the engine reads it for
  log lines and timing statistics only).
- **The disk is the machine's own** (`xtech-files.c`). The engine opens and
  lists files with the C library and SDL; the link wraps `fopen`,
  `SDL_RWFromFile`, `opendir`, `readdir`, `mkdir`, `unlink`, `rename`,
  `stat`, `access`, `getenv` and `getpwuid`, in both builds. The pack zip is
  `/xt/pack`, the engine's user folder `/xt/user` (episodes zips go into its
  worlds folder); each file is inflated when opened, and what the engine
  writes (its settings, its saves) is a file in guest memory carried by
  states. Nothing is read from or written to the computer: the "disk" test
  runs both builds under strace. The environment is empty (`getenv` answers
  nothing), and the language is the setting, never the computer's.
- **Controls are the engine's own input method** (`xtech-input.cpp`, selected
  by patches/0001 in place of the keyboard, gamepad and touch types): two
  pads of ten controls; the first is player 1's as soon as the engine looks
  for a controller, the second when a button of it is first pressed. A step
  that reads the controls is one the engine called `Controls::Update` in;
  the others (loading) are lag frames.
- **Properties** (`game-state.cpp`): coins, lives, score, each player's
  position and speed in the engine's own 32.32 fixed point (so a poke never
  converts), state, hearts, section, and the title menu's page and cursor.
  A value is written back only when it was changed in the block.
- **Slots, not firmware.** An asset pack is not one file with one hash: there
  are many (the official one, its translations, fan packs). It is the
  project's file, hashed by the project, so it is a slot (`pack`, one zip,
  required) and the episodes another (`episodes`, any number of zips). This
  needs no new declaration in Chimera: the Retro Engine core takes mods the
  same way.
- **Sound** (2026-11-17, owner's decision: hold for it). The engine's mixer
  is SDL Mixer X, built from source into both builds with the codecs that
  need no other library (WAV, AIFF, VOC, Ogg Vorbis by stb_vorbis, MP3 and
  FLAC by dr_libs, QOA), with no SIMD; then (same day, the owner's decision)
  MIDI by libADLMIDI (GPL-3.0-or-later; the DOSBox and Nuked OPL3 emulators
  and the embedded banks) and SPC/GBS/NSF and the rest by libgme
  (LGPL-2.1-or-later; the Nuked YM2612), both from the engine's AudioCodecs
  kit. Tracker music, Opus and libOPNMIDI are not built. The core
  takes the mixer's callback from the wrapped `SDL_OpenAudioDevice` and calls
  it for whole buffers (what the engine asked for: 512 frames of 32-bit
  float), keeping the frames a step does not take; a step takes 687 or 688.
  Calling it once for a step's length, which is more than a buffer, overran a
  buffer in the mixer and corrupted the heap. SDL's audio driver is the dummy
  one; SDL's own converters are the scalar ones (the SSE2 ones are chosen by
  asking the CPU, which the build answers no to).
- **The ISO form of a pack** (2026-11-17, owner's decision). A pack slot file
  that has an ISO 9660 signature is not unzipped: it is kept in sealed
  memory, served in place as `/xt/iso/pack.iso`, and given to the engine as
  `-c @/xt/iso/pack.iso:/`, which the engine mounts with its own archive
  code. Tried on 2026-11-19 (the last entry).

## Measured (placeholder pack and the engine's test levels)

run-gate.sh, all tests passed (nice, -j 8, on a shared Ubuntu 24.04 machine):

- equivalence: native = sandbox for 700 steps of Slope test.lvl with a route
  of held directions, jumps and a run (picture, sound, length, lag, step
  count, memory);
- rerecord: a state saved and loaded before every step = straight (20,264,892
  state bytes);
- session: a state saved at step 120 and at step 400 and loaded into a new
  host = straight;
- turbo, input, pokes (a player's position written lands), startLevel, a
  second player's pad connecting, the title menu answering the pad (Down
  moves the cursor, Start changes the page; native = sandbox for 600 steps),
  the refusals (no pack, not a zip, no graphics/ui), the clock, and no write
  to the computer's disk under strace, in both builds.

run-frontend.sh: the package through chimera-run (a project with the pack and
the episodes in its slots; the last picture and memory are the native
reference's after 400 steps, with a state around every step, from a state
carried into another process, and replaying the movie chimera-run recorded;
the zips named by SHA-1; a project with no pack refused) and through Chimera's
window run headless (the project's memory after 400 steps is the reference's;
game.list/get/set by name; the package's keybinds are the machine's), and
Chimera's contract tests (test-packages): all pass. These ran against the
owner's Chimera build on the test machine (an older checkout than the
core-windows migration of 2026-11-17), read only.

Seen to fail on purpose (a build with the break, then put back): the clock
test (a time() of the C library's linked), input, the second player and the
menu (the pad's buttons ignored), the disk test (a file written on the
computer), pokes (the block not written back) and startLevel (the setting not
passed): each of those went red, and so did the "teeth" test with input
ignored. Not broken on purpose: the refusals, equivalence, rerecord, session
and turbo tests (each compares two runs of the same code; they would need a
host-dependent seam to fail, and the clock test is the one that guards it).

## What cannot be proved without a real asset pack

The placeholder pack is one empty 64x64 picture per name, so:

- the picture is blank: nothing here shows the engine draws what it should;
  that is SDL's and the engine's own work, run as upstream runs it, but it
  was not looked at;
- the engine's draw queue, fonts, lighting and animations were not exercised
  with real sprite sizes (a pack of 1x1 pictures made the engine's draw queue
  overflow on tiled backgrounds, which is why the pictures are 64x64);
- no real episode was played: the test levels are the engine's own test
  levels, with the placeholder pack's pictures;
- the run of an official episode from power on, a world map walk, a save and
  load of the game's progress, and a real movie are all untried.

## Sharp edges found

- The title menu needs an `intro.lvl` in the pack (it plays a level behind
  it); without one the engine exits ("Can't find any intro level file").
- `Files::fileExists` and the loaders go through `SDL_RWFromFile`, which SDL
  built in its minimal configuration opens without the C library's `fopen`
  symbol: wrapping `fopen` alone left every file read to the computer's
  disk. The link wraps `SDL_RWFromFile` as well.
- The window icon load dereferences a null handle when the pack has no
  `graphics/ui/icon/thextech_32.png` (upstream, not patched here): every
  real pack has it.

## 2026-11-17 - Export Save Data and the savedata slot

The core's save export (`GetSaveDataFile*`) lists the files in the engine's
save folder, `settings/gamesaves/` under the user folder in the machine's
memory, each by its path from the user folder; miniBox's ready-made window
writes them as a zip. The list is made when asked, in invisible memory, and
points into the files' own paths. The savedata slot (any number of zips) puts
such files back before the game starts; a file outside that folder is refused.
Tested with saves given in the slot: listed with the same names and bytes in
both builds, none listed without. Not tested: a save the engine itself writes.
The engine writes one when an episode starts or a level is beaten on a world
map, and I did not find a route through the title menu's episode list that
starts the test world with the pad (the list took Start and Jump and stayed
on its page); the export reads the engine's own files, so an engine-written
save is listed the same way, but that is unproved.

## 2026-11-19 - Published, and the ISO form of a pack tested

The owner asked for the core to be published once Chimera's core tools had
moved into the cores. Before the first push it was built and tested again
against Chimera's main of that day (53341840, miniBox 3a483f3), with every step
of this repository's CI run as GitHub runs it, in an Ubuntu 24.04 container on
jaffanator01 (load about 240): run-gate.sh 27 passed, 0 failed, 1 skipped (the
real pack); run-frontend.sh 6 of 6; Chimera's package checks 26 passed, 0
failed. Export Save Data, opened as Chimera's window opens it, listed the save
a project gave in its savedata slot and wrote it out with its 31 bytes.

- **The ISO form of a pack is tested** now that the test container has
  genisoimage (CI installs it too). The test makes the placeholder pack into
  an ISO 9660 image with Joliet names, the names the engine's ISO reader
  (mbediso) looks up, and the `_meta.ini` that declares a pack to the engine
  (`engine = "TheXTech"`, `platform = "main"`, its pack id). Given in the pack
  slot, it plays the sound test's 400 steps with the same pictures, sound and
  memory as the zip, native = sandbox (an image of 872,448 bytes). Seen to
  fail: the same image made from the pack with its sound and music lists
  taken out gives another sound digest.
- **The publish step.** The workflow uploaded the package as
  `thextech-<commit>-x86_64` and named its one CPU to the publish step. Given
  a CPU, that step looks for a folder per CPU, and a download that matches one
  artifact makes none: the Sonic 3 A.I.R. core's first nightly failed that
  way. It now uploads `thextech-<commit>` and names no CPU, as the other
  x86_64-only cores do.

## 2026-12-11: the picture handed out is in no state (Chimera's turbo states check)

Chimera's Turbo seek runs steps without drawing them
(`SetRenderingEnabled(0)`) and stores states on the way. A state stored on
such a step must be the same bytes as one stored after the same steps drawn,
and was far from it: on the test level, Chimera's check found 12.7 MB
different in about 640 places, and the page map too. Three things differed:

- the picture handed out (`g.video`), in the driver's `g`;
- SDL's renderer: the core's `SDL_RenderPresent` ends the step and never
  reaches SDL's, so what the engine drew stayed in SDL's queue of drawing
  commands until `SDL_RenderReadPixels`, which runs only on a step read,
  drew it; in Turbo the queue grew;
- the heap, with it: the game's later allocations were at other addresses
  (pointers in the engine's options, among others).

Now the queue is drawn into the window at the end of every step, read or not
(`SDL_RenderFlush`); the picture is copied from the window's surface
directly on a step read (not with `SDL_RenderReadPixels`, which takes and
gives back memory), and is `g_video`, in no state (`ECL_INVISIBLE`). Every
step read copies the whole window again and nothing reads the copy back, so
it is only output. Its size stays in the state and is worked out on every
step, as before. Drawing the queue on every step costs little: it was drawn
anyway at the next step read.

The owner decided that every core's test script runs Chimera's check for
this (user-decided, 2026-12-10): `run-frontend.sh`'s `engine:turbo-states`
plays the route's project on the placeholder pack and the engine's test
level, as CI does, and compares the states at steps 100, 200 and 300 stored
drawn and not drawn (`chimera-run --check-turbo-states`, about 17 seconds
for its 4 runs). The placeholder pack's pictures are transparent, but the
picture still changes from step to step (3.7 MB of it differed before the
change). With `g_video` put back into the state, broken on purpose, the
check failed and named `g_video`.
