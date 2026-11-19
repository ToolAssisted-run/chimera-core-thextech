#!/bin/sh
# run-gate.sh - TheXTech core's tests: the native reference and core.wbx are
# the same machine.
#
# The tests run on content made here, never on a game: a placeholder asset
# pack (one 64x64 transparent picture for every picture the engine asks for,
# tests/make-placeholder-pack.py) and the engine's own test levels and world
# (extern/TheXTech/test, which are free). That proves the engine's path -
# loading, the game's logic, saving, the state, the controls - and never
# how the game looks or sounds: with no art, the picture is empty, and the
# sound is a sine tone for every sound and tune. What needs a real asset pack
# (-p <pack.zip>, never in the repository) runs only with one.
#
# Every test says what it compared. The tests:
#
#   refusals     no pack, a pack that is not a zip, a zip with no pictures:
#                each says why, in both builds
#   clock        the guest has no time() of its own: the one it calls is the
#                core's (the randomSeed setting)
#   equivalence  run-native and run-wbx on a route through a test level:
#                every step's picture, sound, length and lag, the step count
#                and the memory domain
#   rerecord     the sandbox saved and loaded before every step = without
#   session      saved mid-route, a new host, loaded, finished = without
#   turbo        the first part not drawn: the rest the same, and the first
#                part's pictures really not drawn
#   sound        the pack's music and the level's effects reach the audio (SDL
#                Mixer X, mixed by the core); a pack with no lists is silent;
#                the sound is part of the equivalence digest
#   music        a WAV, a MIDI (libADLMIDI), an NES (libgme) and a Game Boy
#                (libgme) tune each play, native = sandbox; a pack without
#                its MIDI file is silent
#   iso pack     the pack as the engine's ISO form plays what the zip plays,
#                native = sandbox (needs genisoimage)
#   save data    the savedata slot's saves are listed by Export Save Data with
#                their paths and bytes, native = sandbox; refusals
#   input        Right held moves Player 1; without it Player 1 stays
#   pokes        Player 1's position written before a step is the game's
#   settings     startLevel picks the level: another level plays another
#                route; the setting reaches the engine
#   two players  Player 2's pad connects when a button of it is pressed
#   menu         the title menu answers the pad: Down moves its cursor, Start
#                changes its page; native = sandbox
#   disk         nothing is written to the computer's disk, in either build
#   teeth        the equivalence comparison sees a one-step difference
#
# usage: run-gate.sh [-m <miniBox dir>] [-p <asset pack zip>]
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
mb="${MINIBOX_DIR:-$HOME/chimera/extern/chimera-common-minibox}"
realpack=""
while getopts "m:p:" opt; do
	case "$opt" in
		m) mb="$OPTARG" ;;
		p) realpack="$OPTARG" ;;
		*) exit 2 ;;
	esac
done
mb="$(cd "$mb" && pwd)"

echo "== build (miniBox $mb)"
mkdir -p "$root/build"
make -C "$here" -f native.mk MB="$mb" -j"${JOBS:-$(nproc)}" > "$root/build/gate-native.log" 2>&1 || {
	tail -20 "$root/build/gate-native.log"; echo "native build failed"; exit 1; }
make -C "$here" -f guest.mk MB="$mb" -j"${JOBS:-$(nproc)}" > "$root/build/gate-guest.log" 2>&1 || {
	tail -20 "$root/build/gate-guest.log"; echo "guest build failed"; exit 1; }
native="$root/build/native/run-native"
wbx="$root/build/native/run-wbx"
core="$root/build/guest/core.wbx"

