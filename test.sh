#!/bin/bash
# test.sh: run every kicad-cli command the Typmax editor uses against a built helper, on the fixtures in test/.
#
#   ./test.sh dist/typmax-kicad-helper-10.0.5-aarch64-apple-darwin.tar.xz     (checks SHA256SUMS beside it, unpacks)
#   ./test.sh path/to/typmax-kicad-helper-10.0.5-aarch64-apple-darwin          (an unpacked tree)
#
# Everything runs in a fresh temporary directory with an empty HOME and a minimal environment (PATH, HOME, TMPDIR,
# LANG=C, as the editor runs kicad-cli), so no KiCad settings or libraries from this Mac are used. Each command must
# exit 0 and write its output. Then a copy of the tree, re-signed ad hoc without the Hardened Runtime (which strips
# DYLD_* variables), is run with DYLD_PRINT_LIBRARIES=1: every library dyld loads must be a system library or a file
# inside that copy. The copy has the same load commands as the signed tree; only its signatures differ.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
FIX="$HERE/test/fixtures"
die() { printf 'test.sh: error: %s\n' "$*" >&2; exit 1; }
[ $# -eq 1 ] || { sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }

T="$(mktemp -d "${TMPDIR:-/tmp}/typmax-kicad-helper-test.XXXXXX")"
T="$(cd "$T" && pwd -P)"   # dyld prints real paths (/private/var/..., no //)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/home" "$T/tmp" "$T/work" "$T/out"

case "$1" in
  *.tar.xz)
    [ -f "$1" ] || die "no such file: $1"
    sums="$(dirname "$1")/SHA256SUMS"
    if [ -f "$sums" ]; then
      (cd "$(dirname "$1")" && grep -F "  $(basename "$1")" SHA256SUMS | shasum -a 256 -c - >/dev/null) || die "$(basename "$1") does not match SHA256SUMS"
      echo "ok   SHA256SUMS matches $(basename "$1")"
    fi
    tar -xf "$1" -C "$T"
    H="$(find "$T" -mindepth 1 -maxdepth 1 -type d -name 'typmax-kicad-helper-*' | head -n 1)" ;;
  *)
    [ -x "$1/Contents/MacOS/kicad-cli" ] || die "$1 has no Contents/MacOS/kicad-cli"
    cp -R "$1" "$T/helper"; H="$T/helper" ;;
esac
CLI="$H/Contents/MacOS/kicad-cli"
[ -x "$CLI" ] || die "the archive holds no Contents/MacOS/kicad-cli"
cp -R "$FIX/." "$T/work/"
W="$T/work"; O="$T/out"; B="$W/pmw3360_pcb_ffc.kicad_pcb"; S="$W/pmw3360_pcb_ffc.kicad_sch"

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n' "$1"; [ -z "${2:-}" ] || printf '%s\n' "$2" | tail -n 15 | sed 's/^/     /'; }
kc() { env -i PATH=/usr/bin:/bin HOME="$T/home" TMPDIR="$T/tmp/" LANG=C "$CLI" "$@"; }

# run NAME CHECK -- ARGV...: kicad-cli ARGV must exit 0, then CHECK (a shell test over $O) must hold
run() {
  local name="$1" check="$2"; shift 3
  local log="$T/log.txt" t0 t1
  t0=$(date +%s)
  if kc "$@" > "$log" 2>&1; then
    t1=$(date +%s)
    if eval "$check"; then ok "$name ($((t1 - t0)) s)"; else bad "$name: exit 0 but no output ($check)" "$(cat "$log")"; fi
  else
    bad "$name: exit $?" "$(cat "$log")"
  fi
}
nonempty() { local f; for f in "$@"; do [ -s "$f" ] || return 1; done; }
count() { find "$1" -name "$2" -type f -size +0 | wc -l | tr -d ' '; }

# ---- signature ----------------------------------------------------------------------------------------------------
if codesign --verify --strict "$CLI" 2>/dev/null; then ok "codesign --verify --strict kicad-cli"; else bad "codesign --verify --strict kicad-cli"; fi
sig="$(codesign -dv "$CLI" 2>&1 || true)"
printf '     %s\n' "$(printf '%s\n' "$sig" | grep -E '^(Authority=Developer ID Application|TeamIdentifier|Timestamp)' | tr '\n' ';')"
printf '     spctl: %s\n' "$(spctl -a -vv -t open --context context:primary-signature "$CLI" 2>&1 | tr '\n' ' ')"

