#!/bin/bash
# The frontend half of the tests: the package, as Chimera loads it - through
# chimera-run, the engine without the window - on the tests' own content (a
# placeholder asset pack and the engine's test levels: tests/make-placeholder-pack.py,
# tests/make-episodes.py; no game). A project is made with the pack and the
# episodes in its slots and a route of 400 steps through a test level; its
# memory (Game State) and last picture must be the native reference's, with a
# state saved and loaded before every step, with a state carried into another
# process, and replaying the movie chimera-run recorded; the project must name
# the zips by their SHA-1; and the package's own refusal (no pack) must reach
# the frontend.
#
# Nothing is written under the Chimera checkout: the work is in build/frontend.
#
# Usage: ./run-frontend.sh [--chimera-root <path>] [-m <miniBox dir>]
set -u

here="$(cd "$(dirname "$0")" && pwd)"
wb="$(cd "$here/.." && pwd)"
root="$(cd "$wb/.." && pwd)"
chimera_root=""
mb="${MINIBOX_DIR:-}"
while [ $# -gt 0 ]; do
	case "$1" in
		--chimera-root) chimera_root="$2"; shift ;;
		-m) mb="$2"; shift ;;
		*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
	shift
done
if [ -z "$chimera_root" ]; then
	for candidate in "$root/../chimera" "$HOME/chimera"; do
		[ -d "$candidate" ] && { chimera_root="$candidate"; break; }
	done
fi
[ -n "$chimera_root" ] && [ -d "$chimera_root" ] || { echo "chimera checkout not found; pass --chimera-root" >&2; exit 1; }
chimera_root="$(cd "$chimera_root" && pwd)"
[ -n "$mb" ] || mb="$chimera_root/extern/chimera-common-minibox"

crun="$chimera_root/build/dll/chimera-run"
rn="$root/build/native/run-native"
work="$root/build/frontend"
rm -rf "$work"
mkdir -p "$work"
ok=0; failed=0; skipped=0
report() { # report <name> <PASS|FAIL|SKIP> <what>
	echo "$2 $1: $3"
	case "$2" in PASS) ok=$((ok + 1)) ;; FAIL) failed=$((failed + 1)) ;; *) skipped=$((skipped + 1)) ;; esac
}

echo "== the package and the native reference"
make -C "$wb" -f native.mk MB="$mb" -j"${JOBS:-8}" > "$work/native.log" 2>&1 || { tail -5 "$work/native.log"; echo "native build failed"; exit 1; }
"$wb/build-package.sh" -m "$mb" -o "$work/pkg" > "$work/package.log" 2>&1 || { tail -5 "$work/package.log"; echo "package build failed"; exit 1; }
pkg="$work/pkg/thextech.chimeraCore"
python3 -I "$here/make-placeholder-pack.py" "$rn" "$work/pack.zip" "$work/mk" "$root/extern/TheXTech/test/levels/Slope test.lvl" > /dev/null 2>&1
python3 -I "$here/make-episodes.py" "$root/extern/TheXTech/test" "$work/episodes.zip" > /dev/null
if [ ! -x "$crun" ]; then
	report "engine" SKIP "no chimera-run at $crun"
	echo; echo "$ok ok, $failed failed, $skipped skipped"; exit 0
fi

frames=400
settings='{"startLevel": "Slope test.lvl"}'
piece="100:R:150 150:Z:20 300:R:50"
route=""; for p in $piece; do route="$route --press $p"; done
python3 -I "$here/make-movie.py" "$pkg" $frames "$work/route.log" $piece
python3 -I "$here/make-movie.py" "$pkg" 100 "$work/rest.log" 0:R:50   # the movie from step 300 on (R held for 50 steps)

mkdir -p "$work/native" "$work/p" "$work/rest" "$work/rec"
cp "$work/pack.zip" "$work/episodes.zip" "$work/native/"
printf '{"pack":["pack.zip"],"episodes":["episodes.zip"]}' > "$work/native/slots"
printf '%s' "$settings" > "$work/native/settings"
# shellcheck disable=SC2086
"$rn" "$work/native" --frames $frames $route --dump-domain "Game State" "$work/native.gs.bin" --screenshot "$((frames - 1)):$work/native.tga" > /dev/null 2>&1

