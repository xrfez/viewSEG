## A seismic file whose headers state another coordinate system than the project's is warned
## about once per file: its name, the system it states, the project's, and that its
## coordinates are used as they are. No warning when the systems are the same (compared as
## codes), when the file states none, or when the project has none; a file closed and opened
## again is not warned about twice; another file stating another system has its own warning.
## The warning is decided on the window's thread from what the open job read: no file call.
##
## Seen to fail: with `warnStatedCrs` not called, "no warning for the file stating another
## system"; with the once-per-file set not filled, "the same file was warned about twice";
## with the codes not compared (always warning), "a file in the project's own system was
## warned about".
## Seen to fail: a deliberate `fs.fileExists` in the last CRS scenario failed the
## UI-thread call assertion after shutdown.
##
## Quick; headless; needs the coordinate library.

import std/[os, sequtils, strutils]
import parseSEG
import viewSEG/core/[coords, state]
import utils/[faultyfs, fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc warnings(st: AppState; name: string): int =
  ## How many warnings in the log name the file.
  for e in st.log:
    if e.severity == sevWarning and name & "'s headers state" in e.text: inc result

proc opened(st: AppState; name: string): int =
  ## How many times the log says the file was opened.
  for e in st.log:
    if "Opened " & name & ":" in e.text: inc result

proc stated(codes: string): string =
  ## Location Data stanzas that give systems by their codes (blank-separated), the first
  ## under the header the writer adds.
  for i, code in codes.splitWhitespace.toSeq:
    if i > 0: result.add "((SEG: Location Data EPSG Reference ver 3.0))\n"
    result.add "  Location Data Stanza ID =          " & $(i + 1) &
      "\n  CRS code =                         " & code &
      "\n  CRS name =                         a system\n  Dataset version =                  6.13\n"

proc writeFile(path, crs: string) =
  ## A small SEG-Y whose extended header states the system `crs` (a code); none when "".
  var w = openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
  if crs.len > 0:
    w.addTextStanza("SEG", "Location Data EPSG Reference ver 3.0", stated(crs))
  var buf = newSeq[float32](8)
  for ch in 1 .. 3:
    var k = initTraceKeys()
    k.record = 1
    k.channel = float64(ch)
    (k.t0Ms, k.intervalUs, k.status) = (0.0, 2000.0, tsLive)
    w.writeTrace(k, buf)
  let log = w.close()
  doAssert log.len == 0, $log

proc main*() =
  install()
  when HaveCoords:
    withFixtures fx:
      let config = fx.dir / "config"
      let (a, b, same, none) = (fx.dir / "a.sgy", fx.dir / "b.sgy", fx.dir / "same.sgy",
        fx.dir / "none.sgy")
      writeFile(a, "32614")
      writeFile(b, "26914")
      writeFile(same, "2278")
      writeFile(none, "")
      let (two, twoRev) = (fx.dir / "two.sgy", fx.dir / "tworev.sgy")
      writeFile(two, "4326 32614")
      writeFile(twoRev, "32614 4326")
      proc open(st: var AppState; path: string) =
        let name = path.extractFilename
        let before = st.opened(name)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.opened(name) > before), "the file did not open: " & path

      block no_project_system:
        var st = start(config)
        st.open(a)
        doAssert st.warnings("a.sgy") == 0, "a warning with no system in the project"
        discard st.shutdown()

      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job")
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
      doAssert st.settle(st.mapCrs.isSome and st.mapCrs.get.code == "EPSG:2278")
      st.open(none)
      doAssert st.warnings("none.sgy") == 0, "a file stating none was warned about"
      st.open(same)
      doAssert st.warnings("same.sgy") == 0, "a file in the project's own system was warned about"
      st.open(a)
      doAssert st.warnings("a.sgy") == 1, "no warning for the file stating another system"
      var text = ""
      for e in st.log:
        if "a.sgy's headers state" in e.text: text = e.text
      doAssert "EPSG:32614" in text and "EPSG:2278" in text and "not transformed" in text, text
      st.apply Command(kind: ckClose, file: st.sessions[^1].id)
      st.open(a)
      doAssert st.warnings("a.sgy") == 1, "the same file was warned about twice"
      st.open(b)
      doAssert st.warnings("b.sgy") == 1, "the second file has no warning of its own"
      doAssert st.warnings("a.sgy") == 1
      st.open(two)
      st.open(twoRev)
      doAssert st.warnings("two.sgy") == 1, "a file not stating the project's system"
      doAssert st.warnings("tworev.sgy") == 1
      discard st.shutdown()

      block any_stated_system_is_the_projects:
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job32614")
        doAssert st.settle(st.inProject and st.projectOpening.len == 0)
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32614")
        doAssert st.settle(st.mapCrs.isSome and st.mapCrs.get.code == "EPSG:32614")
        st.open(two)
        st.open(twoRev)
        st.open(a)
        doAssert st.warnings("two.sgy") == 0, "warned though a later stanza is the project's"
        doAssert st.warnings("tworev.sgy") == 0
        doAssert st.warnings("a.sgy") == 0, "a single stanza in the project's system warned"
        st.open(b)
        doAssert st.warnings("b.sgy") == 1
        discard st.shutdown()
      doAssert uiCalls().len == 0, "the window's thread called the file system: " & $uiCalls()
  echo "tcrswarn: ok"

when isMainModule: main()
