## The survey files that need a coordinate system, kept in one list of the core that the
## Files window's line reads (`waitingForCrs`), through the application state, in a project
## with survey files of latitude and longitude written here that name no datum (a SEG P1 of
## sources, an SPS R file in degrees, so that both stay loaded):
##
## - a file already on the map with no system (loaded while the project had none) is
##   refused by Import survey with a seismic file open, as before, in words of its own, and
##   does not wait: no system can be chosen for a loaded file; a load from the file list,
##   File > Open and a map-only import refuse it the same way;
## - a projected code given to Choose system...'s OK is not stored, and the files keep
##   waiting;
## - no "Cannot load" sentence ends with two periods;
## - in a project with a system (EPSG:32040), a load from the file list of both files and of
##   one that names its datum: that one loads; the two are refused and wait, in the order
##   refused, each once however often it was refused;
## - a file whose headers state a projected system stays refused, does not wait, and that
##   refusal does not offer a choice;
## - Clear survey forgets them, and every choice;
## - File > Open and the Import survey window's map-only import make them wait the same way;
## - Import survey with a seismic file open (samples/land/shots.sgy): one refusal names both,
##   both wait, and the project holds none of the refused import;
## - the agent's `choose crs` stores a system and loads nothing (the file still waits); a
##   load then places the file from it, and it waits no more;
## - a projected system chosen for such a file (EPSG:32040) is refused and forgotten, on a
##   load and on an import with a seismic file open; the file does not wait for it (that
##   refusal is not the want of a system), and loaded again it waits.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## Seen to fail: with the no-datum refusal still saying "choose the file's coordinate
## system before loading it", the load did not name Choose system.... With the
## projected-header refusal still ending "choose its datum", that sentence offered a
## choice. With the import refusal omitting "Import the survey again", the open-file
## import did not say to import again. With an on-map file using the button sentence,
## that refusal named Choose system.... Before a load looked at the map, an on-map file
## waited. Before the lookup asked for a geographic system, EPSG:32040 was stored and both
## files left the list. With a period added to the refusal, the log line ended with two.
## Without the format pre-check, the relation original was opened only for its records.

import std/[algorithm, importutils, os, strutils]
from std/sequtils import keepItIf
import parseSEG
import viewSEG/core/[coords, crsdef, jobs, state]
import utils/[faultyfs, fixtures, steps, waiting]

proc said(st: AppState; part: string): int =
  for e in st.log:
    if part in e.text: inc result

proc story(st: AppState): string =
  for e in st.log: result.add "\n  " & e.text

proc layerOf(st: AppState; path: string): int = st.survey.findFile(path)

proc idle(st: var AppState): bool = st.settle(st.jobs.active.len == 0)

proc shots(st: AppState): SessionId = st.sessions[0].id

const Held = "the lane held"

proc holdLane(st: var AppState) =
  ## A job of the interactive lane held at its phase: the jobs queued behind it wait.
  holdStep(Held)
  discard st.jobs.submit(JobSpec(title: "Hold the lane", lane: jlInteractive),
    proc (ctx: JobContext) {.gcsafe.} = ctx.setPhase Held)
  doAssert st.settle(inStep(Held).len == 1), "the lane was not held"

proc surveyWorkRuns(st: var AppState; runs: bool) =
  ## Survey work that runs (a survey database job the state waits for, that never ends), or
  ## none.
  privateAccess(AppState)
  const Running = JobId(1_000_000_000)
  if runs: st.survey.surveyDbJobs.add Running
  else: st.survey.surveyDbJobs.keepItIf(it != Running)

proc clear(st: var AppState; named: string) =
  ## Clear survey, with a survey in effect (`named` loaded): with none it is ignored.
  st.apply Command(kind: ckLoadSurvey, paths: @[named])
  doAssert st.settle(st.layerOf(named) >= 0 and st.jobs.active.len == 0), st.story
  st.apply Command(kind: ckClearSurvey)
  doAssert st.idle(), st.story

