# Building, testing and packaging viewSEG

viewSEG is written in Nim. Released builds for Linux and Windows are on the
[releases page](https://github.com/xrfez/viewSEG/releases); this page is for building it
yourself.

## Build and run

Needs Nim 2.4. On a fresh clone, check out the pinned dependencies, build, and open the
synthetic land survey:

```sh
atlas rep atlas.lock
nim nimRelease
bin/viewSEG samples/land/shots.sgy samples/land/land.?
```

Record 1 of 6 opens (96 traces), and `land.s`, `land.r` and `land.x` go on the map.
What to do next is in [user/QUICKSTART.md](user/QUICKSTART.md).

## Building

Requires Nim 2.4.2 or newer; tested with 2.4.4. Dependencies are pinned in `atlas.lock` and checked
out into `deps/`; `nim.cfg` holds their search paths.

```sh
atlas rep atlas.lock    # fresh clone: check out the pinned dependencies
nim test                # compile the suite once, run each test on its own Xvfb display
                        # (a file that fails runs again alone: "flaky" if it then passes)
nim c -r tests/tfoo.nim # one file. Its checks are proc main*(), called only when
                        # the file is the main module. A file that must be its own
                        # program says ## Separate binary: <why> (tests/tester.nim).
                        # tests/tester.nim --separate compiles every file alone.
                        # A file that builds the program, or a large part of it,
                        # while it runs says ## Compiles the program: <why>: its
                        # run gets a compile's limit, four times --timeout.
nim nimRelease          # build bin/viewSEG for this machine
nim winRelease          # cross-build bin/viewSEG.exe for Windows (zig)
```

`waitUntil` and `settle` print the caller's file and line to standard output when a wait
expires. The message appears before the caller's assertion or cleanup runs, including on
Windows.

The test runner starts a job beside others only while `NIM_DEV_MIN_GB` GB (6 by default) of
memory are available, when `/proc/meminfo` supplies a usable reading. The runner reports how
often it waited for memory and the peak number of jobs it started concurrently. The available
memory also sets the aggregate build's default compiler count. A caller-supplied
`--parallelBuild` overrides that count.

`nim asan` builds and runs the tests under AddressSanitizer. LeakSanitizer suppresses
the per-thread UTC and local timezones allocated by `std/times` (`tests/times-lsan.supp`);
other leaks remain errors.

SDL3 is linked statically, so neither binary needs an SDL library at run time. On Linux
its headers and `libSDL3.a` come from `pkg-config sdl3`. For Windows, `nim winRelease` first
cross-builds SDL 3.4.18 with zig (`tools/sdl3-windows.sh`: git, CMake, Ninja; once, into
`~/.cache/viewSEG/`, or `$SDL3_WINDOWS_PREFIX`). What makes the Windows build look and
behave like a Windows program (title bar, icons, tray), and what to check on a Windows
machine: [windows.md](windows.md).

`nim depsCheck` verifies that `atlas.lock`, `nim.cfg` and `deps/` agree
(`tools/deps.nim`). `nim help` lists every task. The test suite also runs optional
checks on private files when a folder `exampleFiles/` exists (its untracked
`names.cfg` maps a neutral key to each file; `tests/privatefiles.example.cfg`
says what each key needs), and skips them otherwise.

`tguiedits` uses a generated land survey when the local land record is absent.
It holds a plot read while the pointer settles over the zoomed view and prints
the last frames' tile, pointer and selection state if it times out.

## Packaging

`nim package` builds both release binaries (x86-64-v3, static SDL3; the Windows one as
`nim winRelease` does) and writes a self-contained folder and an archive for each OS into
`dist/`:

```
dist/viewSEG-<version>-linux-x64/      and  dist/viewSEG-<version>-linux-x64.tar.gz
dist/viewSEG-<version>-windows-x64/    and  dist/viewSEG-<version>-windows-x64.zip
  viewSEG | viewSEG.exe
  viewSEG.pdb   debug symbols for viewSEG.exe (Windows only)
  vendormaps/   vendor header maps (*.nif): parseSEG's and this repository's vendormaps/
  config/       settings; its presence makes the release portable
  assets/       themes, fonts (this repository's assets/)
  logs/         session logs and Windows crash files
  licences/     viewSEG's licence and those of everything linked or bundled (see its README)
  docs/         README.md, QUICKSTART.md (docs/user/), BUILD.txt (commits it was built from)
  grids/        coordinate transformation grid files (see its README; ships the conterminous-US NAD27/NAD83 grid)
```

The version comes from `viewSEG.nimble`. Running it again replaces the folders and
archives. If the Windows PDB is missing, packaging leaves the previous Windows folder
and archive intact. It never reaches the network: the Windows SDL3 build must exist (run
`nim winRelease` once). `nim -d:packageTargets=linux package` (or `windows`) packages one
OS; `nim packageTest` packages, then checks `dist/` and runs the packaged Linux binary
(`tests/package/tpackage.nim`).

**Start-up smoke check.** Before a build goes out, `nim smoke` (`nim smoke new` for
`bin/viewSEG.new`, or `nim smoke <binary>`) starts the built binary, with no file, with
`samples/land/shots.sgy` and with `samples/land/shots.sgd` (`nim samples` writes them), and
checks that `--version` prints the three versions, that the program stays up for a few
seconds and answers on its agent interface (`state` names the file, and a screenshot of the
window is not blank), and that it leaves on Ctrl+C with exit code 0 and no "Internal display
error" or start-up failure in its output or log folder (`tools/smoke.nim`). It runs on a
private Xvfb display with a private home and XDG folders, on a copy of the binary. The
agent socket uses a separate short private directory so long `TMPDIR` paths work. The
socket directory is removed afterwards. If the agent interface fails to answer, the check
reports the socket path, its byte length and any socket start-up error from viewSEG. The
check opens no window on the desktop and touches neither your settings nor a running
viewSEG. It needs Xvfb.

**Portable mode.** While `config/` next to the executable exists and is writable, viewSEG
writes everything (settings, `logs/`, `cache/`) inside its own folder. Without it, or in a
read-only location such as `Program Files`, it uses the per-user directories of the OS.
`viewSEG --paths` prints the directories in use and exits; `viewSEG --coords-check` prints the
coordinate library's versions, the settings and program grid paths, and one known transform
using the folders that exist (exit code 0 when it is right); `viewSEG --version` prints the
version; `viewSEG --help` lists the options. `viewSEG --reset-windows` starts with the
windows as at a first start and the main window on the primary screen, for when they are
arranged so that the menus cannot be reached (Window > Reset the windows, Ctrl+Shift+R, in
a running viewSEG).

When the executable is in a top-level POSIX directory such as `/opt`, the parent grid
path is `/grids`.