work="$root/build/gate"
rm -rf "$work"
mkdir -p "$work"
fails=0
pass() { echo "PASS $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }

# the digests only (miniBox's own log lines go to the same stdout); the size of
# a state is a measurement, not a digest
digests() { grep -E '^[A-Za-z]+(\[[^]]*\])?=' "$1" | grep -v '^stateBytes=' || true; }
same() { # same <test> <a> <b> <what>
	digests "$2" > "$2.d"
	digests "$3" > "$3.d"
	if cmp -s "$2.d" "$3.d"; then
		pass "$1: $4"
	else
		fail "$1: $4"; diff "$2.d" "$3.d" | head -20
	fi
}
value() { digests "$1" | sed -n "s/^$2=//p"; }
# a traced property's value at a step (a trace line: step rate read values...)
at() { awk -v f="$2" -v col="$3" '$1 == f { print $(3 + col) }' "$1"; }

echo "== content"
python3 -I "$here/tests/make-placeholder-pack.py" "$native" "$work/pack.zip" "$work/mk" "$root/extern/TheXTech/test/levels/Slope test.lvl" > /dev/null 2> "$work/mk.log" || {
	tail -3 "$work/mk.log"; fail "content: the placeholder pack"; }
python3 -I "$here/tests/make-episodes.py" "$root/extern/TheXTech/test" "$work/episodes.zip" > /dev/null
rm -rf "$work/mk"
[ -s "$work/pack.zip" ] && [ -s "$work/episodes.zip" ] && pass "content: placeholder pack ($(python3 -c "import zipfile,sys; print(len(zipfile.ZipFile(sys.argv[1]).namelist()))" "$work/pack.zip") pictures and the pack's gameinfo.ini) and episodes ($(python3 -c "import zipfile,sys; print(len(zipfile.ZipFile(sys.argv[1]).namelist()))" "$work/episodes.zip") files from the engine's test content)"

# a work dir: what the sandbox would see mounted
mk() { # mk <dir> <settings JSON> [<pack zip>]
	mkdir -p "$work/$1"
	cp "${3:-$work/pack.zip}" "$work/$1/pack.zip"
	cp "$work/episodes.zip" "$work/$1/episodes.zip"
	printf '{"pack":["pack.zip"],"episodes":["episodes.zip"]}' > "$work/$1/slots"
	printf '%s' "$2" > "$work/$1/settings"
}

echo "== refusals"
refuse() { # refuse <dir> <expected text> <what>
	out="$("$native" "$work/$1" --frames 1 2>&1 || true)"
	outw="$("$wbx" "$core" "$work/$1" --frames 1 2>&1 || true)"
	if echo "$out" | grep -q "loadError=.*$2" && echo "$outw" | grep -q "loadError=.*$2"; then
		pass "refusals: $3 - $(echo "$out" | sed -n 's/^loadError=//p')"
	else
		fail "refusals: $3"; echo "$out" | tail -2
	fi
}
mkdir -p "$work/nopack" "$work/junk" "$work/nogfx"
printf '{}' > "$work/nopack/slots"
printf '{"pack":["pack.zip"]}' > "$work/junk/slots"
head -c 100000 /dev/zero > "$work/junk/pack.zip"
printf '{"pack":["pack.zip"]}' > "$work/nogfx/slots"
python3 -I -c "import zipfile,sys; z = zipfile.ZipFile(sys.argv[1], 'w'); z.writestr('readme.txt', 'no pictures'); z.close()" "$work/nogfx/pack.zip"
refuse nopack "error.no_asset_pack" "no pack in the project"
refuse junk "error.is_not_a_zip" "a pack that is not a zip"
refuse nogfx "error.pack_has_no_graphics" "a zip with no graphics/ui"

echo "== clock"
if nm "$core" | grep -qE ' (T|W|t) (time|__real_time)$'; then
	fail "clock: the guest links a time() of the C library's"
else
	pass "clock: time() is only the core's (the randomSeed setting); SDL's counters are the step count"
fi

mk g '{"startLevel": "Slope test.lvl"}'
route="--press 100:R:150 --press 150:Z:20 --press 300:R:100 --press 330:Z:30 --press 380:X:60"
n=700
props="Player 1.X,Player 1.Y,In Menu,Players"
"$native" "$work/g" --frames $n $route --trace "$work/g.t" --trace-props "$props" > "$work/g.n" 2>/dev/null || true
"$wbx" "$core" "$work/g" --frames $n $route > "$work/g.w" 2>/dev/null || true
same equivalence "$work/g.w" "$work/g.n" "native = sandbox, $n steps (lag $(value "$work/g.n" lagFrames); Player 1 at the end: X $(at "$work/g.t" $((n - 1)) 1) Y $(at "$work/g.t" $((n - 1)) 2))"
"$wbx" "$core" "$work/g" --frames $n $route --rerecord > "$work/g.r" 2> "$work/g.r.err" || true
same rerecord "$work/g.r" "$work/g.w" "save+load before every step = straight ($(sed -n 's/stateBytes=//p' "$work/g.r.err" | head -1) state bytes)"
for s in 120 400; do
	"$wbx" "$core" "$work/g" --frames $n $route --session-at $s > "$work/g.s$s" 2>/dev/null || true
	same session "$work/g.s$s" "$work/g.w" "saved at step $s, loaded into a new host = straight"
done

"$native" "$work/g" --frames $n $route --turbo > "$work/g.turbo" 2>/dev/null || true
digests "$work/g.turbo" | grep -v '^videoHash=' > "$work/turbo.d"
digests "$work/g.n" | grep -v '^videoHash=' > "$work/n.d"
if cmp -s "$work/turbo.d" "$work/n.d" && [ "$(value "$work/g.turbo" videoHash)" != "$(value "$work/g.n" videoHash)" ]; then
	pass "turbo: pictures not converted - the sound, the steps and memory the same; the pictures' digest not"
else
	fail "turbo"; diff "$work/turbo.d" "$work/n.d" | head
fi

# sound: the engine's own mixer (SDL Mixer X) plays the pack's music and the
# level's sound effects, mixed into the core's audio; a pack with no sound or
# music lists plays nothing, and the audio digest says which
"$native" "$work/g" --frames 400 $route --audio "$work/g.pcm" > "$work/g.snd" 2>/dev/null || true
python3 -I -c "
import zipfile, sys
src = zipfile.ZipFile(sys.argv[1])
with zipfile.ZipFile(sys.argv[2], 'w') as out:
    for i in src.infolist():
        if i.filename not in ('sounds.ini', 'music.ini'):
            out.writestr(i, src.read(i.filename))
" "$work/pack.zip" "$work/quiet.zip"
mk quiet '{"startLevel": "Slope test.lvl"}' "$work/quiet.zip"
"$native" "$work/quiet" --frames 400 $route --audio "$work/quiet.pcm" > "$work/quiet.n" 2>/dev/null || true
loud="$(python3 -I -c "import sys; print(sum(1 for b in open(sys.argv[1], 'rb').read() if b))" "$work/g.pcm")"
quiet="$(python3 -I -c "import sys; print(sum(1 for b in open(sys.argv[1], 'rb').read() if b))" "$work/quiet.pcm")"
if [ "$loud" -gt 0 ] && [ "$quiet" = 0 ] && [ "$(value "$work/g.snd" audioHash)" != "$(value "$work/quiet.n" audioHash)" ]; then
	pass "sound: the level plays its music and effects ($loud non-zero sample bytes in 400 steps; none with the pack's sound and music lists taken out); native = sandbox on the sound is the equivalence test's audio digest"
else
	fail "sound: $loud non-zero bytes with the lists, $quiet without"
fi

# music formats: Slope test.lvl plays a tune of its own, a file in its own
# folder; the tests give it a WAV, a MIDI file (libADLMIDI), an NES music
# file and a Game Boy music file (libgme) in that place, in a copy of the
# level, with the sound effects of the pack taken out so that only the tune
# is heard; native = sandbox on each; and the same level with its tune file
# taken out plays nothing
python3 -I -c "
import sys, zipfile
src = zipfile.ZipFile(sys.argv[1])
with zipfile.ZipFile(sys.argv[2], 'w') as out:
    for i in src.infolist():
        if i.filename != 'sound/tone.wav':
            out.writestr(i, src.read(i.filename))
" "$work/pack.zip" "$work/nosfx.zip"
tuneset() { # tuneset <ext> [missing]: the episodes zip with a copy of the level that plays tune.<ext>
	python3 -I -c "
import subprocess, sys, zipfile
ext, missing = sys.argv[3], len(sys.argv) > 4
src = zipfile.ZipFile(sys.argv[1])
level = src.read('worlds/Slope test.lvl').replace(b'Charles Ray - Hit the road jack - loop-Nineko.vgz', ('tune.' + ext).encode())
tune = subprocess.run(['python3', '-I', sys.argv[2], '--tune', ext, '/dev/stdout'], capture_output=True, check=True).stdout
with zipfile.ZipFile(sys.argv[1] + '.' + ext + ('.missing' if missing else '') + '.zip', 'w') as out:
    for i in src.infolist():
        out.writestr(i, src.read(i.filename))
    out.writestr('worlds/Tune test.lvl', level)
    if not missing:
        out.writestr('worlds/Slope test/tune.' + ext, tune)
" "$work/episodes.zip" "$here/tests/make-placeholder-pack.py" "$1" ${2:+missing}
}
nonzero() { python3 -I -c "import sys; print(sum(1 for b in open(sys.argv[1], 'rb').read() if b))" "$1"; }
for ext in wav mid nsf gbs; do
	tuneset "$ext"
	mk "tune-$ext" '{"startLevel": "Tune test.lvl"}' "$work/nosfx.zip"
	cp "$work/episodes.zip.$ext.zip" "$work/tune-$ext/episodes.zip"
	"$native" "$work/tune-$ext" --frames 400 --audio "$work/tune-$ext.pcm" > "$work/tune-$ext.n" 2>/dev/null || true
	"$wbx" "$core" "$work/tune-$ext" --frames 400 > "$work/tune-$ext.w" 2>/dev/null || true
	played="$(nonzero "$work/tune-$ext.pcm")"
	if [ "$played" -gt 0 ]; then
		same "music $ext" "$work/tune-$ext.w" "$work/tune-$ext.n" "a $ext tune plays ($played non-zero sample bytes in 400 steps); native = sandbox"
	else
		fail "music $ext: a $ext tune plays nothing"
	fi
done
tuneset mid missing
mk tune-nomid '{"startLevel": "Tune test.lvl"}' "$work/nosfx.zip"
cp "$work/episodes.zip.mid.missing.zip" "$work/tune-nomid/episodes.zip"
"$native" "$work/tune-nomid" --frames 400 --audio "$work/tune-nomid.pcm" > /dev/null 2>&1 || true
if [ "$(nonzero "$work/tune-nomid.pcm")" = 0 ]; then
	pass "music mid: the same level with its MIDI file taken out plays nothing"
else
	fail "music mid: a level without its MIDI file still plays sound"
fi

# The ISO form of a pack: the placeholder pack as an ISO 9660 image with Joliet
# names and the _meta.ini that declares a pack to the engine, given in the pack
# slot. The engine mounts it itself and plays the sound test's level and route
# as it does from the zip: the same pictures, sound and memory, native = sandbox
if command -v genisoimage > /dev/null 2>&1; then
	rm -rf "$work/isodir" && mkdir -p "$work/isodir"
	python3 -I -c "import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$work/pack.zip" "$work/isodir"
	printf '[content]\nengine = "TheXTech"\nplatform = "main"\npack-id = "placeholder"\n' > "$work/isodir/_meta.ini"
	genisoimage -quiet -J -joliet-long -o "$work/pack.iso" "$work/isodir"
	mkdir -p "$work/iso"
	cp "$work/pack.iso" "$work/iso/pack.iso"
	cp "$work/episodes.zip" "$work/iso/episodes.zip"
	printf '{"pack":["pack.iso"],"episodes":["episodes.zip"]}' > "$work/iso/slots"
	printf '{"startLevel": "Slope test.lvl"}' > "$work/iso/settings"
	"$native" "$work/iso" --frames 400 $route > "$work/iso.n" 2>/dev/null || true
	"$wbx" "$core" "$work/iso" --frames 400 $route > "$work/iso.w" 2>/dev/null || true
	same "iso pack" "$work/iso.n" "$work/g.snd" "the pack as an ISO image ($(wc -c < "$work/pack.iso") bytes) plays what the zip plays: 400 steps' pictures, sound and memory"
	same "iso pack" "$work/iso.w" "$work/iso.n" "the ISO pack, native = sandbox"
else
	echo "SKIP iso pack: genisoimage is not installed"
fi

# Save data: the engine's game saves are what Export Save Data lists, by the
# path they have in its save folder. A save is given to a project in the
# savedata slot (a zip of the saves under their paths), the core lists it
# with the same name and bytes in both builds, and a project without one lists
# none; a zip with a file outside the save folder is refused.
python3 -I -c "
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], 'w') as z:
    z.writestr('settings/gamesaves/placeholder/Test World/save1.savx', b'SAV placeholder save 0123456789')
    z.writestr('settings/gamesaves/placeholder/Test World/save2.savx', b'second')
