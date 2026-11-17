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


def midi_file():
    """A format 0 MIDI file: a piano arpeggio, a few seconds."""
    def var(n):
        out = [n & 0x7F]
        n >>= 7
        while n:
            out.append((n & 0x7F) | 0x80)
            n >>= 7
        return bytes(reversed(out))
    track = b"\x00\xC0\x00"
    for note in (60, 64, 67, 72, 67, 64, 60, 55) * 3:
        track += b"\x00" + bytes([0x90, note, 100]) + var(96) + bytes([0x80, note, 64])
    track += b"\x00\xFF\x2F\x00"
    return b"MThd" + struct.pack(">IHHH", 6, 0, 1, 96) + b"MTrk" + struct.pack(">I", len(track)) + track


def nsf_file():
    """An NES music file: a 6502 init that starts a pulse tone, and a play routine that returns."""
    head = b"NESM\x1a\x01\x01\x01" + struct.pack("<HHH", 0x8000, 0x8000, 0x8020)
    head += b"placeholder".ljust(32, b"\0") + b"chimera".ljust(32, b"\0") + b"none".ljust(32, b"\0")
    head += struct.pack("<H", 16666) + bytes(8) + struct.pack("<H", 20000) + bytes([0, 0]) + bytes(4)
    code = bytes([0xA9, 0x01, 0x8D, 0x15, 0x40, 0xA9, 0x9F, 0x8D, 0x00, 0x40, 0xA9, 0xFD, 0x8D, 0x02, 0x40,
                  0xA9, 0x00, 0x8D, 0x03, 0x40, 0x60])
    return head + code.ljust(0x20, b"\0") + b"\x60"


def gbs_file():
    """A Game Boy music file: init starts a square tone, play returns."""
    head = b"GBS\x01\x01\x01" + struct.pack("<HHHH", 0x0400, 0x0400, 0x0420, 0xFFFE) + bytes([0, 0])
    head += b"placeholder".ljust(32, b"\0") + b"chimera".ljust(32, b"\0") + b"none".ljust(32, b"\0")
    code = bytes([0x3E, 0x80, 0xE0, 0x26, 0x3E, 0x77, 0xE0, 0x24, 0x3E, 0xFF, 0xE0, 0x25, 0x3E, 0x80, 0xE0, 0x11,
                  0x3E, 0xF0, 0xE0, 0x12, 0x3E, 0x00, 0xE0, 0x13, 0x3E, 0x87, 0xE0, 0x14, 0xC9])
    return head + code.ljust(0x20, b"\0") + b"\xC9"


def sound_files():
    """The sounds and the music the engine's lists name: one tone each."""
    sounds = "[sound-main]\ntotal=100\n" + "".join('[sound-%d]\nfile="tone.wav"\n' % i for i in range(1, 101))
    music = "[music-main]\ntotal-level=30\ntotal-world=8\ntotal-special=5\nlevel-custom-music-id=24\nworld-custom-music-id=17\n"
    for kind, count in (("level", 30), ("world", 8), ("special", 5)):
        music += "".join('[%s-music-%d]\nfile="music.wav"\n' % (kind, i) for i in range(1, count + 1))
    return {"sounds.ini": sounds.encode(), "music.ini": music.encode(),
            "sound/tone.wav": wav(440, 0.3), "music/music.wav": wav(220, 2.0),
            "music/music.mid": midi_file(), "music/chip.nsf": nsf_file(), "music/chip.gbs": gbs_file()}


def tune(ext):
    """One of the test tunes, by its file extension."""
    return {"wav": lambda: wav(220, 2.0), "mid": midi_file, "nsf": nsf_file, "gbs": gbs_file}[ext]()


def main():
    if sys.argv[1] == "--tune":
        # make-placeholder-pack.py --tune <wav|mid|nsf|gbs> <out file>
        open(sys.argv[3], "wb").write(tune(sys.argv[2]))
        return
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