# ---- the commands -------------------------------------------------------------------------------------------------
# the first run of a freshly downloaded, signed tree can take minutes while macOS checks every signature
t0=$(date +%s); v="$(kc version 2>&1 || true)"; t1=$(date +%s)
if [ "$v" = 10.0.5 ]; then ok "version -> $v (first run: $((t1 - t0)) s)"; else bad "version said '$v'"; fi
help="$(kc pcb export --help 2>&1 || true)"
missing=""
for verb in gerbers drill pos ipcd356 step odb ipc2581 pdf svg glb; do
  printf '%s\n' "$help" | grep -qE "^[[:space:]]+$verb([[:space:]]|$)" || missing="$missing $verb"
done
if [ -z "$missing" ]; then ok "pcb export --help lists every verb the editor uses"; else bad "pcb export --help lacks:$missing" "$help"; fi

# --layers as the editor builds it: the board's copper layers, then the technical ones
COPPER="$(grep -oE '\([0-9]+ "(F|B|In[0-9]+)\.Cu" signal' "$B" | sed -E 's/.*"(.*)".*/\1/' | paste -sd, -)"
[ -n "$COPPER" ] || die "the test board names no copper layers"
LAYERS="$COPPER,F.Mask,B.Mask,F.Paste,B.Paste,F.Silkscreen,B.Silkscreen,Edge.Cuts"
N_LAYERS="$(printf '%s\n' "$LAYERS" | tr , '\n' | grep -c .)"
mkdir -p "$O/g" "$O/gj" "$O/d" "$O/svg" "$O/ssvg"
run "pcb export gerbers" '[ "$(count "$O/g" "*.g*")" -ge "$N_LAYERS" ]' -- \
  pcb export gerbers --layers "$LAYERS" --disable-aperture-macros --exclude-refdes --exclude-value -o "$O/g/" "$B"
run "pcb export gerbers (JLCPCB: --no-x2)" '[ "$(count "$O/gj" "*.g*")" -ge "$N_LAYERS" ]' -- \
  pcb export gerbers --layers "$LAYERS" --disable-aperture-macros --exclude-refdes --exclude-value --no-x2 -o "$O/gj/" "$B"
run "pcb export drill" '[ "$(count "$O/d" "*.drl")" -ge 1 ]' -- \
  pcb export drill --format excellon --excellon-units mm --excellon-zeros-format decimal --drill-origin absolute \
  --excellon-oval-format alternate -o "$O/d/" "$B"
run "pcb export pos" 'nonempty "$O/positions.csv"' -- \
  pcb export pos --format csv --units mm --side both -o "$O/positions.csv" "$B"
run "pcb export pos (JLCPCB: --exclude-dnp)" 'nonempty "$O/positions-j.csv"' -- \
  pcb export pos --format csv --units mm --side both --exclude-dnp -o "$O/positions-j.csv" "$B"
run "pcb export ipcd356" 'nonempty "$O/netlist.ipc"' -- pcb export ipcd356 -o "$O/netlist.ipc" "$B"
run "pcb export step" 'nonempty "$O/board.step"' -- pcb export step -o "$O/board.step" "$B"
run "pcb export odb" 'nonempty "$O/board-odb.zip"' -- \
  pcb export odb --compression zip --units mm -o "$O/board-odb.zip" "$B"
run "pcb export ipc2581" 'nonempty "$O/board-ipc2581.xml"' -- \
  pcb export ipc2581 --version C --units mm -o "$O/board-ipc2581.xml" "$B"
run "pcb export pdf (drawing)" 'nonempty "$O/board-drawing.pdf"' -- \
  pcb export pdf --layers "$LAYERS" --common-layers Edge.Cuts --mode-multipage --black-and-white --scale 0 \
  --exclude-refdes --exclude-value --no-property-popups -o "$O/board-drawing.pdf" "$B"
run "pcb export svg (drawing)" '[ "$(count "$O/svg" "*.svg")" -ge 1 ]' -- \
  pcb export svg --layers "$LAYERS" --common-layers Edge.Cuts --mode-multi --black-and-white --fit-page-to-board \
  --exclude-drawing-sheet -o "$O/svg/" "$B"
run "pcb export pdf (assembly front)" 'nonempty "$O/assembly-front.pdf"' -- \
  pcb export pdf --mode-single --layers F.Fab,Edge.Cuts --black-and-white --drill-shape-opt 0 --scale 0 \
  --no-property-popups -o "$O/assembly-front.pdf" "$B"
run "pcb export pdf (assembly back)" 'nonempty "$O/assembly-back.pdf"' -- \
  pcb export pdf --mode-single --layers B.Fab,Edge.Cuts --mirror --black-and-white --drill-shape-opt 0 --scale 0 \
  --no-property-popups -o "$O/assembly-back.pdf" "$B"