when HaveCoords:
  type Angles = tuple[lon, lat: float]

  proc writeAngles(path: string; header: seq[string]; points: openArray[Angles]) =
    ## A SEG P1 file of latitude and longitude only (no grid coordinates), line "1".
    var lf = PLogicalFile(format: pfP1, header: header)
    for i, a in points:
      var r = initP1Record()
      (r.lineName, r.pointName, r.point) = ("1", $(i + 1), float(i + 1))
      (r.longitude, r.latitude) = a
      lf.records.add r
    let log = writeP1(P1File(files: @[lf]), path)
    doAssert log.len == 0, $log

  proc writeDegrees(path: string) =
    ## An SPS R file whose headers give its coordinates in degrees and name no datum.
    var text = "H00 SPS format version num.     SPS 2.1;\n" &
      "H20 Description of grid units   degrees;\n"
    for i, a in [(-99.0, 28.0), (-96.0, 28.5)]:
      let station = "R   1001.00" & align(formatFloat(float(101 + i), ffDecimal, 2), 10) &
        "  1G1"
      text.add alignLeft(station, 46) & align(formatFloat(a[0], ffDecimal, 1), 9) &
        align(formatFloat(a[1], ffDecimal, 1), 10) & " 820.0\n"
    writeFile(path, text)

  proc placedFrom(st: AppState; path, code: string): bool =
    let i = st.layerOf(path)
    i >= 0 and st.survey.layers[i].placed.source.id == code and
      not st.survey.layers[i].placed.sourceFromHeader and
      st.survey.layers[i].placed.target.id == "EPSG:32040"

  proc main*() =
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      let a = field / "a.p1"
      let b = field / "b.r"
      let named = field / "named.p1"
      writeAngles(a, @["H SEG P1 test"], [(-99.0, 28.0), (-96.0, 28.5)])
      writeDegrees(b)
      writeAngles(named, @["H SEG P1 test", alignLeft("H1500", 32) & "NAD27"],
        [(-98.0, 28.0)])
      let sgy = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shots.sgy"
      var st = initAppState()
      st.rememberFilesIn(fx.dir / "config")
      installSteps()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "job", dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story

      block onTheMapDoesNotWait:
        st.apply Command(kind: ckLoadSurvey, paths: @[a])
        doAssert st.settle(st.layerOf(a) >= 0 and st.jobs.active.len == 0), st.story
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32040")
        doAssert st.settle(st.mapCrs.isSome), st.story
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
        doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0), st.story
        st.apply Command(kind: ckJoin, joinFile: st.shots, joinFiles: @[JoinFile(path: a,
          kind: jkP1)], joinUnits: JoinUnits(surveyFromHeaders: true, fileFromHeaders: true))
        doAssert st.idle(), st.story
        doAssert st.joinReport.outcome == joFailed, st.story
        doAssert st.said("a.p1 gives latitude and longitude, and its headers name no datum") ==
          1, st.story
        var onMap = ""
        for e in st.log:
          if "a.p1 gives latitude and longitude, and its headers name no datum" in e.text:
            onMap = e.text
        doAssert "Choose system" notin onMap and "already on the map" in onMap, onMap
        doAssert st.waitingForCrs.len == 0, "an on-map file waits: " & $st.waitingForCrs
        st.clear(named)
        doAssert st.layerOf(a) < 0, st.story
        st.apply Command(kind: ckClose, file: st.shots)
        doAssert st.settle(st.sessions.len == 0 and st.jobs.active.len == 0), st.story
        st.clear(named) # again from the map with no system: a load of it is refused too
        st.apply Command(kind: ckProjectCrs, crsCode: "")
        doAssert st.settle(st.mapCrs.isNone), st.story
        st.apply Command(kind: ckLoadSurvey, paths: @[a])
        doAssert st.settle(st.layerOf(a) >= 0 and st.jobs.active.len == 0), st.story
        st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:32040")
        doAssert st.settle(st.mapCrs.isSome), st.story
        for cmd in [Command(kind: ckLoadSurvey, paths: @[a]), Command(kind: ckOpen, paths: @[a]),
            Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[JoinFile(path: a,
            kind: jkP1)])]:
          let before = st.said("until the survey is cleared")
          st.apply cmd
          doAssert st.idle(), st.story
          doAssert st.waitingForCrs.len == 0, $cmd.kind & ": an on-map file waits" & st.story
          doAssert st.said("until the survey is cleared") == before + 1,
            $cmd.kind & " does not refuse it as the import does: " & st.story
        st.clear(named)

      block mapLoadWaits:
        st.apply Command(kind: ckLoadSurvey, paths: @[b, a, named])
        doAssert st.idle(), st.story
        doAssert st.layerOf(named) >= 0, "the file that names its datum loads: " & st.story
        doAssert st.layerOf(a) < 0 and st.layerOf(b) < 0, st.story
        doAssert st.waitingForCrs.sorted == @[a, b], "refused files wait: " & $st.waitingForCrs
        st.apply Command(kind: ckLoadSurvey, paths: @[a])
        doAssert st.idle(), st.story
        doAssert st.waitingForCrs.sorted == @[a, b], "each waits once: " & $st.waitingForCrs
        doAssert st.said("use Choose system... in the Files window") > 0, st.story

      block projectedCodeIsNotStored:
        st.chooseWaitingCrs("EPSG:32040")
        doAssert st.idle(), st.story
        var chosen = CrsDef()
        doAssert not st.crsChoices.chosenFor(a, chosen) and
          not st.crsChoices.chosenFor(b, chosen), "a projected code is stored"
        doAssert st.waitingForCrs.sorted == @[a, b], "they keep waiting: " &
          $st.waitingForCrs & st.story
        doAssert st.said("\"EPSG:32040\" was not chosen: it is not a geographic one") == 1,
          st.story

      block clearForgets:
        st.clear(named)
        doAssert st.waitingForCrs.len == 0, "Clear survey forgets them: " & $st.waitingForCrs

      block otherPaths:
        st.apply Command(kind: ckOpen, paths: @[a])
        doAssert st.idle(), st.story
        doAssert st.waitingForCrs == @[a], "File > Open: " & $st.waitingForCrs & st.story
        st.clear(named)
        st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
          JoinFile(path: a, kind: jkP1), JoinFile(path: b, kind: jkSps)])
        doAssert st.idle(), st.story
        doAssert st.waitingForCrs.sorted == @[a, b], "map-only import: " & $st.waitingForCrs &
          st.story

      block agentChoiceThenLoad:
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: a, code: "EPSG:4267",
          byHand: true))
        doAssert st.idle(), st.story
        doAssert st.layerOf(a) < 0 and a in st.waitingForCrs,
          "choose crs loads nothing: " & $st.waitingForCrs & st.story
        st.apply Command(kind: ckLoadSurvey, paths: @[a])
        doAssert st.settle(st.placedFrom(a, "EPSG:4267") and st.jobs.active.len == 0), st.story
        doAssert st.waitingForCrs == @[b], "a loaded file waits no more: " & $st.waitingForCrs
        st.clear(named)

      block projectedChoiceIsForgotten:
        st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: a, code: "EPSG:32040",
          byHand: true))
        doAssert st.idle(), st.story
        st.apply Command(kind: ckLoadSurvey, paths: @[a])
        doAssert st.idle(), st.story
        doAssert st.layerOf(a) < 0 and st.said("is not a geographic one: choose") == 1, st.story
        var chosen = CrsDef()
        doAssert not st.crsChoices.chosenFor(a, chosen), "a refused projected choice is kept"
        doAssert st.waitingForCrs.len == 0, "waits for a refused choice: " & $st.waitingForCrs
        st.apply Command(kind: ckLoadSurvey, paths: @[a])
        doAssert st.idle() and st.waitingForCrs == @[a], "loaded again it waits: " &
          $st.waitingForCrs & st.story
        st.clear(named)

      block importWithFileOpen:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: sgy)
        doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0), st.story
        let files = @[JoinFile(path: a, kind: jkP1), JoinFile(path: b, kind: jkSps)]
        template importBoth: untyped = Command(kind: ckJoin, joinFile: st.shots,
          joinFiles: files, joinUnits: JoinUnits(surveyFromHeaders: true, fileFromHeaders: true))
        # Include a relation file after the two originals that need a datum.
        let x = field / "c.x"
        copyFile(sgy.parentDir / "land.x", x)
        var withX = importBoth
        withX.joinFiles.add JoinFile(path: x, kind: jkSps)
        faultyfs.install()
        resetCounts()
        st.apply withX
        doAssert st.idle(), st.story
        setFsHook(nil)
        setIoHook(nil)
        doAssert st.joinReport.outcome == joFailed, st.story
        doAssert calls(foOpen, x) == 2, "c.x was opened " & $calls(foOpen, x) &
          " times, expected one format check and one read"
        doAssert not st.project.surveyHeld, "the refused import left a held survey"
        doAssert st.said("a.p1 and b.r give latitude and longitude, and their headers " &
          "name no datum") > 0, "one refusal names both: " & st.story
        doAssert st.said("Import the survey again to match them") > 0,
          "the refusal does not say to import again: " & st.story
        doAssert st.waitingForCrs == @[a, b], "both wait: " & $st.waitingForCrs & st.story

        block projectedJoinIsForgotten:
          for path in [a, b]:
            st.apply Command(kind: ckChooseCrs, crsChoice: CrsChoice(path: path,
              code: "EPSG:32040", byHand: true))
          doAssert st.idle(), st.story
          st.apply importBoth
          doAssert st.idle(), st.story
          doAssert st.joinReport.outcome == joFailed and st.joinedOf(st.shots) < 0, st.story
          doAssert st.said("is not a geographic one") > 1, st.story
          var chosen = CrsDef()
          doAssert not st.crsChoices.chosenFor(a, chosen) and
            not st.crsChoices.chosenFor(b, chosen), "a refused projected choice is kept"
          st.apply importBoth
          doAssert st.idle() and st.waitingForCrs == @[a, b], $st.waitingForCrs & st.story

        block clearWhileChoosing:
          # Clear survey while the one system is looked up: its answer chooses nothing
          st.apply Command(kind: ckLoadSurvey, paths: @[named])
          doAssert st.settle(st.layerOf(named) >= 0 and st.jobs.active.len == 0), st.story
          st.holdLane()
          st.chooseWaitingCrs("EPSG:4267")
          st.apply Command(kind: ckClearSurvey)
          releaseStep(Held)
          doAssert st.idle(), st.story
          doAssert st.layerOf(a) < 0 and st.layerOf(b) < 0, "loaded after Clear survey: " &
            st.story
          var chosen = CrsDef()
          doAssert not st.crsChoices.chosenFor(a, chosen), "chosen after Clear survey"
          st.apply importBoth
          doAssert st.idle() and st.waitingForCrs == @[a, b], $st.waitingForCrs & st.story

        block chooseForAll:
          # Choose system...'s OK: refused as a load is while survey work runs (they wait)
          st.surveyWorkRuns(true)
          st.chooseWaitingCrs("EPSG:4267")
          doAssert st.idle(), st.story
          st.surveyWorkRuns(false)
          doAssert st.layerOf(a) < 0 and st.layerOf(b) < 0, "loaded while survey work ran"
          doAssert st.said("Survey work is running") > 0, st.story
          doAssert st.waitingForCrs == @[a, b], $st.waitingForCrs
          # one system for every waiting file: both load; one being loaded is off the line
          faultyfs.install()
          fault(a, fkHang, {foRead, foMapped})
          st.chooseWaitingCrs("EPSG:4267")
          doAssert st.settle(st.surveyLoading(a) and st.placedFrom(b, "EPSG:4267")), st.story
          doAssert st.waitingForCrs.len == 0, "a file being loaded is named: " & $st.waitingForCrs
          release(a)
          releaseAll()
          setFsHook(nil)
          setIoHook(nil)
          doAssert st.settle(st.placedFrom(a, "EPSG:4267") and st.jobs.active.len == 0), st.story
          doAssert st.waitingForCrs.len == 0, $st.waitingForCrs
          doAssert st.joinedOf(st.shots) < 0, "the import ran by itself"
          # the user imports again: the files have their system
          st.apply importBoth
          doAssert st.settle(st.joinedOf(st.shots) >= 0 and st.jobs.active.len == 0), st.story
          doAssert st.joinReport.outcome == joJoined, st.story
          doAssert st.placedFrom(a, "EPSG:4267") and st.placedFrom(b, "EPSG:4267"), st.story

      block headerProjectedStaysRefused:
        let projected = field / "projected.p1"
        writeAngles(projected, @[
          "HC,1,0,0,Reference Systems Summary,1,1,4,0",
          "HC,1,4,0,CRS Number/EPSG Code/Type/Name,1,32040,1,projected," &
            "NAD27 / Texas South Central"], [(-99.0, 28.0)])
        st.apply Command(kind: ckLoadSurvey, paths: @[projected])
        doAssert st.idle(), st.story
        doAssert st.layerOf(projected) < 0, "a projected-header file loaded: " & st.story
        doAssert projected notin st.waitingForCrs, "a projected-header file waits"
        var refused = ""
        for e in st.log:
          if "projected.p1" in e.text and "is not a geographic one" in e.text:
            refused = e.text
        doAssert refused.len > 0, st.story
        doAssert "the system its headers state" in refused and "choose" notin refused, refused
      for e in st.log:
        if e.text.startsWith("Cannot load"): doAssert not e.text.endsWith(".."), e.text
      st.shutdown()
      setJobHook(nil)
else:
  proc main*() = discard

when isMainModule: main()