with zipfile.ZipFile(sys.argv[2], 'w') as z:
    z.writestr('thextech.ini', b'[Main]')
" "$work/saves.zip" "$work/badsaves.zip"
mk sd '{"startLevel": "Slope test.lvl"}'
cp "$work/saves.zip" "$work/sd/saves.zip"
printf '{"pack":["pack.zip"],"episodes":["episodes.zip"],"savedata":["saves.zip"]}' > "$work/sd/slots"
mkdir -p "$work/sd-out.n" "$work/sd-out.w"
"$native" "$work/sd" --frames 60 --savedata-out "$work/sd-out.n" > "$work/sd.n" 2>/dev/null || true
"$wbx" "$core" "$work/sd" --frames 60 --savedata-out "$work/sd-out.w" > "$work/sd.w" 2>/dev/null || true
"$native" "$work/g" --frames 60 --savedata-out "$work/sd-out.n" > "$work/sd0.n" 2>/dev/null || true
mk sdbad '{"startLevel": "Slope test.lvl"}'
cp "$work/badsaves.zip" "$work/sdbad/saves.zip"
printf '{"pack":["pack.zip"],"episodes":["episodes.zip"],"savedata":["saves.zip"]}' > "$work/sdbad/slots"
if [ "$(grep -c '^savedata\[' "$work/sd.n")" = 2 ] && grep -q '^savedata\[settings/gamesaves/placeholder/Test World/save1.savx\]=31$' "$work/sd.n" &&
   [ "$(grep -c '^savedata\[' "$work/sd0.n")" = 0 ] &&
   cmp -s "$work/sd-out.n/settings/gamesaves/placeholder/Test World/save1.savx" "$work/sd-out.w/settings/gamesaves/placeholder/Test World/save1.savx" &&
   [ "$(cat "$work/sd-out.w/settings/gamesaves/placeholder/Test World/save2.savx")" = second ]; then
	same "save data" "$work/sd.w" "$work/sd.n" "two saves given in the savedata slot are listed by their paths and bytes, native = sandbox; a project with none lists none"