cp "$B" "$W/fill.kicad_pcb"
run "pcb drc --refill-zones --save-board" 'nonempty "$O/drc.rpt" "$W/fill.kicad_pcb"' -- \
  pcb drc --refill-zones --save-board -o "$O/drc.rpt" "$W/fill.kicad_pcb"

# pcb export glb as the editor runs it: one footprint holding a stock model under KICAD10_3DMODEL_DIR. The model is
# the board's own STEP, made above (KiCad 10's stock models are STEP files).
M="$W/models/Test.3dshapes"; mkdir -p "$M"
if [ -s "$O/board.step" ]; then cp "$O/board.step" "$M/board.step"; fi
cat > "$W/model.kicad_pcb" <<'EOF'
(kicad_pcb (version 20240108) (generator "typmax")
  (general (thickness 1.6))
  (layers (0 "F.Cu" signal) (31 "B.Cu" signal) (44 "Edge.Cuts" user))
  (footprint "Typmax:Model" (layer "F.Cu") (at 0 0)
    (model "${KICAD10_3DMODEL_DIR}/Test.3dshapes/board.step" (offset (xyz 0 0 0)) (scale (xyz 1 1 1)) (rotate (xyz 0 0 0)))
  )
)
EOF
glb_ok() { [ -s "$O/model.glb" ] && [ "$(head -c 4 "$O/model.glb")" = glTF ] && LC_ALL=C grep -q '"meshes"' "$O/model.glb"; }
run "pcb export glb (a STEP model)" glb_ok -- \
  pcb export glb --no-board-body --subst-models --user-origin 0x0mm --force -o "$O/model.glb" \
  -D "KICAD10_3DMODEL_DIR=$W/models" "$W/model.kicad_pcb"

run "sch export pdf (--pages 1)" 'nonempty "$O/schematic.pdf"' -- \
  sch export pdf --black-and-white --no-background-color --exclude-pdf-property-popups --exclude-pdf-metadata \
  -o "$O/schematic.pdf" --pages 1 "$S"
run "sch export svg" '[ "$(count "$O/ssvg" "*.svg")" -ge 1 ]' -- \
  sch export svg --black-and-white --no-background-color -o "$O/ssvg/" "$S"
run "fp upgrade --force" '[ "$(count "$O/upgraded.pretty" "*.kicad_mod")" -ge 1 ]' -- \
  fp upgrade --force "$W/pmw3360_pcb.pretty" -o "$O/upgraded.pretty"

# ---- every library from inside the tree ---------------------------------------------------------------------------
A="$T/adhoc"; cp -R "$H" "$A"
find "$A/Contents" -type f | while IFS= read -r f; do
  case "$(file -b "$f")" in Mach-O*) codesign --force --sign - "$f" 2>/dev/null ;; esac
done
DY="$T/dyld.txt"; : > "$DY"
dyld_run() { env -i PATH=/usr/bin:/bin HOME="$T/home" TMPDIR="$T/tmp/" LANG=C DYLD_PRINT_LIBRARIES=1 "$A/Contents/MacOS/kicad-cli" "$@" >/dev/null 2>>"$DY" || true; }
mkdir -p "$O/dy"
dyld_run pcb export step -o "$O/dy/b.step" "$B"
dyld_run pcb export glb --no-board-body --subst-models --force -o "$O/dy/m.glb" -D "KICAD10_3DMODEL_DIR=$W/models" "$W/model.kicad_pcb"
dyld_run sch export svg -o "$O/dy/" "$S"
loaded="$(sed -n 's/^dyld\[[0-9]*\]: \(<[^>]*> \)\{0,1\}\(\/.*\)$/\2/p' "$DY" | sort -u)"
n_all="$(printf '%s\n' "$loaded" | grep -c . || true)"
n_in="$(printf '%s\n' "$loaded" | grep -cF "$A/" || true)"
outside="$(printf '%s\n' "$loaded" | grep -vF "$A/" | grep -vE '^(/System/|/usr/lib/)' || true)"
kifaces="$(printf '%s\n' "$loaded" | grep -c '\.kiface$' || true)"
if [ "$n_in" -gt 100 ] && [ -z "$outside" ] && [ "$kifaces" -ge 2 ]; then
  ok "DYLD_PRINT_LIBRARIES: $n_in of $n_all images from inside the tree (incl. $kifaces kifaces), the rest /System or /usr/lib"
  printf '%s\n' "$loaded" | grep -F "$A/" | sed "s|^$A/|     |" > "$T/inside.txt"
  [ -z "${TEST_LIST_LIBS:-}" ] || cat "$T/inside.txt"
else
  bad "DYLD_PRINT_LIBRARIES: $n_in inside the tree, $kifaces kifaces; loaded from elsewhere:" "${outside:-(none)}"
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
