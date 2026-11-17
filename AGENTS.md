# AGENTS.md - TheXTech core for Chimera

This repository builds TheXTech (the C++ port of Super Mario Bros. X) as a
core for Chimera (https://github.com/ToolAssisted-run/chimera). It is a GAME
core (`"kind": "game"`). It produces one file, `thextech.chimeraCore`. The
game's asset pack and episodes are never in the repository or the package:
the project brings them as zips.

## Layout

- `extern/TheXTech`: the engine, a submodule at a pinned commit. Never edited
  in place. `extern/SDL`: SDL 2 (release-2.32.10), built from source.
- `patches/`: numbered patches for `extern/TheXTech`, applied by
  `waterbox/apply-patches.sh`. No patch is sent upstream: TheXTech's
  AGENTS.md forbids AI-written contributions.
- `waterbox/sources.mk` (+ `xt-sources.txt`): the sources, defines and link
  wraps both builds share. `native.mk`, `guest.mk`: the two builds.
- `waterbox/xtech-driver.cpp`: the machine (the engine on a coroutine, the
  steps, the picture). `xtech-files.c`: every file the engine opens - the
  pack and the episodes from their zips, the saves in memory. `seams.c`:
  what SDL and the C library are answered with. `xtech-input.cpp`: the
  engine's input method. `coro.c`: the coroutine. `game-state.cpp`: the
  memory domain and the properties. `wbx-entry.c`: the guest's exports.
  `detmath.c`: the math functions.
- `waterbox/waterbox.config`, `file_slots.json`, `default_keybinds.json`,
  `package-licenses.json`, `languages/`: the declarations.
- `waterbox/run-gate.sh`: the core's tests. `waterbox/tests/`: the
  placeholder pack and episodes the tests run on, and the frontend tests.
- `build/`: every output. `tests/roms-local/`: a real asset pack, ignored by
  git.

## Commands, in order

```
git submodule update --init extern/TheXTech extern/SDL
git -C extern/TheXTech submodule update --init 3rdparty/PGE_File_Formats 3rdparty/FreeImageLite \
    3rdparty/IniProcessor 3rdparty/DirManager 3rdparty/lz4 3rdparty/mbediso 3rdparty/FileMapper \
    3rdparty/SDL-Mixer-X 3rdparty/AudioCodecs
cd waterbox
./run-gate.sh -m <miniBox> [-p <asset pack zip>]
./tests/run-frontend.sh --chimera-root <chimera>
./build-package.sh -m <miniBox>
```

`docs/BUILDING.md` has the requirements and the contract tests.

## Rules

- Upstream is changed only by a numbered patch.
- Native and sandbox must stay the same machine: anything that reads a
  clock, a thread, a host folder, the environment or the C library's math is
  answered by the core.
- Every new test is broken on purpose once and seen to fail.
- No game asset in the repository, in CI or in an issue. The tests run on a
  placeholder pack made by `tests/make-placeholder-pack.py` and the engine's
  own test levels.
- Plain language and ASCII in documents. Commits: `type(scope): what`, a
  short body with the numbers, explicit paths staged.
