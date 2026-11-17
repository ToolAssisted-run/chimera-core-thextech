#!/usr/bin/env python3
"""make-placeholder-pack.py - a stand-in asset pack for the core's tests.

The engine draws nothing without an asset pack (gameinfo.ini and graphics/),
and the official packs are not distributable, so the tests run on a pack made
here: one 64x64 transparent PNG for every picture the engine asks for.
It proves the engine's path (loading, logic, saving, state), never the game's
look. The list of pictures is found by running the engine: each round it
says which files it could not load, and they are added, until none is missing.

usage: make-placeholder-pack.py <run-native> <out.zip> [<workdir> [<intro level>]]

The main menu plays a level behind it (the pack's intro.lvl); the one given is
put in the pack under that name.
"""
import json
import os
import re
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib


SIZE = 64   # large enough that a background tiled with it fits the engine's draw queue


def png():
    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress((b"\x00" + b"\x00\x00\x00\x00" * SIZE) * SIZE)) + chunk(b"IEND", b""))


def wav(freq, seconds, volume=8000):
    """A mono 44100 Hz 16-bit sine, the pack's stand-in for a sound or a tune."""
    import math
    n = int(44100 * seconds)
    data = b"".join(struct.pack("<h", int(volume * math.sin(2 * math.pi * freq * i / 44100))) for i in range(n))
    return (b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, 44100, 88200, 2, 16) +
            b"data" + struct.pack("<I", len(data)) + data)


def sound_files():
    """The sounds and the music the engine's lists name: one tone each."""
    sounds = "[sound-main]\ntotal=100\n" + "".join('[sound-%d]\nfile="tone.wav"\n' % i for i in range(1, 101))
    music = "[music-main]\ntotal-level=30\ntotal-world=8\ntotal-special=5\nlevel-custom-music-id=24\nworld-custom-music-id=17\n"
    for kind, count in (("level", 30), ("world", 8), ("special", 5)):
        music += "".join('[%s-music-%d]\nfile="music.wav"\n' % (kind, i) for i in range(1, count + 1))
    return {"sounds.ini": sounds.encode(), "music.ini": music.encode(),
            "sound/tone.wav": wav(440, 0.3), "music/music.wav": wav(220, 2.0)}


def main():
    run_native, out = sys.argv[1], sys.argv[2]
    work = sys.argv[3] if len(sys.argv) > 3 else tempfile.mkdtemp()
    intro = sys.argv[4] if len(sys.argv) > 4 else None
    os.makedirs(work, exist_ok=True)
    files = {"gameinfo.ini": b"[game]\nid=placeholder\nversion=0\n", "graphics/ui/BMVs.png": png(),
             # the pictures the engine reads to list an asset pack
             "graphics/ui/MenuGFX2.png": png(), "graphics/ui/icon/thextech_128.png": png(),
             "graphics/background2/background2-2.png": png()}
    files.update(sound_files())
    if intro:
        with open(intro, "rb") as f:
            files["intro.lvl"] = f.read()
    for rnd in range(60):
        with zipfile.ZipFile(os.path.join(work, "pack.zip"), "w") as z:
            for name in sorted(files):
                z.writestr(zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0)), files[name])
        with open(os.path.join(work, "slots"), "w") as f:
            json.dump({"pack": ["pack.zip"]}, f)
        with open(os.path.join(work, "settings"), "w") as f:
            json.dump({"verboseLog": True}, f)
        r = subprocess.run([run_native, work, "--frames", "3"], capture_output=True, text=True, timeout=300)
        text = r.stdout + r.stderr
        missing = set(re.findall(r"Failed to load texture: (.*?)\.\.\.$", text, re.M))
        missing |= set(re.findall(r"Error loading of image file:\n(.*)\nReason: file not exist", text))
        # a picture the engine cannot do without and does not check for (the window icon)
        missing |= set(re.findall(r"xtech-files: /xt/pack/(graphics/ui/icon/\S+\.png) is not there", text))
        missing = {m[len('/xt/pack/'):] if m.startswith('/xt/pack/') else m for m in missing}
        missing = {m for m in missing if m not in files and not m.startswith('/')}
        print("round %d: %d files, %d missing" % (rnd, len(files), len(missing)), file=sys.stderr)
        if not missing:
            break
        for m in missing:
            files[m] = png()
    else:
        sys.exit("still missing pictures after 60 rounds")
    with zipfile.ZipFile(out, "w") as z:
        for name in sorted(files):
            z.writestr(zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0)), files[name])
    print("%s: %d files" % (out, len(files)))


main()