else
	fail "save data: listed $(grep -c '^savedata\[' "$work/sd.n") (want 2), without $(grep -c '^savedata\[' "$work/sd0.n")"
fi
refuse sdbad "error.save_data_is_not_one_this" "a savedata zip with a file outside the save folder"

# Right held from step 100: Player 1's X moves; without, it stays
"$native" "$work/g" --frames 260 --trace "$work/still.t" --trace-props "$props" > /dev/null 2>&1 || true
x0="$(at "$work/g.t" 99 1)"; x1="$(at "$work/g.t" 249 1)"; s1="$(at "$work/still.t" 249 1)"
if [ -n "$x0" ] && [ "$x0" != "$x1" ] && [ "$x0" = "$s1" ]; then
	pass "input: Right held from step 100 moves Player 1 (X $x0 -> $x1); without it X stays $s1"
else
	fail "input: X before $x0, after Right $x1, without Right $s1"
fi

# Player 1's X written before step 300 (20 pixels to the left, a pixel being
# 2^32 in the engine's own numbers) is the game's from then on
before="$(awk -v f=299 '$1 == f { printf "%d", $4 }' "$work/g.t")"
"$native" "$work/g" --frames 304 $route --poke "300:Player 1.X=$((before - 85899345920))" --trace "$work/pk.t" --trace-props "$props" > /dev/null 2>&1 || true
"$wbx" "$core" "$work/g" --frames 304 $route --poke "300:Player 1.X=$((before - 85899345920))" --trace "$work/pk.w" --trace-props "$props" > /dev/null 2>&1 || true
a="$(at "$work/g.t" 303 1)"; b="$(at "$work/pk.t" 303 1)"
if [ -n "$b" ] && [ "$a" != "$b" ] && awk -v a="$a" -v b="$b" 'BEGIN { exit !(a - b > 3e10 && a - b < 2e11) }' && cmp -s "$work/pk.t" "$work/pk.w"; then
	pass "pokes: Player 1.X written before step 300 (20 pixels left) is $b at step 303, not $a; both builds the same"
