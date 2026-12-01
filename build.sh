#!/bin/bash
# build.sh: make the Typmax KiCad helper, a trimmed, signed and notarised copy of KiCad's kicad-cli for macOS arm64.
#
#   ./build.sh --app /Applications/KiCad/KiCad.app --version 10.0.5 [--out dist] [--skip-notarise]
#
# What it does, in order:
#   1. checks the KiCad.app: its Info.plist version and `kicad-cli version` must both be --version, and kicad-cli
#      must carry KiCad's own Developer ID signature (team 9FQDHNY6U2);
#   2. walks the load closure of kicad-cli and of the plug-ins it opens at run time (_pcbnew.kiface,
#      _eeschema.kiface): every `otool -L` entry, with @rpath, @loader_path and
#      @executable_path resolved, recursively. System libraries (/System, /usr/lib) are left out, and so are LC_RPATHs
#      of KiCad's build machine, which are also deleted from the copies;
#   3. copies that closure into the same bundle layout (Contents/MacOS, Contents/Frameworks, Contents/PlugIns), so
#      every relative path still resolves; keeps symlinks as symlinks; thins each Mach-O to arm64 and runs `strip -x`;
#   4. signs every Mach-O inside out with the Developer ID identity, the Hardened Runtime and a secure timestamp
#      (kicad-cli last), and verifies each signature;
#   5. notarises a zip of the tree with `notarytool submit --wait`. A bare tree of command-line files has no bundle
#      to staple a ticket to, so Gatekeeper finds the ticket online on first run;
#   6. writes typmax-kicad-helper-<version>-aarch64-apple-darwin.tar.xz and SHA256SUMS into --out.
#
# Signing and notarisation settings are read the way typmax-editor's scripts/release-mac.sh reads them, and are never
# printed: SIGN_IDENTITY (default: the Developer ID Application certificate below, which must be in the keychain);
# the App Store Connect API key in the macOS Keychain (service "dotfiles", accounts asc_api_key_id, asc_issuer_id and
# asc_api_key_p8_b64), else the notarytool keychain profile NOTARY_PROFILE (default typmax-notary).
#
# --skip-notarise makes a TEST BUILD: signed but not notarised, with NOT-NOTARISED.txt beside the archive. Never
# publish one.
set -euo pipefail

SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application: Enraio (A3P62H3ZAR)}"
NOTARY_PROFILE="${NOTARY_PROFILE:-typmax-notary}"
KICAD_TEAM=9FQDHNY6U2   # KiCad Services Corporation, the signer of the official macOS DMG
ARCH=arm64
TRIPLE=aarch64-apple-darwin
HERE="$(cd "$(dirname "$0")" && pwd)"

die() { printf 'build.sh: error: %s\n' "$*" >&2; exit 1; }
log() { printf '==> %s\n' "$*"; }

usage() { sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

APP=""; VERSION=""; OUT="$HERE/dist"; SKIP_NOTARISE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --app) [ $# -ge 2 ] || die "--app needs a path"; APP="$2"; shift 2 ;;
    --version) [ $# -ge 2 ] || die "--version needs a value"; VERSION="$2"; shift 2 ;;
    --out) [ $# -ge 2 ] || die "--out needs a path"; OUT="$2"; shift 2 ;;
    --skip-notarise) SKIP_NOTARISE=1; shift ;;
    -h|--help) usage 0 ;;
    *) printf 'build.sh: unknown argument: %s\n' "$1" >&2; usage 2 ;;
  esac
done
[ -n "$APP" ] || die "--app is required (the KiCad.app to trim)"
[ -n "$VERSION" ] || die "--version is required (the KiCad version this build must be, e.g. 10.0.5)"
case "$VERSION" in *[!0-9.]*|"") die "--version must look like 10.0.5, not '$VERSION'" ;; esac

# ---- preflight ----------------------------------------------------------------------------------------------------
for tool in otool lipo strip install_name_tool codesign ditto xcrun shasum tar xz plutil security /usr/libexec/PlistBuddy; do
  command -v "$tool" >/dev/null 2>&1 || die "missing tool: $tool (install the Xcode command-line tools; xz: brew install xz)"
done
APP="$(cd "$APP" 2>/dev/null && pwd -P)" || die "no such directory: --app"
CONTENTS="$APP/Contents"
MAIN="$CONTENTS/MacOS/kicad-cli"
[ -x "$MAIN" ] || die "$APP has no Contents/MacOS/kicad-cli"

