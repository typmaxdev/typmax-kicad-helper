# typmax-kicad-helper

A trimmed, signed and notarised copy of **KiCad 10.0.5's `kicad-cli`** for macOS on Apple silicon (arm64). The
[Typmax](https://github.com/typmaxdev) editor runs it for fabrication exports (Gerber, drill, positions, IPC-D-356,
STEP, ODB++, IPC-2581, PDF, SVG, GLB), zone refills through DRC, schematic plots and footprint upgrades, so users
need not install the whole of KiCad (about 4.8 GB) to get them.

It is KiCad's own program, unchanged in behaviour: the release holds `kicad-cli`, the `_pcbnew.kiface` and
`_eeschema.kiface` plug-ins it loads at run time, and every library they load, in KiCad.app's bundle layout. It holds
no symbol, footprint or 3D model libraries.

| | |
|---|---|
| KiCad | 10.0.5 (commit `18fb9289ff0efdca53c0352ed81a0973f0a6b58c`) |
| Platform | macOS 11 or later, arm64 |
| Size | about 46 MB as `.tar.xz`, about 209 MB unpacked |
| Licence | GPL-3.0-or-later (KiCad's); bundled libraries in [NOTICE](NOTICE) |

## Using it

```sh
tar -xf typmax-kicad-helper-10.0.5-aarch64-apple-darwin.tar.xz
typmax-kicad-helper-10.0.5-aarch64-apple-darwin/Contents/MacOS/kicad-cli version    # 10.0.5
```

Keep the `Contents` tree together: `kicad-cli` finds its libraries through `@executable_path/../Frameworks` and its
plug-ins in `../PlugIns`.

Things to know:

- **The first run can be slow.** In an earlier trial, the first run of a freshly signed copy took about two minutes
  while macOS checked its signatures; with this release, a first run (quarantined or not) took 1 to 2 seconds on
  the build Mac. Run `kicad-cli version` once in the background after unpacking, with a generous timeout.
- **No libraries.** Without KiCad's footprint libraries, `pcb drc` reports `lib_footprint_issues`. That is expected.
  `pcb export glb --subst-models` needs the 3D models from somewhere else: pass their folder with
  `-D KICAD10_3DMODEL_DIR=<dir>`.
- Only the commands below are tested. Others that need KiCad's Python, the symbol or footprint libraries, or the
  `_cvpcb.kiface` plug-in (`sch erc`, for one) are not supported.

## Tested commands

`test.sh` runs each of these on the board, schematic and footprint in `test/fixtures` (siderakb's
[pmw3360-pcb](https://github.com/siderakb/pmw3360-pcb), CERN-OHL-P-2.0; see
[test/fixtures/ATTRIBUTION.md](test/fixtures/ATTRIBUTION.md)), from a fresh temporary directory with an
empty `HOME`, and checks that each one exits 0 and writes its output:

- `version`, `pcb export --help`
- `pcb export gerbers --layers … --disable-aperture-macros --exclude-refdes --exclude-value [--no-x2]`
- `pcb export drill --format excellon --excellon-units mm --excellon-zeros-format decimal --drill-origin absolute --excellon-oval-format alternate`
- `pcb export pos --format csv --units mm --side both [--exclude-dnp]`
- `pcb export ipcd356`, `pcb export step`
- `pcb export odb --compression zip --units mm`, `pcb export ipc2581 --version C --units mm`
- `pcb export pdf` (multi-page drawing; front and back assembly), `pcb export svg --mode-multi`
- `pcb drc --refill-zones --save-board`
- `pcb export glb --no-board-body --subst-models --user-origin 0x0mm --force -D KICAD10_3DMODEL_DIR=…`
- `sch export pdf … --pages 1`, `sch export svg`
- `fp upgrade --force`

It then runs a copy of the tree with `DYLD_PRINT_LIBRARIES=1` and checks that every library loaded is a macOS system
library or a file inside the tree. That copy is re-signed ad hoc without the Hardened Runtime, because the Hardened
Runtime makes dyld ignore `DYLD_*` variables; its load commands are the same as the release's.

```sh
./test.sh dist/typmax-kicad-helper-10.0.5-aarch64-apple-darwin.tar.xz
```

## How it is built

`build.sh` makes the release from an installed KiCad.app:

```sh
./build.sh --app /Applications/KiCad/KiCad.app --version 10.0.5
```

1. It refuses any KiCad.app whose `Info.plist` or `kicad-cli version` is not `--version`, or whose `kicad-cli` is not
   signed by KiCad Services Corporation (team `9FQDHNY6U2`). The release was built from the official
   `kicad-unified-universal-10.0.5.dmg`, SHA-256
   `9399e18609c6b94e708b375bb88455b94c55653ec427b81023d71ae42217d681`.
2. It walks the `otool -L` closure of `kicad-cli`, `_pcbnew.kiface` and `_eeschema.kiface`, resolving `@rpath`,
   `@loader_path` and `@executable_path`, and copies it in the same bundle layout.
3. It thins each file to arm64, deletes the `LC_RPATH`s that name KiCad's build machine, and runs `strip -x`.
4. It signs every file with a Developer ID certificate (Enraio, team `A3P62H3ZAR`), the Hardened Runtime and a secure
   timestamp, `kicad-cli` last. No entitlements are needed.
5. It notarises a zip of the tree with `xcrun notarytool submit --wait`. A tree of command-line files has no bundle
   to staple a ticket to, so the ticket is not stapled: Gatekeeper fetches it from Apple on first run.
6. It writes `typmax-kicad-helper-10.0.5-aarch64-apple-darwin.tar.xz` and `SHA256SUMS`.

Signing and notarisation credentials come from the macOS keychain (see the header of `build.sh`); none are in this
repository. `--skip-notarise` makes a test build that must not be published.

## Verifying a download

```sh
shasum -a 256 -c SHA256SUMS
tar -xf typmax-kicad-helper-10.0.5-aarch64-apple-darwin.tar.xz
cd typmax-kicad-helper-10.0.5-aarch64-apple-darwin
codesign --verify --strict --verbose=2 Contents/MacOS/kicad-cli
codesign -dv Contents/MacOS/kicad-cli 2>&1 | grep -E 'Authority=Developer ID|TeamIdentifier|runtime'
spctl -a -vv -t open --context context:primary-signature Contents/MacOS/kicad-cli
                                                   # accepted, source=Notarized Developer ID
```

`TeamIdentifier` must be `A3P62H3ZAR`. (`spctl -t exec` rejects every bare command-line file as "not an app",
so check the primary signature as above.) `BUILDINFO` in the archive records the KiCad version, the SHA-256 of the
universal `kicad-cli` it was cut from, and the notarisation submission ID; `FILES` lists every file taken from
KiCad.app.

## Source code

KiCad and several bundled libraries are under the GPL or LGPL. Each release carries, as assets, the source tarballs
for the versions in it:

| Source | Licence |
|---|---|
| `kicad-10.0.5.tar.gz` (GitLab archive of tag 10.0.5) | GPL-3.0-or-later |
| `wxWidgets-3.2.8.tar.bz2` | wxWindows Library Licence |
| `occt-7.9.3.tar.gz` (Open CASCADE Technology, tag V7_9_3) | LGPL-2.1 with exception |
| `ngspice-45.2.tar.gz` | BSD-3-Clause |
| `glib-2.88.0.tar.xz` | LGPL-2.1-or-later |
| `cairo-1.18.4.tar.xz` | LGPL-2.1 or MPL-1.1 |
| `gettext-1.0.tar.xz` (libintl) | LGPL-2.1-or-later |
| `unixODBC-2.3.14.tar.gz` | LGPL-2.1-or-later |
| `libgit2-1.9.2.tar.gz` | GPL-2.0 with linking exception |

`SOURCES.sha256` in the release lists their SHA-256 sums. Two LGPL libraries are not attached because their release
version could not be read from the files KiCad ships: Graphite2 (<https://github.com/silnrsi/graphite/releases>) and
GNU libtool's libltdl (<https://ftp.gnu.org/gnu/libtool/>). See [NOTICE](NOTICE). KiCad's macOS build scripts are
at <https://gitlab.com/kicad/packaging/kicad-mac-builder>.

This repository's own files are under GPL-3.0-or-later. KiCad is a trademark of the KiCad project; this package is
not made or endorsed by it.
