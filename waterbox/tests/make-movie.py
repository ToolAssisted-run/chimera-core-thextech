#!/usr/bin/env python3
"""make-movie.py - a route as a Chimera input log, for run-frontend.sh.

A route is "<step>:<keys>:<length>" a piece, in run-native's own keys (upper
case player 1's pad: U D L R Z A X S H E; lower case player 2's). Writes the
rows Chimera's movie takes (the package's declared buttons and mnemonics).

usage: make-movie.py <package> <frames> <out.log> [<route piece> ...]
"""
import json
import sys
import zipfile

KEYS = {"U": "Up", "D": "Down", "L": "Left", "R": "Right", "Z": "Jump", "A": "Alt Jump",
        "X": "Run", "S": "Alt Run", "H": "Drop", "E": "Start"}

package, frames, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
cfg = json.loads(zipfile.ZipFile(package).read("waterbox.config"))
buttons = cfg["input"]["buttons"]
mnemonics = cfg["input"]["mnemonics"]
groups = [[b for b in buttons if b.startswith("P%d " % p)] for p in (1, 2)]
held = [set() for _ in range(frames)]
for piece in sys.argv[4:]:
    at, keys, length = piece.split(":")
    for f in range(int(at), min(int(at) + int(length), frames)):
        for k in keys:
            held[f].add(("P1 " if k.isupper() else "P2 ") + KEYS[k.upper()])


def row(h):
    return "|" + "|".join("".join(mnemonics[b[3:]] if b in h else "." for b in g) for g in groups) + "|"


key = "LogKey:" + "".join("#" + "".join(b + "|" for b in g) for g in groups)
with open(out, "w") as f:
    f.write("[Input]\n" + key + "\n" + "".join(row(h) + "\n" for h in held) + "[/Input]\n")
