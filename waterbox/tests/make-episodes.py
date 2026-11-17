#!/usr/bin/env python3
"""make-episodes.py - the tests' episodes zip, from the engine's own test
content (extern/TheXTech/test: levels and a world, free, in the engine's
repository): a worlds/ folder holding the levels and the world.

usage: make-episodes.py <TheXTech's test folder> <out.zip>
"""
import os
import sys
import zipfile

src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w") as z:
    for top, prefix in (("levels", "worlds/"), ("worlds", "worlds/")):
        for root, dirs, files in os.walk(os.path.join(src, top)):
            dirs.sort()
            for name in sorted(files):
                path = os.path.join(root, name)
                rel = prefix + os.path.relpath(path, os.path.join(src, top))
                z.writestr(zipfile.ZipInfo(rel, (1980, 1, 1, 0, 0, 0)), open(path, "rb").read())
print(out)