else
	fail "pokes: without $a, with $b"
fi

mk other '{"startLevel": "Shelf surf.lvl"}'
"$native" "$work/other" --frames $n $route > "$work/other.n" 2>/dev/null || true
if [ -n "$(value "$work/other.n" domain\\[Game\ State\\])" ] && [ "$(value "$work/other.n" domain\\[Game\ State\\])" != "$(value "$work/g.n" domain\\[Game\ State\\])" ]; then
	pass "settings: startLevel Shelf surf.lvl plays another level than Slope test.lvl (the memory differs)"
else
	fail "settings: two levels, one memory"
fi

# the second player: its pad connects when one of its buttons is pressed
mk two '{"startLevel": "Slope test.lvl", "players": 2}'
"$native" "$work/two" --frames 400 --press 100:r:100 --trace "$work/two.t" --trace-props "Player 2.X,Players" > "$work/two.n" 2>/dev/null || true
"$wbx" "$core" "$work/two" --frames 400 --press 100:r:100 > "$work/two.w" 2>/dev/null || true
if [ "$(at "$work/two.t" 399 2)" = 2 ] && [ "$(at "$work/two.t" 99 1)" != "$(at "$work/two.t" 250 1)" ]; then
	same "two players" "$work/two.w" "$work/two.n" "players 2: player 2's pad (lower case keys) moves Player 2 (X $(at "$work/two.t" 99 1) -> $(at "$work/two.t" 250 1)); native = sandbox"
