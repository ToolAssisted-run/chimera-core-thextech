# Building the TheXTech core

## Requirements

- Linux x86-64 (Ubuntu 24.04), GCC and G++ 13, GNU make, Python 3, `strace`
  (optional: the "disk" test says SKIP without it).
- `genisoimage` for the test of the ISO form of a pack (optional: that test
  says SKIP without it).
- A Chimera checkout, for miniBox (its host library and guest toolchain) and
  the contract tests: `git clone https://github.com/ToolAssisted-run/chimera`.
- miniBox built with the C++ guest toolchain:

      mb=<chimera>/extern/chimera-common-minibox
      meson setup $mb/build/meson-linux $mb && meson compile -C $mb/build/meson-linux
      meson setup $mb/build/meson-cpp $mb -Dguest_cpp=true && meson compile -C $mb/build/meson-cpp

No library is taken from the system: SDL 2, FreeImageLite (with libpng and
zlib), lz4, mbediso and the rest are built from the sources in the
submodules.

## Sources

    git submodule update --init extern/TheXTech extern/SDL
    git -C extern/TheXTech submodule update --init 3rdparty/PGE_File_Formats \
        3rdparty/FreeImageLite 3rdparty/IniProcessor 3rdparty/DirManager \
        3rdparty/lz4 3rdparty/mbediso 3rdparty/FileMapper 3rdparty/SDL-Mixer-X \
        3rdparty/AudioCodecs

(Also 3rdparty/SDL-Mixer-X, the sound library, and 3rdparty/AudioCodecs for the MIDI and game music libraries libADLMIDI and libgme: `git -C extern/TheXTech submodule update --init 3rdparty/AudioCodecs`. The engine's other submodules -
LuaJIT, freetype and the rest - are not used by this build.) `waterbox/apply-patches.sh`
applies `patches/` to `extern/TheXTech` as the build starts; a tree that
already has the series is left alone.

## Steps

    cd waterbox
    make -f native.mk -j8 MB=<miniBox>    # the native reference: build/native/run-native, run-wbx
    make -f guest.mk -j8 MB=<miniBox>     # core.wbx: build/guest/core.wbx (check-wbx runs)
    ./run-gate.sh -m <miniBox>            # the core's tests, both builds
    ./build-package.sh -m <miniBox> [-r <chimera>]   # the package: build/package/thextech.chimeraCore

`-r <chimera>` installs the package into `<chimera>/build/Cores`. The package
is deterministic: the same commit makes the same file.

## The tests' content

The tests need no game. `tests/make-placeholder-pack.py` makes an asset pack
of one 64x64 transparent picture for every picture the engine asks for (it
finds the list by running the engine) and `tests/make-episodes.py` zips the
engine's own test levels and world. The pictures are empty, so the tests
prove the engine's path and never how the game looks; run-gate.sh `-p
<pack.zip>` adds a real pack's run (native = sandbox from power on), which
SKIPs without one.

## What the project gives the core

`file_slots.json` declares the slots (asset pack: one zip, required;
episodes: any number of zips, optional) and `waterbox.config` the settings.
At Init `xtech-files.c` reads the zips into sealed memory and answers the
engine's `fopen`, `opendir`, `mkdir`... from them: the pack is `/xt/pack`,
the engine's user folder `/xt/user`, and nothing else exists. For a try by
hand, a work folder holds `pack.zip`, `episodes.zip`, `slots`
(`{"pack":["pack.zip"],"episodes":["episodes.zip"]}`) and `settings`
(`{"startLevel":"Slope test.lvl"}`), and `build/native/run-native <folder>
--frames 600 --press 100:R:150 --trace t --trace-props "Player 1.X"` plays it
(keys: U D L R, Z jump, A alt jump, X run, S alt run, H drop, E start; lower
case for player 2). `"verboseLog": true` in `settings` prints the engine's
log, and `"verboseLog": "2"` the files it opens.

## Chimera's contract tests

    <chimera>/build/meson-linux/source/ui/test-packages <folder holding thextech.chimeraCore>

## Troubleshooting

- `miniBox's C++ guest toolchain is missing`: build `meson-cpp` as above.
- The engine exits at start: the pack has no `graphics/ui/` pictures the
  engine reads (the load error says so) or no `gameinfo.ini`; the title menu
  also wants an `intro.lvl` (or `intro.lvlx`) in the pack, as every official
  pack has.
- A native run reads nothing from the computer's disk: a file the engine
  looks for and is not in the zips is "not there" in both builds.