newp() { # newp <dir> <movie>
	cp "$work/pack.zip" "$work/episodes.zip" "$work/$1/"
	"$crun" --new-project "$work/$1/t.chimeraProject" "$pkg" --movie "$2" --settings "$settings" \
		--file "pack=$work/$1/pack.zip" --file "episodes=$work/$1/episodes.zip" > "$work/$1.new.log" 2>&1
}
runp() { # runp <dir> <tag> [options]
	d="$1"; t="$2"; shift 2
	( cd "$work" && "$crun" --project "$work/$d/t.chimeraProject" "$pkg" --meta "$work/$t.meta" "$@" > "$work/$t.log" 2>&1 )
}
ends() { # ends <tag>: its Game State and last picture are the reference's
	grep -q '^status=OK' "$work/$1.meta" 2>/dev/null && cmp -s "$work/native.gs.bin" "$work/$1.gs" &&
		python3 "$here/compare-pictures.py" "$work/native.tga" "$work/$1.tga" > /dev/null 2>&1
}
newp p "$work/route.log"
runp p f1 --frames $frames --dump "Game State=$work/f1.gs" --final-screenshot "$work/f1.tga" --record "$work/rec.log"
runp p f2 --frames $frames --rerecord --dump "Game State=$work/f2.gs" --final-screenshot "$work/f2.tga"
runp p f3 --frames 300 --save-state "299=$work/f3.state"
newp rest "$work/rest.log"
runp rest f4 --state "$work/f3.state" --frames 100 --dump "Game State=$work/f4.gs" --final-screenshot "$work/f4.tga"
newp rec "$work/rec.log"
runp rec f5 --frames $frames --dump "Game State=$work/f5.gs" --final-screenshot "$work/f5.tga"
named="$(python3 -I - "$work/p/t.chimeraProject" "$(sha1sum "$work/pack.zip" | cut -c1-40)" "$(sha1sum "$work/episodes.zip" | cut -c1-40)" <<'PY' 2> /dev/null
import json, sys, zipfile
files = json.loads(zipfile.ZipFile(sys.argv[1]).read("project.json"))["files"]
got = sorted((f["slot"], f["name"], f["sha1"].lower()) for f in files)
print("yes" if got == [("episodes", "episodes.zip", sys.argv[3]), ("pack", "pack.zip", sys.argv[2])] else "no: %s" % got)
PY
)"
if ends f1 && ends f2 && ends f4 && ends f5 && [ "$named" = yes ]; then
	report "engine" PASS "a project with the pack and the episodes in its slots: Game State and the last picture are the native reference's after $frames steps, with a state around every step, from a state carried into another process, and replaying the movie chimera-run recorded; the zips are in the project by SHA-1"
else
	report "engine" FAIL "straight $(ends f1 && echo same || echo "differs $(grep -m1 detail= "$work/f1.meta" 2>/dev/null)"); rerecord $(ends f2 && echo same || echo differs); carried $(ends f4 && echo same || echo differs); recorded $(ends f5 && echo same || echo differs); named $named; $(tail -1 "$work/p.new.log")"
fi

# a Turbo seek runs frames without drawing them and stores states on the way:
# each must be the same bytes as a state stored after the same frames drawn
# (the picture handed out is in no state)
runp p turbo --check-turbo-states 100,200,300
if [ $? -eq 0 ] && [ "$(grep -c ': the same' "$work/turbo.log")" = 3 ]; then
	report "engine:turbo-states" PASS "states stored at frames 100, 200 and 300 of the route are the same bytes drawn or not"
else
	report "engine:turbo-states" FAIL "$(grep '^turbo-states ' "$work/turbo.log" | grep -v ': the same' | head -4 | tr '\n' ' ')(build/frontend/turbo.log)"
fi

# the package's own refusal reaches the frontend: a project with no pack
mkdir -p "$work/nopack"
"$crun" --new-project "$work/nopack/t.chimeraProject" "$pkg" --movie "$work/route.log" --settings "$settings" > "$work/nopack.new.log" 2>&1
if grep -qi "pack" "$work/nopack.new.log" && [ ! -s "$work/nopack/t.chimeraProject" ]; then
	report "refusal" PASS "a project with no asset pack is refused when it is made: $(head -1 "$work/nopack.new.log" | cut -c1-120)"
else
	report "refusal" FAIL "a project with no pack: $(head -2 "$work/nopack.new.log" | tr '\n' ' ' | cut -c1-200)"
fi

# Export Save Data through Chimera: a project with a save in its savedata slot
# gives it back, by its path and bytes, from chimera-run's export
mkdir -p "$work/sd"
cp "$work/pack.zip" "$work/episodes.zip" "$work/sd/"
python3 -I -c "
import zipfile
with zipfile.ZipFile('$work/sd/saves.zip', 'w') as z:
    z.writestr('settings/gamesaves/placeholder/Test World/save1.savx', b'SAV placeholder save 0123456789')
"
"$crun" --new-project "$work/sd/t.chimeraProject" "$pkg" --movie "$work/route.log" --settings "$settings" \
	--file "pack=$work/sd/pack.zip" --file "episodes=$work/sd/episodes.zip" --file "savedata=$work/sd/saves.zip" > "$work/sd.new.log" 2>&1
( cd "$work" && "$crun" --project "$work/sd/t.chimeraProject" "$pkg" --frames 20 --export-savedata "$work/sd/out" > "$work/sd.log" 2>&1 )
if [ "$(cat "$work/sd/out/settings/gamesaves/placeholder/Test World/save1.savx" 2>/dev/null)" = "SAV placeholder save 0123456789" ]; then
	report "savedata" PASS "a save given in the project's savedata slot is exported by Chimera under its own path, with its bytes"
else
	report "savedata" FAIL "no exported save: $(tail -1 "$work/sd.log")"
fi