plist_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$CONTENTS/Info.plist" 2>/dev/null || true)"
[ "$plist_version" = "$VERSION" ] || die "KiCad.app's Info.plist says version '$plist_version', not $VERSION"
cli_version="$("$MAIN" version 2>/dev/null | head -n 1 || true)"
[ "$cli_version" = "$VERSION" ] || die "kicad-cli says version '$cli_version', not $VERSION"
codesign --verify --strict "$MAIN" 2>/dev/null || die "kicad-cli in $APP does not pass codesign --verify; reinstall KiCad from the official DMG"
upstream_sig="$(codesign -dv "$MAIN" 2>&1 || true)"
case "$upstream_sig" in *"TeamIdentifier=$KICAD_TEAM"*) ;; *) die "kicad-cli in $APP is not signed by KiCad's team ($KICAD_TEAM)" ;; esac
case " $(lipo -archs "$MAIN") " in *" $ARCH "*) ;; *) die "kicad-cli has no $ARCH slice" ;; esac

identities="$(security find-identity -v -p codesigning)"
case "$identities" in *"\"$SIGN_IDENTITY\""*) ;; *) die "the signing identity is not in the keychain (set SIGN_IDENTITY)" ;; esac

NOTARY_AUTH=()
KEYDIR=""
WORK="$(mktemp -d "${TMPDIR:-/tmp}/typmax-kicad-helper.XXXXXX")"
cleanup() { rm -rf "$WORK"; if [ -n "$KEYDIR" ]; then rm -rf "$KEYDIR"; fi; }
trap cleanup EXIT
if [ "$SKIP_NOTARISE" = 0 ]; then
  secret_get() { security find-generic-password -s "${SECRET_SERVICE:-dotfiles}" -a "$1" -w 2>/dev/null; }
  kid="$(secret_get asc_api_key_id || true)"; iss="$(secret_get asc_issuer_id || true)"; p8="$(secret_get asc_api_key_p8_b64 || true)"
  if [ -n "$kid" ] && [ -n "$iss" ] && [ -n "$p8" ]; then
    KEYDIR="$(mktemp -d "${TMPDIR:-/tmp}/typmax-kicad-helper-key.XXXXXX")"; chmod 700 "$KEYDIR"
    printf '%s' "$p8" | base64 -d > "$KEYDIR/AuthKey_$kid.p8"; chmod 600 "$KEYDIR/AuthKey_$kid.p8"
    NOTARY_AUTH=(--key "$KEYDIR/AuthKey_$kid.p8" --key-id "$kid" --issuer "$iss")
  else
    NOTARY_AUTH=(--keychain-profile "$NOTARY_PROFILE")
  fi
  unset p8
  xcrun notarytool history "${NOTARY_AUTH[@]}" >/dev/null 2>&1 \
    || die "Apple refused the notary credentials: store the App Store Connect key as asc_api_key_id, asc_issuer_id and asc_api_key_p8_b64, or make the keychain profile \"$NOTARY_PROFILE\""
fi

NAME="typmax-kicad-helper-$VERSION-$TRIPLE"
STAGE="$WORK/$NAME"
mkdir -p "$STAGE" "$OUT"
OUT="$(cd "$OUT" && pwd -P)"

# ---- 1. the closure -----------------------------------------------------------------------------------------------
# Paths are normalised lexically (a/b/../c -> a/c) so symlinks along the way stay as the bundle states them.
norm() {
  local IFS=/ part
  local -a kept=()
  set -f
  for part in $1; do
    case "$part" in
      ''|.) ;;
      ..) if [ ${#kept[@]} -gt 0 ]; then unset "kept[$((${#kept[@]} - 1))]"; fi ;;
      *) kept+=("$part") ;;
    esac
  done
  set +f
  printf '/%s\n' "${kept[*]+"${kept[*]}"}"
}

rpaths_of() { otool -arch "$ARCH" -l "$1" | awk '/cmd LC_RPATH/ { getline; getline; print $2 }'; }
deps_of() { otool -arch "$ARCH" -L "$1" | tail -n +2 | awk '{ print $1 }'; }

