## The Edits tab reads the file and project edits of the chosen trace.
## Returning an empty list from editsOn fails "expected four edit rows and the pick note".
## Omitting the edits read from the Headers response fails "the agent's edit rows are missing".
## Leaving out the overlay line fails "expected four edit rows and the pick note".
## Leaving out the exclusive-work line fails "exclusive work left no note of the held rows".
## Guarding station moves by the seismic check fails "the auxiliary trace's station move is
## missing". Leaving out the line for a file no panel shows fails "a file no panel shows
## gave no note on its pick marks". Listing rules on auxiliary traces fails "a project rule was
## listed on an auxiliary trace".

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
    doAssert lines.anyIt(it.what == "Killed" and it.source == "File edit")
    doAssert lines.anyIt(it.what == "Shifted +8 ms" and it.source == "File edit")
    doAssert lines.anyIt(it.what == "Polarity reversed" and it.source == "Project rule" and
      it.since == "All records")
    doAssert lines.anyIt(it.what.startsWith("Receiver moved") and
      it.source.startsWith("Station move") and it.since == "All records")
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
      doAssert "500 ms" in auxLines[1].what and auxLines[1].since == "All files"
      doAssert st.editsOn(aux + 1).allIt(it.source.len == 0),
        "auxiliary marks appeared on a seismic trace"

  block auxiliaryStationMove:
    ## A station move applies to every trace of the station, auxiliary ones too; a rule
    ## does not.
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.auxStationSegd())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let (aux, seismic) = (st.sessions[0].base, st.sessions[0].base + 1)
      doAssert st.auxPositionOf(aux) == 1 and st.traceIsSeismic(seismic)
      let keys = st.keysInMemory(aux).get()
      let seismicKeys = st.keysInMemory(seismic).get()
      doAssert (keys.rcvLine, keys.rcvPoint, keys.rcvIndex) ==
        (seismicKeys.rcvLine, seismicKeys.rcvPoint, seismicKeys.rcvIndex),
        "the auxiliary and seismic traces do not share a receiver"
      st.apply Command(kind: ckStationMove, moveLine: keys.rcvLine, movePoint: keys.rcvPoint,
        moveIndex: int(keys.rcvIndex), moveX: 20, moveY: 30)
      for component in [keys.component, seismicKeys.component]:
        st.apply Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
          ruleIndex: int(keys.rcvIndex), ruleComponent: int(component), ruleKind: rkKilled,
          ruleAlways: true, ruleOn: true)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert st.keysInMemory(aux).get().rcvX == 20, "the move left the auxiliary trace"
      for trace in [aux, seismic]:
        doAssert st.editsOn(trace).countIt(it.what == "Receiver moved to 20.0, 30.0") == 1,
          (if trace == aux: "the auxiliary trace's station move is missing: "
            else: "the seismic trace's station move is missing: ") & $st.editsOn(trace)
      doAssert st.editsOn(seismic).anyIt(it.source == "Project rule")
      doAssert st.editsOn(aux).allIt(it.source != "Project rule"),
        "a project rule was listed on an auxiliary trace"

  block fileNotShown:
    withFixtures fx:
      var st = initAppState(indexCache = fx.dir / "cache")
      defer: st.shutdown()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.stationsSegd())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let hidden = st.sessions[0].base + 1
      st.apply Command(kind: ckOpen, paths: @[fx.twoSetSegd()])
      doAssert st.settle(st.sessions.len == 2 and st.panel(MainPanel).laidOut and
        st.shownFile(st.findPanel(MainPanel)) == 1)
      let lines = st.editsOn(hidden)
      doAssert lines.len == 1 and lines[0].what ==
        "Pick marks: show this record with the first-break overlay on to list them",
        "a file no panel shows gave no note on its pick marks: " & $lines

when isMainModule:
  main()