# ---------------------------------------------------------------- the window
chimera_exe="$chimera_root/build/meson-linux/source/ui/chimera"
if [ ! -x "$chimera_exe" ]; then
	report "window" SKIP "Chimera's window is not built: $chimera_exe"
	echo; echo "$ok ok, $failed failed, $skipped skipped"; [ "$failed" -eq 0 ]; exit
fi
# Chimera's window, run headless (it needs no display): its settings, cache and
# recovery files the run's own, and nothing carried over from a Chimera
# installed on this machine
export ALSOFT_DRIVERS=null CHIMERA_QT_CACHE="$work/qt-cache" CHIMERA_QT_RECOVERY="$work/qt-recovery" \
	CHIMERA_QT_HASHES="$work/qt-file-hashes.txt" CHIMERA_QT_CHIMERA_SETTINGS="$work/no-chimera-config.ini" MINIBOX_LOG="$work/minibox.log"
config="$work/settings.json"
python3 -I -c "import json, sys; json.dump({'paths.base': sys.argv[2]}, open(sys.argv[1], 'w'), indent=2)" "$config" "$work"
gui() { # gui <tag> <project> <frames>
	local tag="$1" project="$2" nframes="$3"
	mkdir -p "$work/$tag"
	printf 'frames=%s\nout=%s\nmeta=%s\nx_offset=%s\n' "$nframes" "$work/$tag" "$work/$tag/meta.txt" "$xoff" > "$work/$tag/job.txt"
	( cd "$work" && MINIHAWK_JOB="$work/$tag/job.txt" timeout 300 "$chimera_exe" --headless "--config=$config" \
		"--core=$pkg" "--project=$project" "--lua=$here/frontend.lua" ) > "$work/$tag.log" 2>&1
}
meta() { sed -n "s/^$2=//p" "$work/$1/meta.txt" 2>/dev/null; }
# where Player 1.X is in the block, from the table the core exports
"$rn" "$work/native" --frames 1 --props-json "$work/props.json" > /dev/null 2>&1
xoff="$(python3 -I -c "
import json, re, sys
t = open(sys.argv[1]).read()
print(re.search(r'\"Player 1.X\".*?\"offset\": (\\d+)', t, re.S).group(1))" "$work/props.json" 2> /dev/null || echo 48)"
nprops="$(python3 -I -c "import json; print(len(json.load(open('$work/props.json'))['properties']))" 2> /dev/null)"
cp "$work/pack.zip" "$work/episodes.zip" "$work/p/" 2> /dev/null
gui gui "$work/p/t.chimeraProject" $frames
if [ "$(meta gui status)" = OK ] && cmp -s "$work/native.gs.bin" "$work/gui/gamestate.bin"; then
	report "window:project" PASS "the project opened in Chimera's window: after $(meta gui frames) steps ($(meta gui lag) lag) Game State is the reference's"
else
	report "window:project" FAIL "status $(meta gui status) $(meta gui detail) (build/frontend/gui.log: $(tail -1 "$work/gui.log" | cut -c1-120))"
fi
if [ "$(meta gui game_list)" = absent ]; then
	report "window:properties" SKIP "this Chimera has no game.* library"
elif [ "$(meta gui game_list)" = "$nprops" ] && [ -n "$(meta gui game_x)" ] && [ "$(meta gui game_set)" = true ] && [ "$(meta gui game_lives_after_set)" = 7 ] && [ "$(meta gui game_unknown)" = nil ]; then
	report "window:properties" PASS "game.list() has the core's $nprops; Player 1.X by name is $(meta gui game_x); Lives set to 7 took; an unknown name is nil"
else
	report "window:properties" FAIL "list $(meta gui game_list)/$nprops, x $(meta gui game_x), set $(meta gui game_set)->$(meta gui game_lives_after_set) $(meta gui game_error)"
fi
printf 'out=%s/keys.controls.json\nmeta=%s/keys.meta.txt\n' "$work" "$work" > "$work/job.keys.txt"
python3 -I -c "import json, sys; json.dump({'paths.base': sys.argv[2]}, open(sys.argv[1], 'w'), indent=2)" "$work/settings.keys.json" "$work"
( cd "$work" && MINIHAWK_JOB="$work/job.keys.txt" timeout 300 "$chimera_exe" --headless "--config=$work/settings.keys.json" \
	"--core=$pkg" "--project=$work/p/t.chimeraProject" "--lua=$here/dump-controls.lua" ) > "$work/keys.log" 2>&1
if grep -q "^status=OK" "$work/keys.meta.txt" 2>/dev/null && python3 -I "$here/check-keybinds.py" "$work/keys.controls.json" "$wb/default_keybinds.json" "Super Mario Bros. X" > "$work/keys.txt" 2>&1; then
	report "window:keybinds" PASS "$(cat "$work/keys.txt")"
else
	report "window:keybinds" FAIL "$(head -1 "$work/keys.txt" 2>/dev/null) (build/frontend/keys.log)"
fi

echo; echo "$ok ok, $failed failed, $skipped skipped"
[ "$failed" -eq 0 ]