# expand @loader_path / @executable_path in a path stated by `loader`
expand() {
  case "$1" in
    @loader_path/*) printf '%s/%s\n' "$(dirname "$2")" "${1#@loader_path/}" ;;
    @executable_path/*) printf '%s/%s\n' "$CONTENTS/MacOS" "${1#@executable_path/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# the file `ref` names when `loader` loads it; empty for a system library
resolve() {
  local ref="$1" loader="$2" r cand
  case "$ref" in
    /System/*|/usr/lib/*) return 0 ;;
    @rpath/*)
      for r in $(rpaths_of "$loader") $(rpaths_of "$MAIN"); do
        case "$r" in @*) ;; *) continue ;; esac   # build-machine paths: removed from the copy below
        cand="$(norm "$(expand "$r" "$loader")/${ref#@rpath/}")"
        if [ -e "$cand" ]; then printf '%s\n' "$cand"; return 0; fi
      done
      die "$(basename "$loader") needs $ref, which no LC_RPATH of it or of kicad-cli resolves" ;;
    @loader_path/*|@executable_path/*) cand="$(norm "$(expand "$ref" "$loader")")" ;;
    /*) die "$(basename "$loader") links $ref, an absolute path outside the system; this KiCad.app is not self-contained" ;;
    *) die "$(basename "$loader") links $ref, which is neither a system path nor relative to the bundle" ;;
  esac
  [ -e "$cand" ] || die "$(basename "$loader") needs $ref, but $cand does not exist"
  printf '%s\n' "$cand"
}

LIST="$WORK/files"     # every path to copy, relative to Contents, one per line
: > "$LIST"
QUEUE=()
add() {
  local abs="$1" rel
  case "$abs" in "$CONTENTS"/*) ;; *) die "$abs is outside $CONTENTS" ;; esac
  rel="${abs#"$CONTENTS"/}"
  if grep -qxF "$rel" "$LIST"; then return 0; fi
  printf '%s\n' "$rel" >> "$LIST"
  if [ -L "$abs" ]; then
    add "$(norm "$(dirname "$abs")/$(readlink "$abs")")"   # the link's target, inside the bundle too
  else
    QUEUE+=("$abs")
  fi
}

log "walking the load closure of kicad-cli and its plug-ins"
add "$MAIN"
for p in "$CONTENTS/PlugIns/_pcbnew.kiface" "$CONTENTS/PlugIns/_eeschema.kiface"; do
  [ -f "$p" ] || die "KiCad.app has no ${p#"$CONTENTS"/}"
  add "$p"
done
i=0
while [ $i -lt ${#QUEUE[@]} ]; do
  f="${QUEUE[$i]}"; i=$((i + 1))
  case " $(lipo -archs "$f") " in *" $ARCH "*) ;; *) die "${f#"$CONTENTS"/} has no $ARCH slice" ;; esac
  for dep in $(deps_of "$f"); do
    abs="$(resolve "$dep" "$f")"
    if [ -n "$abs" ]; then add "$abs"; fi
  done
done
log "closure: $(wc -l < "$LIST" | tr -d ' ') paths ($(( ${#QUEUE[@]} )) Mach-O files)"

# ---- 2. copy, thin, strip -----------------------------------------------------------------------------------------
log "copying into the bundle layout, thinning to $ARCH and stripping"
while IFS= read -r rel; do
  src="$CONTENTS/$rel"; dst="$STAGE/Contents/$rel"
  mkdir -p "$(dirname "$dst")"
  if [ -L "$src" ]; then
    ln -s "$(readlink "$src")" "$dst"
  elif [ "$(lipo -archs "$src")" = "$ARCH" ]; then
    cp "$src" "$dst"
  else
    lipo "$src" -thin "$ARCH" -output "$dst"
  fi
done < "$LIST"
MACHOS=()
while IFS= read -r rel; do
  if [ -L "$STAGE/Contents/$rel" ]; then continue; fi
  chmod u+w,a+r "$STAGE/Contents/$rel"
  case "$rel" in MacOS/*|*.dylib|*.kiface|*/Python) chmod a+x "$STAGE/Contents/$rel" ;; esac
  # Some of KiCad's libraries keep LC_RPATHs of the machine that built them (/Volumes/KiCadBuilder/..., /opt/homebrew/...).
  # dyld would search those first, so a Mac with Homebrew's cairo or wxWidgets could load them instead of the bundle's
  # own. Only @loader_path/@executable_path rpaths are kept.
  for r in $(rpaths_of "$STAGE/Contents/$rel" | grep -v '^@' || true); do
    install_name_tool -delete_rpath "$r" "$STAGE/Contents/$rel" 2>/dev/null || die "could not remove the rpath $r from $rel"
  done
  strip -x "$STAGE/Contents/$rel" 2>"$WORK/strip.err" || { cat "$WORK/strip.err" >&2; die "strip -x failed on $rel"; }
  MACHOS+=("$STAGE/Contents/$rel")
done < "$LIST"

