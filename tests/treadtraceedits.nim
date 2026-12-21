## The Edits tab reads the file and project edits of the chosen trace.
## The stored filter placement fails both exclusion checks. Reading the panel cache
## skips the single pass over the trace. Listing every effective filter invents a file edit.
## Checking only the overlay hides the reason why the pick marks cannot be read.
## Reading just the cached rows hides the gap while the first read is absent, pending or failed.
## Ignoring the store or gather source can treat the wrong snapshot as a completed read.
## Returning an empty list from editsOn fails "expected four edit rows and the pick note".
## Omitting the edits read from the Headers response fails "the agent's edit rows are missing".
## Searching the index during exclusive work fails "exclusive work allowed a rule lookup".
## Reading the filter placement during that work indexes an empty list.
## Leaving out the overlay line fails "expected four edit rows and the pick note".
## Leaving out the exclusive-work line fails "exclusive work left no note of the held rows".
## Guarding station moves by the seismic check fails "the auxiliary trace's station move is
## missing". Leaving out the line for a file no panel shows fails "a file no panel shows
## gave no note on its pick marks". Listing rules on auxiliary traces fails "a project rule was
## listed on an auxiliary trace".

import std/[assertions, importutils, json, math, options, os, sequtils, strutils, tables]
from viewSEG/core/appstate import Remembered
import viewSEG/core/[processing, settingsnif, state, tracerules]
import viewSEG/core/app/pickstate {.all.} except `==`
from viewSEG/core/panels import recordLayer
from viewSEG/core/pathlist import `[]`
from viewSEG/core/reads/files import pickReadTarget, rememberedAt
from viewSEG/core/records/queries import ContentId
from viewSEG/core/records/storeprotocol import NoStore, RequestId
from viewSEG/core/session import asGathered, id, register
import viewSEG/remote/[schema, tools]
import utils/[fixtures, gatherfiles, records, waiting]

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
      "Pick marks: the first-break overlay is off"),
      "missing the overlay reason for unavailable pick marks"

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
        "Pick marks: the first-break overlay is off",
        "a neighbouring trace has edit rows: " & $neighbour

    let filter = Processing(band: pbBandPass, f1: 8, f2: 10, f3: 40, f4: 48)
    st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[trace], on: true,
      processing: filter, filterPlace: fpAfter)
    doAssert st.settle(st.jobs.active.len == 0)
    block busyTrace:
      let path = st.sessions[0].path
      doAssert st.jobs.hold(path)
      let job = st.jobs.submit(JobSpec(title: "Change the index", exclusive: @[path],
        cancellable: true), proc (ctx: JobContext) {.gcsafe.} = discard)
      let passes = effectivePasses
      let whileBusy = st.editsOn(trace)
      let searched = effectivePasses != passes
      doAssert st.jobs.cancel(job)
      discard st.jobs.release(path)
      doAssert st.settle(st.jobs.info(job).get.state == jsCancelled)
      doAssert not searched, "exclusive work allowed a rule lookup"
      doAssert whileBusy.anyIt(it.what == "Own filter (Band-pass 10-40 Hz)"),
        "pending rules need a filter without placement"
      doAssert whileBusy.countIt(it.source.len > 0) == 3,
        "exclusive work left index-dependent edit rows"
      doAssert whileBusy.anyIt(it.what == "Rules, station moves and auxiliary marks are " &
        "listed once Change the index finishes"),
        "exclusive work left no note of the held rows"

    block marksWithoutStore:
      var display = st.panel(MainPanel).layers[0].display
      display.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
      doAssert st.editsOn(trace).anyIt(it.what ==
        "Pick marks: the project's records database is not available"),
        "missing the database reason for unavailable pick marks"
      display.firstBreaks = false
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
      doAssert st.settle(st.jobs.active.len == 0)

    block moreEdits:
      st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
      doAssert st.editsOn(trace).anyIt("after the plot's filters" in it.what)
      st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[trace], edit: teExcluded, on: true)
      let excluded = st.editsOn(trace)
      const Instead = "Own filter (Band-pass 10-40 Hz, instead of the plot's filters)"
      st.apply Command(kind: ckEdit, panel: MainPanel, edited: @[trace], edit: teExcluded,
        on: false)
      for kind in [rkKilled, rkExcluded, rkFilter]:
        st.apply Command(kind: ckTraceRule, ruleLine: keys.rcvLine, rulePoint: keys.rcvPoint,
          ruleIndex: int(keys.rcvIndex), ruleComponent: int(keys.component), ruleKind: kind,
          ruleAlways: true, ruleOn: true, ruleProcessing: filter)
      doAssert st.settle(st.jobs.active.len == 0)
      let passes = effectivePasses
      let lookups = ruleLookups
      let all = st.editsOn(trace)
      doAssert all.anyIt(it.what == Instead and it.source == "File edit"),
        "rule exclusion left the filter after the plot's filters: " & $all
      doAssert excluded.anyIt(it.what == Instead and it.source == "File edit"),
        "file exclusion left the filter after the plot's filters: " & $excluded
      doAssert effectivePasses == passes + 1 and ruleLookups == lookups + 1,
        "expected one pass and one rule lookup for the chosen trace"
      doAssert all.countIt(it.source == "Project rule") == 4, "a project rule is missing"
      doAssert all.countIt(it.what == "Killed") == 2, "the file kill and rule kill must both show"
      doAssert all.anyIt(it.what == "Polarity reversed for all traces")
      doAssert excluded.anyIt(it.source == "File edit" and
        it.what == "Excluded from the plot's filters")
      st.apply Command(kind: ckOwnFilter, panel: MainPanel, edited: @[trace], on: false)
      let ruled = st.editsOn(trace)
      doAssert ruled.countIt(it.what.startsWith("Own filter")) == 1 and
        ruled.anyIt(it.source == "Project rule" and it.what == "Own filter"),
        "a rule's filter was listed as a file edit"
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

  block marksBeforeFirstReadCompletes:
    privateAccess(AppState)
    privateAccess(MarkRead)
    privateAccess(PickMarks)
    privateAccess(PickState)
    privateAccess(Remembered)
    withFixtures fx:
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady)
      let path = fx.stationsSegd()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.recordState(path) == rsNew)
      let trace = st.sessions[0].base + 1
      let panel = st.findPanel(MainPanel)
      st.panels[panel].layers[0].display.firstBreaks = true
      let r = st.rememberedAt(path)
      st.remembered[r].state = rsConfirmed
      st.remembered[r].content = ContentId(1)
      let store = st.recordsStore
      doAssert st.pickReadTarget(panel, store).whyNot.len == 0
      const Reading = "Pick marks: stored marks are being read"
      const Failure = "the database could not read the marks"
      st.verdicts = PickState(readStore: store)
      doAssert st.editsOn(trace).anyIt(it.what == Reading),
        "a missing mark cache gave no gap note"
      st.verdicts.reads[1'i64] = MarkRead(request: RequestId(1))
      doAssert st.editsOn(trace).anyIt(it.what == Reading),
        "an in-flight marks read gave no gap note"
      st.verdicts.reads[1'i64] = MarkRead(snapshot: unavailableMarks(Failure))
      let failed = st.editsOn(trace)
      doAssert failed.anyIt(it.what == "Pick marks: " & Failure),
        "a failed marks read gave no gap reason"
      st.apply Command(kind: ckSelect, traces: @[trace], mode: smReplace)
      let response = parseJson(st.stateReport(Frontend(), """{"parts":["headers"]}"""))
      let headers = parseJson(response["content"][0]["text"].getStr)["headers"]
      doAssert headers["trace"]["edits"][0]["lines"] == toJson(failed)
      st.verdicts.reads[1'i64] = MarkRead(snapshot: unavailableMarks(""))
      doAssert st.editsOn(trace).anyIt(it.what == "Pick marks: the stored marks could not be read"),
        "a read failure without details gave no gap reason"
      st.verdicts.reads[1'i64] = MarkRead(request: RequestId(2),
        snapshot: PickMarks(standing: pmReady))
      doAssert st.editsOn(trace).len == 0, "a completed empty marks read gave a gap note"
      st.verdicts.readStore = NoStore
      doAssert st.editsOn(trace).anyIt(it.what == Reading),
        "a marks read from another store hid the gap"
      st.verdicts.readStore = store

      let gather = gatherSession([0, 1])
      gather.register(SessionId(2), st.sessions[0].len)
      st.sessions.add gather
      st.panels[panel].layers = @[recordLayer(gather.id, 0)]
      st.panels[panel].layers[0].display.firstBreaks = true
      doAssert st.editsOn(gather.base).anyIt(it.what == Reading),
        "an unfollowed gather gave no gap note"
      st.verdicts.followed.addGather(gather, @[ContentId(1), ContentId(0)], changed = false)
      doAssert "Pick marks: " & st.verdicts.markReadNote(store, ContentId(0), gather, -1) == Reading
      doAssert st.editsOn(gather.base).len == 0, "a ready gather source gave a gap note"
      doAssert st.editsOn(gather.base + 1).anyIt(
        it.what == "Pick marks: the gather source trace is unavailable"),
        "an unconfirmed gather source gave no reason"
      st.verdicts.reads[1'i64] = MarkRead(snapshot: unavailableMarks(Failure))
      doAssert st.editsOn(gather.base).anyIt(it.what == "Pick marks: " & Failure),
        "a failed gather source read gave no gap reason"
      st.verdicts.reads[1'i64] = MarkRead(snapshot: PickMarks(standing: pmReady))
      gather.asGathered("Receiver gather", @["first.sgy", "second.sgy"], @[0'i32, 1])
      doAssert st.editsOn(gather.base).anyIt(
        it.what == "Pick marks: the gather source trace is unavailable"),
        "a gather trace without a source trace number gave no gap reason"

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
