## The Edits tab reads the file and project edits of the chosen trace.
## Returning an empty list from editsOn fails "expected four edit rows and the pick note".
## Omitting the edits read from the Headers response fails "the agent's edit rows are missing".
## Naming Edit > Undo for a file auxiliary mark fails
## "the file auxiliary mark must name In this file".
## Leaving out the overlay line fails "expected four edit rows and the pick note".
## Leaving out the exclusive-work line fails "exclusive work left no note of the held rows".

import std/[assertions, json, math, options, os, sequtils, strutils]
import viewSEG/core/[processing, settingsnif, state, tracerules]
import viewSEG/remote/[schema, tools]
import utils/[fixtures, waiting]

proc main*() =
  withFixtures fx:
    var st = initAppState(indexCache = fx.dir / "cache")
    defer: st.shutdown()
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.stationsSegd())
    doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
    let trace = st.sessions[0].base + 1
    let keys = st.keysInMemory(trace).get()
    st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[trace], edit: teKilled, on: true)
    st.apply Command(kind: ckTimeShift, panel: MainPanel, edited: @[trace], on: true, ms: 8)
    st.apply Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
      ruleIndex: int(keys.rcvIndex), ruleComponent: int(keys.component), ruleKind: rkReversed,
      ruleAlways: true, ruleOn: true)
    st.apply Command(kind: ckStationMove, moveLine: keys.rcvLine, movePoint: keys.rcvPoint,
      moveIndex: int(keys.rcvIndex), moveX: 20, moveY: 30)
    doAssert st.settle(st.jobs.active.len == 0)
    let lines = st.editsOn(trace)
    doAssert lines.len == 5, "expected four edit rows and the pick note, got " & $lines
    doAssert lines.anyIt(it.what == "Killed" and "Remove kill" in it.undo)
    doAssert lines.anyIt(it.what == "Shifted +8 ms" and "Remove the time shift" in it.undo)
    doAssert lines.anyIt(it.what == "Polarity reversed" and it.source == "Project rule" and
      it.since == "All records" and "Trace rules" in it.undo)
    doAssert lines.anyIt(it.what.startsWith("Receiver moved") and "Station moves" in it.undo)
    doAssert lines.anyIt(it.what ==
      "Pick marks: turn on the first-break overlay to list them"),
      "pick marks must say to turn the overlay on"

    block agentRead:
      st.apply Command(kind: ckSelect, traces: @[trace], mode: smReplace)
      let response = parseJson(st.stateReport(Frontend(), """{"parts":["headers"]}"""))
      let headers = parseJson(response["content"][0]["text"].getStr)["headers"]
      let remote = headers["trace"]{"edits"}
      doAssert remote != nil and remote.len == 1, "the agent's edit rows are missing"
      doAssert remote[0]["trace"].getInt == trace
      doAssert remote[0]["lines"] == toJson(lines), "the agent and tab read different edit rows"
      doAssert headers["options"].anyIt(it["id"].getStr == "headers.trace.edits")

    block openedTraceOnly:
      doAssert st.editsOn(-1).len == 0, "an unknown trace has edit rows"
      let neighbour = st.editsOn(trace + 1)
      doAssert neighbour.len == 1 and neighbour[0].what ==
        "Pick marks: turn on the first-break overlay to list them",
        "a neighbouring trace has edit rows: " & $neighbour

    block busyTrace:
      let path = st.sessions[0].path
      doAssert st.jobs.hold(path)
      let job = st.jobs.submit(JobSpec(title: "Change the index", exclusive: @[path],
        cancellable: true), proc (ctx: JobContext) {.gcsafe.} = discard)
      let whileBusy = st.editsOn(trace)
      doAssert st.jobs.cancel(job)
      discard st.jobs.release(path)
      doAssert st.settle(st.jobs.info(job).get.state == jsCancelled)
      doAssert whileBusy.countIt(it.source.len > 0) == 2,
        "exclusive work left index-dependent edit rows"
      doAssert whileBusy.anyIt(it.what == "Rules, station moves and auxiliary marks are " &
        "listed once Change the index finishes"),
        "exclusive work left no note of the held rows"

    block moreEdits:
      st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
      st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[trace], edit: teExcluded, on: true)
      let filter = Processing(band: pbBandPass, f1: 8, f2: 10, f3: 40, f4: 48)
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[trace], on: true,
        processing: filter, filterPlace: fpAfter)
      for kind in [rkKilled, rkExcluded, rkFilter]:
        st.apply Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
          ruleIndex: int(keys.rcvIndex), ruleComponent: int(keys.component), ruleKind: kind,
          ruleAlways: true, ruleOn: true, ruleProcessing: filter)
      doAssert st.settle(st.jobs.active.len == 0)
      let lookups = ruleLookups
      let all = st.editsOn(trace)
      doAssert ruleLookups == lookups, "the shown trace's cached rule mark was skipped"
      doAssert all.countIt(it.source == "Project rule") == 4, "a project rule is missing"
      doAssert all.countIt(it.what == "Killed") == 2, "the file kill and rule kill must both show"
      doAssert all.anyIt(it.what == "Polarity reversed for all traces")
      doAssert all.anyIt(it.what.startsWith("Own filter (") and it.source == "File edit")
      doAssert all.anyIt(it.source == "File edit" and it.what == "Excluded from the plot's filters")
      let other = st.sessions[0].base + 2
      let otherKeys = st.keysInMemory(other).get()
      doAssert otherKeys.time > 0 and otherKeys.time < Inf, "the dated trace has no time"
      st.apply Command(kind: ckStationMove, moveLine: otherKeys.rcvLine,
        movePoint: otherKeys.rcvPoint, moveIndex: int(otherKeys.rcvIndex), moveX: 21, moveY: 31,
        moveHasElev: true, moveElev: 12.5, moveHasFrom: true, moveFrom: otherKeys.time - 1)
      st.apply Command(kind: ckTraceRule, ruleLine: otherKeys.rcvLine,
        rulePoint: otherKeys.rcvPoint, ruleIndex: int(otherKeys.rcvIndex),
        ruleComponent: int(otherKeys.component), ruleKind: rkKilled, ruleAlways: false,
        ruleOn: true, ruleFrom: otherKeys.time - 1)
      doAssert st.settle(st.jobs.active.len == 0)
      let dated = st.editsOn(other)
      doAssert dated.anyIt(it.source.startsWith("Station move") and "elevation 12.5" in it.what and
        it.since.startsWith("From ") and it.since.endsWith(" on")),
        "a dated station move with elevation is missing: " & $dated
      doAssert dated.anyIt(it.source == "Project rule" and it.what == "Killed" and
        it.since.startsWith("From ")), "a dated rule is missing: " & $dated

    block persistedTab:
      var settings = st.settings
      (settings.headers.tab, settings.headers.traceTab) = (htTrace, ttEdits)
      var problems: seq[string]
      let reopened = readSettings(settingsDocument(settings), "settings.nif", Settings(), problems)
      doAssert problems.len == 0, $problems
      doAssert reopened.headers.traceTab == ttEdits, "the Edits tab was not remembered"

  block auxiliaryMarks:
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject)
      let path = fx.stationsSegd()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let aux = st.sessions[0].base
      st.apply Command(kind: ckProjectAuxMark, auxPosition: 1, auxMarked: amMarked, auxShiftMs: 500)
      st.apply Command(kind: ckProjectAuxMark, auxPosition: 2, auxMarked: amMarked)
      let project = st.editsOn(aux)
      doAssert project.anyIt(it.source == "Project mark"),
        "the auxiliary trace without a file mark should list its project mark"
      doAssert project.countIt(it.source == "Project mark") == 1,
        "the auxiliary trace without a file mark listed another project mark"
      st.apply Command(kind: ckFileAuxMark, auxFile: path, auxPosition: 1, auxMarked: amNotMarked)
      let lines = st.editsOn(aux)
      let auxLines = lines.filterIt(it.source.len > 0)
      doAssert auxLines.len == 2, "the file and matching project auxiliary marks must both show"
      doAssert auxLines[0].what == "Auxiliary trace 1 is marked not for correlation"
      doAssert auxLines[1].source == "Project mark overridden by this file"
      doAssert "500 ms" in auxLines[1].what and "In the project" in auxLines[1].undo
      doAssert st.editsOn(aux + 1).allIt(it.source.len == 0),
        "auxiliary marks appeared on a seismic trace"

  block fileAuxDoor:
    ## In this file is the menu toggle that clears a file auxiliary mark.
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      let path = fx.stationsSegd()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let aux = st.sessions[0].base
      st.apply Command(kind: ckFileAuxMark, auxFile: path, auxPosition: 1,
        auxMarked: amMarked, auxShiftMs: 12)
      let marked = st.editsOn(aux).filterIt(it.source == "File mark")
      doAssert marked.len == 1, "the file auxiliary mark is missing"
      doAssert "In this file" in marked[0].undo,
        "the file auxiliary mark must name In this file, got " & marked[0].undo
      const menu = staticRead("../src/viewSEG/ui/imgui/auxmarkmenu.nim")
      doAssert "igMenuItem_Bool(\"In this file\"" in menu, "In this file is not a menu label"
      doAssert "plot.menu.aux.file" in menu, "In this file has no button mark"
      st.apply Command(kind: ckFileAuxMark, auxFile: path, auxPosition: 1, auxMarked: amForget)
      doAssert st.editsOn(aux).allIt(it.source != "File mark"),
        "In this file left the file auxiliary mark"

when isMainModule:
  main()