# ---- 3. sign, inside out ------------------------------------------------------------------------------------------
# Hardened Runtime, a secure timestamp, and no entitlements: test.sh runs every command the editor uses against the
# signed tree, and none needs one (every library is signed by the same team, so library validation passes).
log "signing ${#MACHOS[@]} files with the Developer ID identity (Hardened Runtime, timestamp)"
sign() { codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$@" 2>"$WORK/sign.err" || { cat "$WORK/sign.err" >&2; die "codesign failed on ${1#"$STAGE"/}"; }; }
for f in "${MACHOS[@]}"; do
  [ "$f" = "$STAGE/Contents/MacOS/kicad-cli" ] || sign "$f"
done
sign "$STAGE/Contents/MacOS/kicad-cli"
for f in "${MACHOS[@]}"; do
  codesign --verify --strict "$f" 2>/dev/null || die "codesign --verify failed on ${f#"$STAGE"/}"
  case "$(codesign -dv "$f" 2>&1)" in *"(runtime)"*) ;; *) die "no Hardened Runtime on ${f#"$STAGE"/}" ;; esac
done

# ---- 4. the legal files and the build record ----------------------------------------------------------------------
for f in LICENSE NOTICE README.md; do
  [ -f "$HERE/$f" ] || die "missing $f beside build.sh"
  cp "$HERE/$f" "$STAGE/$f"
done
{
  printf 'kicad_version=%s\n' "$VERSION"
  printf 'kicad_app_team=%s\n' "$KICAD_TEAM"
  printf 'kicad_cli_universal_sha256=%s\n' "$(shasum -a 256 "$MAIN" | awk '{ print $1 }')"
  printf 'arch=%s\n' "$ARCH"
  printf 'files=%s\n' "$(wc -l < "$LIST" | tr -d ' ')"
  printf 'build_commit=%s\n' "$(git -C "$HERE" rev-parse HEAD 2>/dev/null || echo unknown)"
} > "$STAGE/BUILDINFO"
if [ -d "$CONTENTS/Resources/Licenses" ]; then
  mkdir -p "$STAGE/licences"
  cp -R "$CONTENTS/Resources/Licenses/." "$STAGE/licences/"   # KiCad.app's own copies (Python's licence)
fi
sort "$LIST" > "$STAGE/FILES"

# ---- 5. notarise --------------------------------------------------------------------------------------------------
rm -f "$OUT/$NAME.tar.xz" "$OUT/SHA256SUMS" "$OUT/NOT-NOTARISED.txt" "$OUT/notary-log.json"
if [ "$SKIP_NOTARISE" = 0 ]; then
  log "notarising (this waits for Apple)"
  ditto -c -k --keepParent "$STAGE" "$WORK/$NAME.zip"
  result="$(xcrun notarytool submit "$WORK/$NAME.zip" "${NOTARY_AUTH[@]}" --wait --output-format json 2>"$WORK/notary.err")" \
    || { cat "$WORK/notary.err" >&2; die "notarytool could not submit the zip"; }
  printf '%s' "$result" > "$WORK/notary.json"
  id="$(plutil -extract id raw -o - "$WORK/notary.json" 2>/dev/null || true)"
  status="$(plutil -extract status raw -o - "$WORK/notary.json" 2>/dev/null || true)"
  [ -z "$id" ] || xcrun notarytool log "$id" "${NOTARY_AUTH[@]}" "$OUT/notary-log.json" >/dev/null 2>&1 || true
  [ "$status" = Accepted ] || die "Apple did not accept the build (status '$status'); see $OUT/notary-log.json"
  log "Apple accepted the build ($id)"
  printf 'notarised=%s\n' "$id" >> "$STAGE/BUILDINFO"
else
  printf 'TEST BUILD: signed but NOT notarised (--skip-notarise). Do not publish it.\n' > "$OUT/NOT-NOTARISED.txt"
  printf 'notarised=no\n' >> "$STAGE/BUILDINFO"
fi

# ---- 6. archive ---------------------------------------------------------------------------------------------------
log "writing $NAME.tar.xz"
(cd "$WORK" && COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs --uid 0 --gid 0 --uname root --gname wheel -cf - "$NAME") \
  | xz -9e -T0 > "$OUT/$NAME.tar.xz"
(cd "$OUT" && shasum -a 256 "$NAME.tar.xz" > SHA256SUMS)
raw="$(du -sk "$STAGE" | awk '{ printf "%.0f MB", $1 / 1024 }')"
packed="$(du -k "$OUT/$NAME.tar.xz" | awk '{ printf "%.0f MB", $1 / 1024 }')"
log "done: $OUT/$NAME.tar.xz ($packed; $raw unpacked)"
cat "$OUT/SHA256SUMS"
