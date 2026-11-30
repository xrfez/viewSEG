## The versions of viewSEG and of the libraries it is built on, as Help >
## About and agent control give them: read from the packages' nimble files
## at compile time (parseSEG's own `PackageVersion`; processSEG's nimble
## file, found beside one of its modules), with the compiler's version and
## the build's mode. The toolkit's versions (Dear ImGui, SDL, OpenGL) are the
## frontend's to add (`aboutLines`'s `extra`). When the coordinate library is
## compiled in, the lines also name PROJ and acknowledge the EPSG dataset.

import std/[macros, os, strutils]
import parseSEG
import ../authorship
from processSEG/pipeline import Pipeline

export authorship

type
  AboutLine* = tuple[name, version: string]
    ## A part of the program and its version.

proc nimbleVersionIn(dir, name: string): string {.compileTime.} =
  ## The version package `name`'s nimble file gives, found in `dir` or a
  ## folder above it; "unknown" when there is none. The paths are cut and
  ## joined by hand with "/": in a cross-build for Windows this runs on the
  ## build host, where `std/os` would turn them into the target's backslashes
  ## and find nothing.
  var d = dir.replace('\\', '/')
  for _ in 0 ..< 6:
    let path = d & "/" & name & ".nimble"
    if fileExists(path):
      for line in staticRead(path).splitLines:
        let parts = line.split('=', maxsplit = 1)
        if parts.len == 2 and parts[0].strip == "version":
          return parts[1].strip.strip(chars = {'"'})
    let cut = d.rfind('/')
    if cut <= 0:
      break
    d = d[0 ..< cut]
  "unknown"

macro sourceDirOf(sym: typed): string =
  ## The folder of the module that declares `sym`.
  newLit(sym.getImpl.lineInfoObj.filename.parentDir)

const
  ViewSEGVersion* = nimbleVersionIn(currentSourcePath().parentDir, "viewSEG")
    ## viewSEG's version, from viewSEG.nimble
  ParseSEGVersion* = parseSEG.PackageVersion
    ## parseSEG's own `PackageVersion`, from its nimble file
  ProcessSEGVersion* = nimbleVersionIn(sourceDirOf(Pipeline), "processSEG")
    ## processSEG's version, from its nimble file
  BuildMode* = when defined(danger): "danger" elif defined(
      release): "release" else: "debug"
    ## how the program was compiled
  CoordsCompiledIn* = not defined(noCoords) and
    ((defined(linux) and not defined(zigcc)) or (defined(windows) and defined(zigcc)))
    ## Whether this build compiles in the coordinate library. The same condition as
    ## `HaveCoords` in core/coords.nim: `-d:noCoords`, a Linux build made with zig, and a
    ## Windows build not made with zig have none, and then the EPSG acknowledgement is absent.
  ProjAboutVersion* = "9.9.0"
    ## The PROJ release compiled into the coordinate library.
  EpsgAboutVersion* =
    "v13.102, owned by IOGP, used under its Terms of Use (see licences/)"
    ## The EPSG dataset version, and the ownership acknowledgement the terms require.
  EpsgAcknowledgement* =
    "The EPSG Geodetic Parameter Dataset embedded in viewSEG is owned by IOGP " &
    "(International Association of Oil and Gas Producers) and used under its Terms of Use " &
    "(see licences/)."
    ## The acknowledgement shown with the EPSG line when the library is compiled in.

func aboutLines*(extra: openArray[AboutLine] = []): seq[AboutLine] =
  ## viewSEG, the libraries, the coordinate library when this build has it,
  ## `extra` (the frontend's toolkit), the compiler and the build, in that order.
  result = @[("viewSEG", ViewSEGVersion), ("parseSEG", ParseSEGVersion),
    ("processSEG", ProcessSEGVersion)]
  when CoordsCompiledIn:
    result.add ("PROJ", ProjAboutVersion)
    result.add ("EPSG Dataset", EpsgAboutVersion & " " & EpsgAcknowledgement)
  result.add extra
  result.add ("Nim", NimVersion)
  result.add ("Build", BuildMode & ", " & hostOS & " " & hostCPU)

func aboutText*(lines: openArray[AboutLine]): string =
  ## The lines as text, as Copy puts them on the clipboard.
  for l in lines: result.add l.name & '\t' & l.version & '\n'