else
	fail "two players: players $(at "$work/two.t" 399 2), Player 2 X $(at "$work/two.t" 99 1) -> $(at "$work/two.t" 250 1)"
fi

# the menu: the title menu answers the pad - Down moves its cursor, Start
# chooses the item: its page changes
mk menu '{}'
menuroute="--press 150:D:3 --press 250:E:3 --press 350:E:3"
mprops="In Menu,Menu Mode,Menu Cursor"
"$native" "$work/menu" --frames 600 $menuroute --trace "$work/menu.t" --trace-props "$mprops" > "$work/menu.n" 2>/dev/null || true
"$wbx" "$core" "$work/menu" --frames 600 $menuroute > "$work/menu.w" 2>/dev/null || true
c0="$(at "$work/menu.t" 140 3)"; c1="$(at "$work/menu.t" 200 3)"; m0="$(at "$work/menu.t" 240 2)"; m1="$(at "$work/menu.t" 599 2)"
if [ "$(at "$work/menu.t" 140 1)" = 1 ] && [ -n "$c1" ] && [ "$c0" != "$c1" ] && [ "$m0" != "$m1" ]; then
	same menu "$work/menu.w" "$work/menu.n" "the title menu: Down moves its cursor ($c0 -> $c1), Start changes its page ($m0 -> $m1); native = sandbox, 600 steps"
else
	fail "menu: cursor $c0 -> $c1, page $m0 -> $m1 (in menu $(at "$work/menu.t" 140 1))"
fi

# nothing is written on the computer's disk
if command -v strace > /dev/null 2>&1; then
	calls=open,openat,creat,mkdir,mkdirat,unlink,unlinkat,rename,renameat,renameat2,truncate,link,symlink
	strace -f -o "$work/strace.n" -e trace=$calls "$native" "$work/g" --frames 300 $route > /dev/null 2>&1 || true
	strace -f -o "$work/strace.w" -e trace=$calls "$wbx" "$core" "$work/g" --frames 300 $route > /dev/null 2>&1 || true
	written="$(cat "$work/strace.n" "$work/strace.w" | grep -E 'O_WRONLY|O_RDWR|O_CREAT|O_TRUNC|mkdir|unlink|rename|truncate|link\(' | grep -v '= -1' | head -3)"
	if [ ! -s "$work/strace.n" ] || [ ! -s "$work/strace.w" ] || [ -n "$written" ]; then
		fail "disk: written on the disk: ${written:-no trace}"
	else
		pass "disk: the route opens nothing on the disk to write, and makes, removes or renames nothing, in either build"
	fi
else
	echo "SKIP disk: nothing written on the disk - strace is not installed"
fi

# the route one step different
"$native" "$work/g" --frames $n $(echo "$route" | sed 's/--press 150:Z:20/--press 151:Z:20/') > "$work/teeth" 2>/dev/null || true
if digests "$work/teeth" | cmp -s - "$work/g.n.d"; then
	fail "teeth: a route one step different digests the same"
else
	pass "teeth: a route one step different digests differently"
fi

if [ -n "$realpack" ]; then
	echo "== real asset pack ($realpack)"
	mk real '{}' "$realpack"
	"$native" "$work/real" --frames 600 > "$work/real.n" 2>/dev/null || true
	"$wbx" "$core" "$work/real" --frames 600 > "$work/real.w" 2>/dev/null || true
	same "real pack" "$work/real.w" "$work/real.n" "native = sandbox, 600 steps from power on"
else
	echo "SKIP real pack: no asset pack given (-p <pack.zip>); it is never in the repository"
fi

echo
if [ $fails -eq 0 ]; then
	echo "gate: all tests passed"
else
	echo "gate: $fails test(s) failed"
	exit 1
fi
