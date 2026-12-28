## What an agent changes without a window: commands go through the `command`
## tool (`runCommand`), as agent control gives them. Most changes last for the
## session; the values in `KeepReached` are saved at the keep level.
##
## - With the FFT option refusal removed, "FFT accepted a phase option" fails.
##   With phase fields restored in the FFT state, "FFT state offers phase fields" fails.
##
## - every setting decided: the settings the settings file holds (every
##   field of `Settings`, a new plot's display field by field) are those
##   listed in `Reached`, each with the command an agent gives that changes
##   it for the session, or none; a setting added later fails here until
##   someone decides;
## - every kind of command an agent may give (`Offered`, all of them) given
##   in turn, with values that change all they can: each setting listed
##   with a command changes; only the values in `KeepReached` are
##   saved. The settings file and restart contain those values and keep all
##   other agent changes out. Settings listed with none are not changed even
##   for the session; the
##   agent's trace edits at change (kill, reverse all, undo, redo) leave nothing in
##   what is remembered about files; the log still says what the agent's
##   commands did;
## - the same changes made through a window are kept, saved and read again
##   at the next start;
## - a window's change after an agent's is kept with the user's value only:
##   a new display mode keeps the user's gain, not the agent's; a change of
##   the status bar's fields does not carry the agent's sort; Clear recent
##   clears what the user had; an agent's arrangement of the windows is not
##   saved, the user's is;
## - `carried`: field by field in a new plot's display, a list whole, a
##   value that is not a number equal to itself.
##
## Seen to fail: removing the break-model reset in `remembered` lets a combined
## display edit fail with "model in settings".
## Seen to fail: with `keeps` true for agents, "the agent's \"open\" reached
## recentFiles, which is saved"; with `keeps` false for windows, "what the
## user did by hand was not saved"; with the command tool not marking its
## commands as an agent's, the same as the first; with the open's origin not
## carried to its end (`adoptOpened` taking every open as a window's), and with
## the listing's not carried (the file it shows first), "... reached
## recentFiles" (and with a prepared file's show not carrying it, the same,
## for third.sgy); with `ckDisplay` keeping the whole display (`s.plot.display
## = remembered(d)`), "the user's new mode kept the agent's gain: normalized";
## with `ckSettings` keeping what the window sent whole, "the user's status
## bar fields kept the agent's sort"; with `settleGain` keeping the data's
## Fixed amplitude whatever the kept gain, "the agent's \"display\" reached
## plot.display.fixedClip"; with a field `gadget` added to `Settings`, "a
## setting nobody has decided on: gadget"; with `editTraces` keeping an
## agent's edits (`keep = true`), "the agent's edits are remembered"; without `treated` in the
## file list's entries, the agent's kind could not be read back (a key error); with the
## choice issued after the survey file was loaded, "the agent's choice of a system was not
## kept" (a loaded file is refused, and the choice is not stored). With a run
## recorded before the ignored-run check (`started` on missing), "an ignored run
## started: missing done, vibrator none"; with trace quality aimed at a folder
## that is not there, "the trace quality run did not end over the agent's
## folder: done"; with a project's stored counts_started raised before the run,
## "the trace quality run stored job counts". Clearing the completed run's receiver rows
## fails with "the trace quality run returned no receiver stations". With the held-back Close
## not saying so, "@[]" for the reply's messages (block aHeldBackCloseSaysSo); with `started` left
## out of the program part, a key error on "started". With `started` formatted to whole seconds,
## the same-second start test got "2023-11-14T22:13:20Z" for "2023-11-14T22:13:20.123456781Z".
## Seen to fail: with `ignore` always appending a stop, the trace quality reply was
## "Ignored \"run trace quality\": Choose a folder first..". With the stop left off a
## reason that has none, the clear-shot-log reply had no stop.
## Removing either survey refusal returns a successful reply for that CSV request.
## With avPhase present, "the command schema still offers phase spectrum".

import std/[assertions, importutils, json, math, options, os, sequtils, strutils, tables, times]
import parseSEG
import viewSEG/core/[analysis, breakmodel, colourmaps, components, coords, crsdef, edits, geometry,
  nif, noisearea,
  stationmoves,
  outputtext,
  jobs, plotoptions, project, qualityjobs, recordingkind, state, tracerules, treatas]
import viewSEG/core/records/[schema, travelnames]
import viewSEG/core/store/db
from viewSEG/core/reportdocs import NeedFolderWhy, NoRelationsWhy
from viewSEG/core/reportrun import NeedVibFolderWhy
import viewSEG/remote/[schema, tools]
import utils/[fixtures, records, waiting]

# Every setting the settings file holds, with the command an agent may give
# that changes it for the session, or "" when none does (not even for the
# session). A setting added to `Settings` fails until it is put here: by the
# command that reaches it (and this test then shows it is not saved), or ""
# (and this test shows no command reaches it). A new plot's display is
# always shown (`remembered`); its Fixed amplitude an agent's display command
# also changes through the data it shows (`settleGain`). An agent's join
# gives its own options: the join's settings are the window's. So are the
# Headers window's (its tabs, toggles and columns): an agent's `headers
# shown` says what its reader reads, which is no setting. The project open
# at the quit (`lastProject`) is the agent's for the session, and its
# `close project` takes it back.
const Reached = {
  "theme": "theme", "uiSize": "size", "idleDraw": "idle draw", "agent.level": "",
  "pickerPlaces": "", "units": "",
  "amplitudeIn": "",
  "map.filters": "map filters", "missing.folder": "report options",
  "missing.subfolders": "report options", "missing.untold": "report options",
  "quality.folder": "report options", "quality.subfolders": "report options",
  "quality.untold": "report options",
  "noise.choice": "noise options",
  "noise.edgeMs": "noise options",
  "noise.radius": "noise options",
  "noise.steps": "", "noise.allLines": "", "noise.templateOnly": "", "window.x": "", "window.y": "",
  "window.width": "",
  "window.height": "",
  "window.maximized": "", "recentFiles": "open", "recentFolders": "browse",
  "recentProjects": "open project", "lastProject": "", "reopenProject": "",
  "plot.display.visible": "", "plot.display.orientation": "display",
  "plot.display.mode": "display", "plot.display.fills": "display",
  "plot.display.colours": "display", "plot.display.custom.background": "display",
  "plot.display.custom.line": "display", "plot.display.custom.positive": "display",
  "plot.display.custom.negative": "display", "plot.display.custom.hover": "display",
  "plot.display.custom.selected": "display", "plot.display.colourMap": "display",
  "plot.display.gain": "display",
  "plot.display.gainDb": "display", "plot.display.agcWindowMs": "display",
  "plot.display.fixedClip": "display",
  "plot.display.normScope": "display", "plot.display.normStat": "display",
  "plot.display.normAround": "display", "plot.display.normBeforeMs": "display",
  "plot.display.normAfterMs": "display",
  "plot.display.timeGain": "display", "plot.display.dbPerS": "display",
  "plot.display.power": "display", "plot.display.untilMs": "display",
  "plot.display.clipPercentile": "display", "plot.display.overlap": "display",
  "plot.display.firstBreaks": "display", "plot.display.breakModel.source": "",
  "plot.display.breakModel.v1": "", "plot.display.breakModel.interceptMs": "",
  "plot.display.breakModel.v2": "", "plot.display.breakModel.crossover": "",
  "plot.display.breakPickColour": "display", "plot.display.breakModelColour": "display",
  "plot.display.breakSize": "display", "plot.display.breakShowPicks": "display",
  "plot.display.breakShowModel": "display", "plot.display.breakShowWeak": "display",
  "plot.display.breakPickOn": "display",
  "plot.order": "sort", "plot.seismic": "trace filter", "plot.auxiliary": "trace filter",
  "plot.templateOnly": "trace filter",
  "plot.header.auto": "display header",
  "plot.header.fields": "display header", "scale.length": "",
  "scale.speed": "",
  "calibrations": "", "readout": "", "sortPresets": "", "customOrder": "sort",
  "messages.autoScroll": "", "messages.hidden": "", "cursorLine": "",
  "files.followLatest": "follow latest", "files.subfolders": "subfolders", "files.prepareNext": "",
  "files.listSignatureFiles": "",
  "map.info": "", "map.lengths": "",
  "map.hiddenGroups": "", "map.templateBox": "", "map.spreadTemplate.shape": "map options",
  "map.spreadTemplate.lines": "map options", "map.spreadTemplate.channels": "map options",
  "map.spreadTemplate.inlineHalf": "map options", "map.spreadTemplate.crosslineHalf": "map options",
  "map.folderShots": "map options", "map.filters": "", "map.foldLayer": "map options",
  "map.foldActual": "map options",
  "map.foldDifference": "map options", "map.foldStored": "map options",
  "map.colourBy": "map options", "map.colourSide": "map options",
  "map.colourComponent": "map options",
  "map.foldOffsets": "map options", "map.foldOffsetClass": "map options",
  "map.foldSectors": "map options", "map.foldSector": "map options",
  "map.positionTolerance": "",
  "join.trailingDigits": "", "join.multiComponent": "", "join.lineNames": "",
  "join.coordinates": "", "join.traceMatch": "",
  "headers.tab": "headers options", "headers.traceTab": "headers options",
  "headers.followPointer": "headers options", "headers.asDisplayed": "headers options",
  "headers.columns": "headers options", "headers.tableFields": "headers options",
  "headers.tableScope": "headers options", "shotLog.followPlot": "shot log options",
  "cutGather.recordMs": "",
  "cutGather.correlated": "",
  "output.segyRevision": "", "output.segdRevision": "", "missing.folder": "",
  "missing.subfolders": "", "missing.untold": "", "missing.pdfPaper": "", "quality.folder": "",
  "quality.subfolders": "", "quality.untold": "", "hideKilled": "",
  "tray.icon": "", "tray.minimize": "", "itemThreads": "", "recordsAgeDays": "",
  "componentColours": "component colours",
  "spectrum.window.scale": "open spectrum", "spectrum.window.logFrequency": "open spectrum",
  "spectrum.window.time": "open spectrum", "spectrum.window.raw": "open spectrum",
  "spectrum.window.processed": "open spectrum",
  "spectrum.window.response": "open spectrum",
  "spectrum.live.response": "spectrum display",
  "spectrum.live.scale": "spectrum display",
  "spectrum.live.logFrequency": "spectrum display", "spectrum.live.time": "spectrum display",
  "spectrum.live.raw": "spectrum display", "spectrum.live.processed": "spectrum display",
  # a signature file's force scale: set in the Vibrator window's Setup, no agent command
  "forceScale.datCountsPerLbf": "", "forceScale.vibAccMvPerCount": ""}.toTable
  # `plotOptions.<kind>.<field>`, each New plot kind's remembered options: all
  # reached by "plot display" (`reachedBy`), and all saved when a window sets them

const KeepReached = ["files.followLatest", "map.filters", "map.spreadTemplate.shape",
  "map.spreadTemplate.lines",
  "map.spreadTemplate.channels", "map.spreadTemplate.inlineHalf",
  "map.spreadTemplate.crosslineHalf",
  "map.folderShots", "map.foldLayer", "map.foldActual", "map.foldDifference", "map.foldStored",
  "map.colourBy", "map.colourSide", "map.colourComponent",
  "map.foldOffsets", "map.foldOffsetClass", "map.foldSectors", "map.foldSector", "missing.folder",
  "missing.subfolders", "missing.untold",
  "quality.folder", "quality.subfolders", "quality.untold", "noise.choice", "noise.edgeMs",
  "noise.radius", "headers.tab", "headers.traceTab", "headers.followPointer",
  "headers.asDisplayed", "headers.columns", "headers.tableFields", "headers.tableScope",
  "shotLog.followPlot", "componentColours"]
  ## settings changed and saved by the keep-level option commands

func reachedBy(path: string): string =
  ## The command an agent gives that changes `path` for the session, "" for none.
  if path.startsWith("plotOptions."): "plot display"
  elif path.startsWith("aux.header."): "display header"
  elif path.startsWith("aux.display."):
    # the Aux window's display: wiggles, no first-break overlay, so those are not reached
    if path in ["aux.display.visible", "aux.display.mode", "aux.display.firstBreaks"] or
        path.startsWith("aux.display.break"): ""
    else: "display"
  else: Reached[path]

func decided(path: string): bool =
  path.startsWith("plotOptions.") or path.startsWith("aux.") or path in Reached

proc flatten[T](x: T; at: string; into: var OrderedTable[string, string]) =
  ## Every setting in `x` by its path ("plot.display.mode"), with its value
  ## as text.
  when T is object and T isnot Rgba and T isnot HundredOrigin:
    for name, f in fieldPairs(x): flatten(f, (if at.len > 0: at & "." else: "") & name, into)
  else:
    into[at] = $x

proc flat(s: Settings): OrderedTable[string, string] =
  flatten(s, "", result)

func has(log: MessageLog; part: string): bool =
  for e in log:
    if part in e.text: return true
  false

const Plot = Viewport(traces: Span(lo: -0.5, hi: 23.5), timeMs: Span(lo: 0, hi: 998),
  columns: 640, rows: 1000)
  ## a plot's size and view, as a window reports them: then a panel reads

proc storedJobMark(config: string): string =
  ## Stored job counts under `config`: counts started, the count and shot revisions,
  ## and the job-table rows, for the user's database and each project's. One line each.
  proc mark(path: string): string =
    var text = ""
    if fileExists(path):
      readDb(path, proc (d: Database) =
        let meta = d.prepare("SELECT counts_started, count_revision, shot_revision " &
          "FROM job_meta WHERE id = 1")
        doAssert meta.step(), path
        text = $meta.columnInt(0) & "," & $meta.columnInt(1) & "," & $meta.columnInt(2) &
          "," & $d.counts.jobRows
      )
    text
  var lines: seq[string] = @[]
  let user = mark(config / RecordsFolder / RecordsFile)
  if user.len > 0: lines.add user
  let projects = config / RecordsFolder / ProjectsFolder
  if dirExists(projects):
    for kind, path in walkDir(projects):
      if kind == pcDir:
        let one = mark(path / WorkingName)
        if one.len > 0: lines.add one
  lines.join("\n")

proc appIn(dir: string): AppState =
  ## A program that keeps its settings in `dir`, as one started again.
  result = initAppState()
  result.keepSettingsIn(dir, loadSettings(dir / SettingsFileName))
  result.rememberFilesIn(dir)

proc remembered(st: var AppState; dir: string): int =
  ## How many contents the records database holds with edits, once every write was answered.
  doAssert st.settle(st.allWritten), "a write of what is remembered did not finish"
  rowsWithEdits(dir).len

const Everything = DisplaySettings(orientation: orTimeAcross, mode: dmWiggleDensity,
  fills: {wfNegative}, colours: pcCustom,
  custom: CustomColours(background: Rgba(r: 1, g: 2, b: 3, a: 255),
    line: Rgba(r: 250, g: 128, b: 0, a: 255), positive: Rgba(r: 9, g: 8, b: 7, a: 128),
    negative: Rgba(r: 200, a: 255), hover: Rgba(g: 200, a: 255),
    selected: Rgba(b: 200, a: 255)), colourMap: cmRedBlack,
  gain: dgExponential, gainDb: -7.5, agcWindowMs: 250, fixedClip: 0.125, normScope: perPanel,
  normStat: normRms, normAround: true, normBeforeMs: 12, normAfterMs: 77, timeGain: tgPower,
      dbPerS: 12, power: 1.5, untilMs: 3500,
  clipPercentile: 98.5, overlap: 2.5, firstBreaks: true,
  breakModel: BreakModel(source: bmGiven, v1: 2400, interceptMs: 5, v2: 3500, crossover: 800),
  breakPickColour: Rgba(r: 10, g: 200, b: 30, a: 255),
  breakModelColour: Rgba(r: 250, g: 128, b: 0, a: 255), breakSize: bzLarge,
  breakShowPicks: false, breakShowModel: false, breakShowWeak: true,
  breakPickOn: pbAsRecorded)
  ## a display with every field away from its default
const Keys = @[SortKey(field: hfOffset, descending: true), SortKey(field: hfChannel)]
  ## a sort that is no preset: the user's own keys (`customOrder`) too
const Header = HeaderChoice(auto: false, fields: @[hfSrcLine, hfChannel])
const
  FftShown = SpectrumDisplay(scale: ssLinear, logFrequency: true, time: stVisible, raw: false,
    processed: false, response: false)
    ## an FFT window shown otherwise than by default
  LiveShown = SpectrumDisplay(scale: ssLinear, logFrequency: true, time: stWhole, raw: false,
    processed: false, response: false)
    ## the live panel shown otherwise than by default

const PlotShown = AnalysisParams(windowMs: 64, overlap: 50, floorDb: -80, colourMap: cmGrey,
  maxLagMs: 100, fkRaw: true,
  phaseShow: psSigned,
  reactionMassKg: 3500, baseplateMassKg: 1500, harmonics: 8, projectReference: false,
  tops: @[TopFrequency(reference: "a reference", hz: 180), TopFrequency(reference: RecordedKey &
  " 4/21.19.18.20",
  hz: 210)], qcWindowMs: 250,
  qc: QcLimits(avgPhaseDeg: 4, peakPhaseDeg: 9, avgDistortionPct: 25, peakDistortionPct: 55,
    avgForcePct: 85, peakForcePct: 130, sweepMatchPct: 2, sweepDelaySamples: 2),
  forceHundredPct: 4000, forceHundredWeighted: 9000,
  rolesOpen: true, details: true, setupOpen: true, setupSet: true, targetPct: 50,
  targetTyped: true)
  ## the options of every kind of New plot window away from their defaults

const PlotViews = [avSpectrogram, avEnvelope, avCorrelation, avVibrator, avFk]
  ## the kinds of New plot window that have options

const Filters = Processing(raw: true, aux: true, dc: dcTrend, band: pbBandPass, f1: 3, f2: 6,
  f3: 50, f4: 70, notches: @[NotchFilter(hz: 50, widthHz: 3, harmonics: 3)])
  ## filters with every field away from its default (raw is never kept)

proc main*() =

  block offeredPlots:
    doAssert "phase spectrum" notin $commandSchema()["properties"]["plotView"],
      "the command schema still offers phase spectrum"

  block reopenCommandFields:
    doAssert "reopenHidden" notin takes(ckReopen), "the command schema offers dialog metadata"
    var cmd = newCommand(ckReopen)
    var problems: seq[string]
    decodeFields(%*{"reopenHidden": ["rfTwos"]}, cmd, problems)
    doAssert problems.len == 1, "the command accepts dialog metadata"

  block oneStopOnARefusal:
    var st = initAppState()
    defer: st.shutdown()
    let fe = Frontend()
    proc refused(command: string): string =
      var applied = false
      let answer = st.runCommand(fe, command, applied)
      doAssert applied, command & ": " & answer
      let reply = parseJson(parseJson(answer)["content"][0]["text"].getStr)
      doAssert reply["ignored"].getBool, command & " was not ignored: " & $reply
      let texts = reply["messages"].mapIt(it["text"].getStr)
      doAssert texts.len == 1, command & ": " & $texts
      texts[0]
    let quality = refused("""{"kind": "run trace quality"}""")
    doAssert quality == "Ignored \"run trace quality\": " & NeedFolderWhy, quality
    let plain = refused("""{"kind": "clear shot log"}""")
    doAssert plain == "Ignored \"clear shot log\": no shot log is loaded.", plain
    let missing = refused("""{"kind": "run missing traces"}""")
    doAssert missing == "Ignored \"run missing traces\": " & NoRelationsWhy, missing
    let vib = refused("""{"kind": "run vibrator qc"}""")
    doAssert vib == "Ignored \"run vibrator qc\": " & NeedVibFolderWhy, vib
    st.apply Command(kind: ckCutGather)
    let slice = st.log[st.log.len - 1].text
    doAssert slice == "Ignored \"slice by shot log\": " & CutNeedBoth, slice

  block carriedFieldByField:
    var kept, before, after = Settings()
    kept.plot.display.gain = dgNone
    kept.recentFiles = @["/mine"]
    before.plot.display.gain = dgNormalized # what an agent made it
    before.recentFiles = @["/agent's", "/mine"]
    after = before
    after.plot.display.mode = dmDensity # the user's change
    let c = carried(kept, before, after)
    doAssert c.plot.display.mode == dmDensity and c.plot.display.gain == dgNone
    doAssert c.recentFiles == @["/mine"], "a list not changed is kept as it was"
    after.recentFiles = @[]
    doAssert carried(kept, before, after).recentFiles.len == 0, "a list changed is taken whole"
    doAssert kept.plot.display.fixedClip.isNaN and
      carried(kept, before, after).plot.display.fixedClip.isNaN
    after.plot.display.fixedClip = 0.5
    doAssert carried(kept, before, after).plot.display.fixedClip == 0.5
    after.aux.display.fixedClip = 0.25
    doAssert carried(kept, before, after).aux.display.fixedClip == 0.25
    doAssert carried(before, before, after) == after, "carried onto the settings before: after"

  block everySettingDecided:
    var missing, gone: seq[string]
    let leaves = flat(Settings())
    for path in leaves.keys:
      if not path.decided: missing.add path
    for path in Reached.keys:
      if path notin leaves: gone.add path
    doAssert missing.len == 0, "a setting nobody has decided on: " & missing.join(", ") &
      ". Put it in `Reached`: the command an agent gives that changes it for the session " &
      "(this test then shows it is not saved), or \"\" if none does"
    doAssert gone.len == 0, "no longer settings: " & gone.join(", ")

  withFixtures fx:
    let mine = fx.surveySegy()
    let agentDir = fx.dir / "the agent's"
    createDir(agentDir)
    let theirs = agentDir / "shot.sgy"
    let other = agentDir / "spread.sgy"
    let third = agentDir / "third.sgy"
    copyFile(mine, theirs)
    copyFile(mine, third)
    copyFile(fx.longSpreadSegy(), other)
    let sps = fx.surveySps()
    let dir = fx.dir / "config"
    # Making a project writes a folder, which the door refuses. A window makes it
    # in another settings folder, so the agent's kept settings do not see it.
    block theProject:
      var maker = appIn(fx.dir / "maker")
      maker.apply Command(kind: ckNewProject, projectPath: fx.dir / "the agent's job",
        dataFolders: @[agentDir])
      doAssert maker.settle(maker.inProject), maker.log[maker.log.len - 1].text
      maker.apply Command(kind: ckCloseProject)
      doAssert maker.settle(not maker.inProject)
      maker.shutdown()
    let fe = Frontend()
    let fixtures = (readFile(mine), getLastModificationTime(mine))
    var given: set[CommandKind] ## the kinds of command the agent gave

    proc agent(st: var AppState; command: JsonNode) =
      ## `command` given as agent control gives it, and its work waited for.
      var applied = false
      let answer = st.runCommand(fe, $command, applied)
      doAssert applied, $command & ": " & answer
      var kind: CommandKind
      doAssert kindOf(command, kind).len == 0
      given.incl kind
      doAssert st.settle(busy(st, fe).len == 0), $command & ": " & $busy(st, fe)

    proc firstTrace(st: AppState): int =
      st.sessions[st.findSession(st.panel(MainPanel).layers[0].source.file)].base

    block projectModel:
      var st = appIn(fx.dir / "model-config")
      defer: st.shutdown()
      st.apply Command(kind: ckOpenProject, projectPath: fx.dir / "the agent's job")
      doAssert st.settle(st.inProject and busy(st, fe).len == 0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: theirs)
      doAssert st.settle(st.sessions.len == 1 and busy(st, fe).len == 0)
      var model = Everything.breakModel
      for level in [alChange, alKeep, alWrite]:
        st.agentLevel = level
        model.v1 += 10
        let mode = if st.settings.plot.display.mode == dmDensity: dmWiggle else: dmDensity
        st.agent(%*{"kind": "display",
          "display": {"mode": toJson(mode), "breakModel": toJson(model)}})
        doAssert st.panel(MainPanel).layers[0].display.breakModel == model, $level
        doAssert st.project.doc.breakModel == BreakModel(), "model saved at " & $level
        doAssert st.settings.plot.display.mode == mode, "agent mode missing from settings"
        doAssert st.settings.plot.display.breakModel == BreakModel(), "model in settings"
      st.agentLevel = alLook
      var changed = false
      let fitted = %*{"kind": "display", "display": {"breakModel": {"source": "fitted"}}}
      discard st.runCommand(fe, $fitted, changed)
      doAssert not changed and st.panel(MainPanel).layers[0].display.breakModel == model

      var d = st.panel(MainPanel).layers[0].display
      d.mode = if d.mode == dmDensity: dmWiggle else: dmDensity
      d.breakModel = Everything.breakModel
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.panel(MainPanel).layers[0].display.breakModel == d.breakModel
      doAssert st.project.doc.breakModel == d.breakModel, "window model missing from project"
      doAssert st.settings.plot.display.mode == d.mode, "window mode missing from settings"
      doAssert st.keptSettings.plot.display.mode == d.mode, "window mode was not kept"
      doAssert st.settings.plot.display.breakModel == BreakModel(), "window model in settings"
      doAssert st.keptSettings.plot.display.breakModel == BreakModel(), "window model kept"

      st.agentLevel = alChange
      st.apply Command(kind: ckAuxWindow, onScreen: true)
      let auxPanel = st.panels[st.auxIndex].id
      for origin in [coAgent, coWindow]:
        var aux = st.panel(auxPanel).layers[0].display
        aux.overlap += 0.5
        aux.breakModel = model
        if origin == coAgent:
          st.agent(%*{"kind": "display", "panel": int(auxPanel),
            "display": {"overlap": aux.overlap, "breakModel": toJson(model)}})
        else:
          st.apply Command(kind: ckDisplay, panel: auxPanel, display: aux)
          doAssert st.keptSettings.aux.display.overlap == aux.overlap, "Aux overlap was not kept"
        doAssert st.panel(auxPanel).layers[0].display.breakModel == model, "Aux model did not apply"
        doAssert st.project.doc.breakModel == d.breakModel, "Aux changed the project model"
        doAssert st.settings.aux.display.overlap == aux.overlap, "Aux overlap missing from settings"
        doAssert st.settings.aux.display.breakModel == BreakModel(), "Aux model in settings"
        doAssert st.keptSettings.aux.display.breakModel == BreakModel(), "Aux model kept"
        st.apply Command(kind: ckAuxWindow, onScreen: false)
        st.apply Command(kind: ckAuxWindow, onScreen: true)
        let fresh = st.panel(auxPanel).layers[0].display
        doAssert fresh.overlap == aux.overlap, "new Aux plot lost the overlap"
        doAssert fresh.breakModel == BreakModel(), "new Aux plot inherited the model"

    block theUsersOwn:
      # the settings the user left: a file opened by hand, in the user's folder
      var st = appIn(dir)
      st.apply Command(kind: ckOpen, paths: @[mine])
      doAssert st.settle(st.sessions.len == 1)
      var d = st.panel(MainPanel).layers[0].display
      d.gain = dgNone
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      # Older settings documents may contain more than one fold tick.
      var cfg = st.settings
      cfg.map.foldLayer = true
      cfg.map.foldActual = true
      cfg.map.foldSectors = 8
      cfg.map.foldSector = 3
      st.apply Command(kind: ckSettings, settings: cfg)
      st.flushFiles()
      st.shutdown()
    doAssert fileExists(dir / SettingsFileName), "what the user did by hand was not saved"
    let saved = readFile(dir / SettingsFileName)
    # as the settings write it: NIF writes a backslash and a tilde as \HH (a Windows path)
    doAssert nifString(mine) in saved and "(gain none)" in saved, saved

    block anAgentChangesNothingSaved:
      var st = appIn(dir)
      let before = flat(st.keptSettings)
      doAssert before == flat(st.settings)
      st.agent(%*{"kind": "browse", "paths": [agentDir], "showFirst": true})
      st.agent(%*{"kind": "view", "view": toJson(Plot)})
      st.agent(%*{"kind": "open", "paths": [other]})
      st.agent(%*{"kind": "show file", "path": theirs, "listFolder": true})
      st.agent(%*{"kind": "show trace", "path": other, "traceIndex": 2})
      st.agent(%*{"kind": "show file", "path": theirs})
      st.agent(%*{"kind": "go to gather", "gather": 1})
      st.agent(%*{"kind": "view", "view": {"traces": {"lo": 2.5, "hi": 12.5}}})
      st.agent(%*{"kind": "back"})
      st.agent(%*{"kind": "display", "display": toJson(Everything)})
      st.agent(%*{"kind": "display preset", "presetAction": "save", "presetName": "The agent's"})
      st.agent(%*{"kind": "theme", "theme": "tokyo-night"})
      st.agent(%*{"kind": "size", "uiSize": "150"})
      st.agent(%*{"kind": "idle draw", "idleDraw": false})
      doAssert st.livePresets.len == 1 and st.project.doc.displayPresets.len == 0
      st.agent(%*{"kind": "display header", "header": toJson(Header)})
      st.agent(%*{"kind": "sort", "order": toJson(Keys)})
      st.agent(%*{"kind": "trace filter", "filter": {"seismic": true, "auxiliary": true}})
      st.agentLevel = alChange # (from keep up an agent's trace edits are remembered)
      st.agent(%*{"kind": "reverse all", "reverse": true})
      var filters = Filters
      for level in [alChange, alKeep, alWrite]:
        st.agentLevel = level
        filters.f1 = float64(ord(level))
        st.agent(%*{"kind": "processing", "processing": toJson(filters)})
        doAssert st.panel(MainPanel).layers[0].processing == filters, "not what the agent asked"
        doAssert st.liveProcessing == filters.remembered
        doAssert st.project.doc.processing == Processing(), "agent filters saved at " & $level
      st.agentLevel = alLook
      var changed = false
      discard st.runCommand(fe, """{"kind":"processing","processing":{"aux":false}}""", changed)
      doAssert not changed and st.panel(MainPanel).layers[0].processing == filters
      st.agentLevel = alKeep
      let t = st.firstTrace + 3
      st.agent(%*{"kind": "hover", "trace": t})
      st.agent(%*{"kind": "list references"})
      # storing a reference writes a file, so the door refuses it and its fields
      # are not in the command codec. A window stores one so the later select
      # and correlate have an id. Not counted in `given`.
      st.apply Command(kind: ckStoreReference, refStore: StoredReference(
        name: "agent pilot", trace: st.firstTrace, fromMs: 0, toMs: -1))
      doAssert st.settle(st.references.entries.len >= 1), "the reference was not stored"
      let rid = st.references.entries[0].id
      st.agent(%*{"kind": "select reference", "refId": rid})
      # The stored sweep is the whole record, so the job cannot finish. The
      # command is still given: that is what this test counts.
      st.agent(%*{"kind": "correlate", "correlate": true})
      st.agent(%*{"kind": "view reference", "refId": rid})
      doAssert st.refViews.len >= 1, "view reference opened no window"
      st.agent(%*{"kind": "close reference view", "refWindow": st.refViews[0].id})
      st.agent(%*{"kind": "set compare", "compareSlot": "A", "compareTrace": st.firstTrace})
      doAssert st.compareA.filled and st.compareA.samples.len > 0, "compare A was not copied"
      st.agent(%*{"kind": "set compare", "compareSlot": "B", "compareRef": rid, "compareTrace": -1})
      doAssert st.compareB.filled and st.compareOpen, "compare B did not open the window"
      st.agent(%*{"kind": "compare display", "compareShow": {"difference": true}})
      doAssert st.compareOptions.difference
      st.agent(%*{"kind": "swap compare"})
      doAssert st.compareA.fileName.len > 0
      let report = st.stateReport(fe, """{"parts": ["compare"]}""")
      doAssert "slotA" in report and "shiftMs" in report, report
      st.agent(%*{"kind": "compare window", "compareOpen": false})
      doAssert not st.compareOpen
      st.agent(%*{"kind": "clear compare", "compareSlot": "both"})
      doAssert not st.compareA.filled and not st.compareB.filled
      st.agent(%*{"kind": "reference from record preview", "refFromRecord": {"aux": true,
        "trace": 1,
        "startMs": 0, "spanMs": 100}})
      st.agent(%*{"kind": "select", "traces": [t]})
      st.agent(%*{"kind": "headers shown", "inspect": ["trace headers", "trace samples"]})
      doAssert st.inspection.answer.traces.len == 1, "the Headers window's reader read nothing"
      st.agent(%*{"kind": "headers shown", "inspect": []})
      st.agent(%*{"kind": "open spectrum", "spectrumShow": toJson(FftShown)})
      doAssert st.spectra.len == 2 and st.spectra[1].spectrum.averaged == 1,
        "the agent's FFT window: " & $st.spectra.len
      st.agent(%*{"kind": "spectrum panel"})
      doAssert st.spectra[0].shown and st.spectra[0].spectrum.averaged > 0
      st.agent(%*{"kind": "spectrum display", "spectrum": 0, "spectrumShow": toJson(LiveShown),
        "frozen": true})
      doAssert st.spectra[0].frozen
      st.agent(%*{"kind": "spectrum cursor", "spectrum": st.spectra[1].id,
        "cursor": {"held": true, "x": 3, "y": 0}})
      doAssert st.spectra[1].cursor.held and st.spectra[1].cursor.x == 3, "the agent's cursor"
      # past the plot's bins and curves: within them, and the reply says so
      # (seen to fail with the words not logged: the reply said nothing)
      block clamped:
        var applied = false
        let answer = st.runCommand(fe, $(%*{"kind": "spectrum cursor",
          "spectrum": st.spectra[1].id, "cursor": {"held": true, "x": 99999, "y": 99}}), applied)
        template c: untyped = st.spectra[1].cursor
        doAssert applied and c.x == st.spectra[1].spectrum.raw.high and
          c.y == max(st.spectra[1].drawnCurves.high, 0), $c # (it draws none: all hidden)
        let done = parseJson(parseJson(answer)["content"][0]["text"].getStr)
        doAssert not done["ignored"].getBool and "bin 99999 is not on its frequency axis" in
          $done["messages"] and "curve 99 is not there" in $done["messages"], answer
      st.agent(%*{"kind": "step trace", "spectrum": st.spectra[1].id, "stepBy": 1})
      doAssert st.spectra[1].traces.len == 1 and st.spectra[1].traces != @[t] and
        st.spectra[1].traces[0] in st.selection.selected, "the agent's step: " &
        $st.spectra[1].traces
      block: # what the windows follow into the next record, as an agent reads it
        let seen = parseJson(parseJson(st.stateReport(fe,
          """{"parts": ["selection", "panels"]}"""))["content"][0]["text"].getStr)
        doAssert seen["selection"]["last"].getInt == 1, $seen["selection"]
        # none is looked for in the record they were selected in
        doAssert seen["panels"][0]["lastTraces"]["traces"].len == 0 and
          seen["panels"][0]["lastTraces"]["missing"].getStr == "", $seen["panels"][0]
      st.agent(%*{"kind": "close spectrum", "spectrum": st.spectra[1].id})
      doAssert st.spectra.len == 1
      var applied = false
      let retired = st.runCommand(fe, """{"kind":"open plot","plotView":"phase spectrum"}""",
        applied)
      doAssert not applied and st.plots.len == 0, retired
      st.agent(%*{"kind": "open plot", "plotView": "spectrogram"})
      doAssert st.plots.len == 1, "the agent's plot window: " & $st.plots.len
      st.agent(%*{"kind": "plot display", "plot": st.plots[0].id, "plotParams": {"windowMs": 64},
        "plotFrozen": true})
      doAssert st.plots[0].frozen and st.plots[0].params.windowMs == 64 and
        st.plots[0].params.overlap == AnalysisParams().overlap, $st.plots[0].params
      # the options of every kind, for the session
      for v in PlotViews:
        if v != avSpectrogram:
          st.agent(%*{"kind": "open plot", "plotView": $v, "plotTraces": [st.firstTrace,
            st.firstTrace + 1, st.firstTrace + 2,
            st.firstTrace + 3]})
        st.agent(%*{"kind": "plot display", "plot": st.plots[^1].id,
          "plotParams": toJson(PlotShown)})
        doAssert st.settings.plotOptions.applied(v, AnalysisParams()) == PlotShown.optionsOf(v)
          .applied(v, AnalysisParams()), "the agent's options of " & $v & " were not taken"
        if v == avVibrator:
          st.agent(%*{"kind": "plot display", "plot": st.plots[^1].id, "plotParams": {
            "forceHundredPct": PlotShown.forceHundredPct,
            "forceHundredWeighted": PlotShown.forceHundredWeighted, "forceHundredHow": $hhSweep}})
      doAssert st.plots.len == PlotViews.len, $st.plots.len
      # a vibrator signature's roles chosen by an agent: remembered for the session only
      st.agent(%*{"kind": "open plot", "plotView": "vibrator signature",
        "plotTraces": [st.firstTrace, st.firstTrace + 1, st.firstTrace + 2,
        st.firstTrace + 3]})
      st.agent(%*{"kind": "plot display", "plot": st.plots[^1].id,
        "plotParams": {"roles": {"mass": 3, "baseplate": 2}}})
      doAssert st.plots[^1].params.roles.mass == 3
      for w in st.plots: st.agent(%*{"kind": "close plot", "plot": w.id})
      st.agent(%*{"kind": "open plot", "plotView": "spectrogram"})
      doAssert st.plots[0].params.windowMs == 64, "a new window opens with the agent's options"
      st.agent(%*{"kind": "plot cursor", "plot": st.plots[0].id, "plotCursor": {"held": true,
        "x": 2, "y": 3}})
      doAssert st.plots[0].cursor == PlotCursor(held: true, x: 2, y: 3)
      st.agent(%*{"kind": "close plot", "plot": st.plots[0].id})
      doAssert st.plots.len == 0
      st.agentLevel = alChange
      st.agent(%*{"kind": "edit traces", "edit": "killed"})
      st.agent(%*{"kind": "own filter", "edited": [st.firstTrace], "on": true,
        "filterPlace": "after", "processing": {"band": "band-pass", "f1": 10.0, "f2": 12.0,
        "f3": 55.0, "f4": 60.0}})
      # Seen to fail with the command unchecked (ckOwnFilter a no-op): the
      # trace had no filter and undo did not name it.
      let trace = st.firstTrace - st.sessions[0].base
      let set = st.ownAt(st.sessions[0].path, trace)
      doAssert set.has and set.filter.place == fpAfter and set.filter.spec.f2 == 12.0,
        "the agent's filter was not set"
      doAssert st.editsOf(0).undoText == "trace " & $(trace + 1) & " filtered",
        st.editsOf(0).undoText
      st.agent(%*{"kind": "undo edit"})
      doAssert not st.ownAt(st.sessions[0].path, trace).has, "undo did not take the filter away"
      st.agent(%*{"kind": "redo edit"})
      doAssert st.ownAt(st.sessions[0].path, trace).has, "redo did not put the filter back"
      st.agent(%*{"kind": "time shift", "edited": [st.firstTrace], "ms": 7.0})
      doAssert st.editsOf(0).shiftOf(trace) == 8.0, "7 ms was not snapped to 8"
      var shifted = ""
      for e in st.log:
        if "Shifted" in e.text: shifted = e.text
      doAssert "Shifted 1 trace by 8 ms." in shifted, shifted
      st.agent(%*{"kind": "time shift", "edited": [st.firstTrace]})
      doAssert st.editsOf(0).shiftOf(trace) == 0.0, "an absent shift did not clear"
      st.agent(%*{"kind": "list file memory"})
      st.agent(%*{"kind": "look at records database"})
      let held = parseJson(parseJson(st.stateReport(fe, """{"parts": ["memory"]}"""))[
        "content"][0]["text"].getStr)["memory"]["database"]
      doAssert held["counted"].getBool and held["bytes"].getInt > 0, $held
      st.flushFiles()
      doAssert st.remembered(dir) == 0, "the agent's edits are remembered: " & dumpRows(dir)
      st.agent(%*{"kind": "clear edits"})
      st.agentLevel = alKeep
      st.agent(%*{"kind": "clear selection"})
      st.agent(%*{"kind": "hover", "trace": -1})
      let firstShown = st.firstTrace + st.panel(MainPanel).shown[0]
      st.agent(%*{"kind": "open plot", "plotView": "spectrogram"})
      doAssert st.plots[0].traces == @[firstShown],
        "the agent's Spectrogram must open on the first shown trace without a selection"
      st.agent(%*{"kind": "close plot", "plot": st.plots[0].id})
      # Before the file is loaded: the choice is kept, and taken back. Seen to fail
      # when this stood after the join, which loads the file and refuses the choice.
      st.agent(%*{"kind": "choose crs", "crsChoice": {"path": sps.s, "code": "EPSG:4267",
        "byHand": true}})
      var system = CrsDef()
      when HaveCoords:
        doAssert st.settle(st.crsChoices.chosenFor(sps.s, system)) and
          system.code == "EPSG:4267", "the agent's choice of a system was not kept"
      st.agent(%*{"kind": "choose crs", "crsChoice": {"path": sps.s, "byHand": false}})
      doAssert not st.crsChoices.chosenFor(sps.s, system), "the choice was not taken back"
      block csvSurveyRequests:
        let csv = fx.dir / "stations.csv"
        writeFile(csv, "line,point,x,y\n1,1,100,200\n")
        const refusal = "A survey must use SPS or SEG P1 files, so CSV tables cannot be read as a survey."
        for (name, field) in [("join geometry", "joinFiles"), ("read survey units", "unitsOf")]:
          var request = %*{"kind": name}
          request[field] = %*[{"path": sps.s, "kind": "SPS"}, {"path": csv, "kind": "SPS"}]
          var applied = false
          let reply = parseJson(st.runCommand(fe, $request, applied))
          doAssert applied and reply["isError"].getBool, name & " accepted a CSV survey"
          let answer = parseJson(reply["content"][0]["text"].getStr)
          doAssert answer["messages"].len == 1 and
            answer["messages"][0]["text"].getStr == refusal, $answer
          doAssert st.jobs.active.len == 0 and st.joinUnderWay.job == NoJob, name & " started a job"
          # The CSV table kind is no more: a request that names it is not taken.
          request[field] = %*[{"path": sps.s, "kind": "SPS"}, {"path": csv, "kind": "CSV table"}]
          applied = false
          let named = parseJson(st.runCommand(fe, $request, applied))
          doAssert not applied and named["isError"].getBool and
            "is not one of \"SPS\", \"SEG P1\"" in named["content"][0]["text"].getStr, $named
          doAssert st.jobs.active.len == 0 and st.joinUnderWay.job == NoJob, name & " started a job"
      st.agent(%*{"kind": "join geometry", "joinFiles": [{"path": sps.s, "kind": "SPS"},
        {"path": sps.r, "kind": "SPS"}, {"path": sps.x, "kind": "SPS"}]})
      st.agent(%*{"kind": "select unmatched"})
      st.agent(%*{"kind": "read survey units", "unitsOf": [{"path": sps.s, "kind": "SPS"}]})
      doAssert st.surveyHead(sps.s) >= 0 and st.heads[st.surveyHead(sps.s)].done
      st.agent(%*{"kind": "choose unit", "unitChoice": {"survey": [sps.s, sps.r], "unit": "metres",
        "byHand": true}})
      var chosen = suNotGiven
      doAssert st.unitChoices.chosenFor([sps.r, sps.s], chosen) and chosen == suMetres
      # The file is loaded: the same command is refused with the lock sentence.
      let lockedAt = st.log.nextSerial
      st.agent(%*{"kind": "choose crs", "crsChoice": {"path": sps.s, "code": "EPSG:4267",
        "byHand": true}})
      let lockedWant = "The coordinate system of " & sps.s.extractFilename &
        " cannot be changed while the survey is loaded: clear the survey " &
        "(Project > Survey > Clear survey), choose the system, then load the survey files again."
      var locked = ""
      for e in st.log.since(lockedAt):
        if e.source == "project" and sps.s.extractFilename in e.text: locked = e.text
      doAssert locked == lockedWant, locked
      doAssert not st.crsChoices.chosenFor(sps.s, system), "a refused choice was stored"
      st.agent(%*{"kind": "load survey", "paths": [sps.s, sps.r, sps.x]})
      doAssert st.survey.layers.len >= 3, $st.survey.layers.len
      var layer = NoSurveyLayer
      for l in st.survey.layers:
        if l.origin == loSurveyFile and l.points[prReceiver].len > 0: layer = l.id
      let point = PointRef(layer: layer, role: prReceiver, point: 0)
      st.agent(%*{"kind": "map view", "mapView": {"perPixel": st.map.view.perPixel / 2}})
      st.agent(%*{"kind": "map back"})
      st.agent(%*{"kind": "map layer", "mapLayer": toJson(st.survey.layers[
        st.survey.find(layer)].keyOf(prReceiver)), "shown": false})
      st.agent(%*{"kind": "select points", "points": [toJson(point)]})
      # no shot log is loaded here: the command clears the rows chosen, which is what it does
      st.agent(%*{"kind": "select shot log rows", "shotRows": [1],
        "shotTraces": true})
      st.agent(%*{"kind": "hover points", "points": [toJson(point)]})
      st.agent(%*{"kind": "show points' record", "points": [toJson(point)]})
      st.agent(%*{"kind": "unload survey", "layer": int(layer)})
      let job = st.jobs.list[^1].id
      st.agent(%*{"kind": "reorder job", "reordered": int(job), "position": 0})
      st.agent(%*{"kind": "cancel job", "job": int(job)})
      st.agent(%*{"kind": "remove job", "job": int(job)})
      st.agent(%*{"kind": "stop reading"})
      st.agent(%*{"kind": "retry"})
      st.agent(%*{"kind": "retry", "panel": 0}) # the folder's listing
      st.agent(%*{"kind": "prepare", "path": third})
      st.agent(%*{"kind": "show file", "path": third})
      doAssert st.sessions.anyIt(it.path == third)
      # the Aux window's own display and header, given to its panel
      st.agent(%*{"kind": "aux window"})
      doAssert st.settle(st.auxIndex >= 0)
      let auxPanel = int(st.panels[st.auxIndex].id)
      var auxDisplay = toJson(Everything)
      for key in ["mode", "firstBreaks", "breakModel", "breakPickColour", "breakModelColour",
          "breakSize", "breakShowPicks", "breakShowModel", "breakShowWeak", "breakPickOn"]:
        auxDisplay.delete(key)
      auxDisplay["gain"] = %"fixed"
      st.agent(%*{"kind": "display", "panel": auxPanel, "display": auxDisplay})
      st.agent(%*{"kind": "display header", "panel": auxPanel, "header": toJson(Header)})
      # Fixed, with no amplitude yet: it takes one from the data shown
      st.agent(%*{"kind": "display", "display": {"gain": "fixed", "fixedClip": nil}})
      let shown = st.panel(MainPanel).layers[0].display
      doAssert shown.breakModel == Everything.breakModel, "partial display lost the model"
      doAssert shown.gain == dgFixed and shown.fixedClip > 0, "no amplitude from the data"
      doAssert shown.mode == Everything.mode and shown.overlap == Everything.overlap,
        "what is shown is the agent's"
      st.agent(%*{"kind": "reopen", "reopenPath": third, "openChoice": {"verifyAll": true}})
      doAssert st.settle(st.sessions.anyIt(it.path == third and
        it.facts.opened.choice.verifyAll)), "not reopened"
      # an auxiliary position marked for correlation at change: shown for the session, not kept
      st.agentLevel = alChange
      st.agent(%*{"kind": "file aux mark", "auxFile": third, "auxPosition": 1,
        "auxMarked": "yes", "auxShiftMs": 500.0})
      doAssert st.editsAt(third).auxMarks == @[AuxMarkEntry(position: 1, marked: true,
        ms: 500.0)] and st.editsAt(third).keptAuxMarks.len == 0, "the agent's mark was not taken"
      st.agent(%*{"kind": "file aux mark", "auxFile": third, "auxPosition": 1,
        "auxMarked": "forget"})
      doAssert st.editsAt(third).auxMarks.len == 0
      st.agentLevel = alKeep
      # seismic stays on above (the spectrum is of a trace shown); off here,
      # while a file is shown, so the choice is seen to change and not be saved
      st.agent(%*{"kind": "trace filter", "filter": {"seismic": false, "auxiliary": true,
        "templateOnly": true}})
      st.agent(%*{"kind": "close", "file": int(st.sessions[0].id)})
      st.agent(%*{"kind": "subfolders", "subfolders": true}) # for the session only
      st.agent(%*{"kind": "treat as", "treatPath": third, "treatKind": "shot"})
      doAssert st.treatOf(third).kind == some(rkShotGather), "the agent's kind was not taken"
      # read back from the state in the command's words, and that it is set
      proc treated(st: AppState): JsonNode =
        result = newJNull()
        let answer = st.stateReport(fe, """{"parts": ["fileList"]}""")
        for e in parseJson(parseJson(answer)["content"][0]["text"].getStr)["fileList"]["entries"]:
          if e["path"].getStr == third: result = e["treated"]
      let back = st.treated
      doAssert back["recording"].getStr == "shot" and back["forced"]["recording"].getBool and
        not back["forced"]["grouping"].getBool and back.hasKey("sort") and
        not back["pending"]["recording"].getBool and back["pending"].hasKey("sort"), $back
      st.agent(%*{"kind": "treat as", "treatPath": third, "treatKind": "automatic"})
      doAssert not st.treatOf(third).isSet
      doAssert not st.treated["forced"]["recording"].getBool, $st.treated
      st.agent(%*{"kind": "clear survey"}) # in memory only (ignored here: none is imported)
      # no relation records are loaded, and vibrator QC is not configured, so each
      # is ignored and starts no run. Counted in `given`.
      st.agent(%*{"kind": "run missing traces"}) # no X records: ignored, no run
      st.agent(%*{"kind": "run vibrator qc",
        "vibFolder": agentDir}) # not configured: ignored, no run
      doAssert st.folderRun(frMissing).stage == rsNone and
        st.folderRun(frVibrator).stage == rsNone,
        "an ignored run started: missing " & $st.folderRun(frMissing).stage &
        ", vibrator " & $st.folderRun(frVibrator).stage
      # keep-class kinds the door offers. No shot log is loaded and no project is
      # open, so each is ignored and changes no setting. Counted in `given`.
      st.agent(%*{"kind": "project folder", "folderAction": "add", "folderPath": agentDir})
      st.agent(%*{"kind": "backup database"}) # no project: ignored, nothing written
      st.agent(%*{"kind": "import database"}) # no project: ignored, nothing written
      st.agent(%*{"kind": "add job counts"}) # no project: ignored, nothing written
      st.agent(%*{"kind": "clear job counts"}) # no project: ignored, nothing written
      st.agent(%*{"kind": "job switches"}) # no project: ignored, nothing chosen
      st.agent(%*{"kind": "project crs"})
      st.agent(%*{"kind": "vibrator profile", "vibProfile": {"harmonics": 7}})
      st.agent(%*{"kind": "vibrator weights", "vibWeights": {"holdDownKg": 1000}})
      st.agent(%*{"kind": "shot log layout"})
      st.agent(%*{"kind": "clear shot log"})
      st.agent(%*{"kind": "edit shot log cell", "logRow": 0, "logCol": 0, "logCell": "x"})
      st.agent(%*{"kind": "undo shot log edit"})
      st.agent(%*{"kind": "redo shot log edit"})
      st.agent(%*{"kind": "close project"})
      st.agent(%*{"kind": "open project", "projectPath": fx.dir / "the agent's job"})
      doAssert st.inProject and st.settings.lastProject == fx.dir / "the agent's job"
      # with a project open the project keeps both, and its references: no ask
      st.agent(%*{"kind": "store reference"})
      st.agent(%*{"kind": "generate reference"})
      st.agent(%*{"kind": "reference from record"})
      st.agent(%*{"kind": "delete reference"})
      st.agent(%*{"kind": "rename reference"})
      st.agent(%*{"kind": "update survey"})
      st.agent(%*{"kind": "import survey again"})
      st.agent(%*{"kind": "import shot log", "logPath": currentSourcePath().parentDir.parentDir /
        "samples" / "land" / "shotlog.csv"})
      st.agent(%*{"kind": "project aux mark", "auxPosition": 2, "auxMarked": "yes",
        "auxShiftMs": 40.0})
      doAssert st.project.doc.auxMarks == @[AuxMarkEntry(position: 2, marked: true, ms: 40.0)]
      st.agent(%*{"kind": "project aux mark", "auxPosition": 2, "auxMarked": "forget"})
      doAssert st.project.doc.auxMarks.len == 0
      # a station move: kept for this run with no project; its own header position is read
      st.agent(%*{"kind": "station move", "moveLine": 100, "movePoint": 101, "moveIndex": 1,
        "moveX": 7000.0, "moveY": 1.0, "moveNote": "moved"})
      doAssert st.project.doc.stationMoves.len == 1
      st.agent(%*{"kind": "station move", "moveLine": 100, "movePoint": 101, "moveIndex": 1,
        "moveForget": true})
      doAssert st.project.doc.stationMoves.len == 0
      # a sensor: kept for this run with no project
      st.agent(%*{"kind": "sensor", "sensorComponent": 2, "sensorValue": 2.032,
        "sensorUnit": "V/(in/s)"})
      doAssert st.project.doc.sensors.len == 1 and st.project.doc.sensors[0].value == 2.032
      st.agent(%*{"kind": "sensor", "sensorComponent": 2, "sensorForget": true})
      doAssert st.project.doc.sensors.len == 0
      # a geophone's constants, on the traces that name no component; the read gives the
      # command's own fields
      st.agent(%*{"kind": "sensor", "sensorComponent": 0, "sensorNaturalHz": 10.0,
        "sensorDamping": 0.7})
      let read = parseJson(parseJson(st.stateReport(fe, """{"parts":["project"]}"""))[
        "content"][0]["text"].getStr)["project"]
      doAssert read["sensors"] == %*[{"sensorComponent": 0, "sensorNaturalHz": 10.0,
        "sensorDamping": 0.7}], $read["sensors"]
      st.agent(%*{"kind": "sensor", "sensorComponent": 0, "sensorClearNaturalHz": true})
      st.agent(%*{"kind": "sensor", "sensorComponent": 0, "sensorClearDamping": true})
      doAssert st.project.doc.sensors.len == 0
      st.agent(%*{"kind": "own position", "ownTrace": 0})
      # a pick verdict is kept in the records database, not the settings: refused here, where
      # the panel shows no record
      st.agent(%*{"kind": "pick verdict", "panel": 1, "trace": 0, "verdict": "good",
        "reason": "a clear break"})
      doAssert "Ignored \"pick verdict\": no record is shown" in st.log[st.log.len - 1].text,
        st.log[st.log.len - 1].text
      st.agent(%*{"kind": "vendor map", "vendorMap": "none"})
      st.agent(%*{"kind": "vendor map", "vendorMap": "automatic"})
      st.agent(%*{"kind": "name pattern", "patternAction": "choose",
        "namePattern": {"name": ""}}) # (no pattern chosen: files are named as today)
      st.agent(%*{"kind": "output text", "textAction": "save", "textTemplate":
        {"name": "Agent", "encoding": "ascii", "lines": ["C 1 {stem}", "C 2"]}})
      doAssert st.project.doc.outputTexts.len == 1 and
        st.project.doc.outputTexts[0].encoding == teAscii and
        st.project.doc.outputTexts[0].lines == @["C 1 {stem}", "C 2"]
      st.agent(%*{"kind": "output text", "textAction": "choose", "textTemplate": {"name": "agent"}})
      doAssert st.project.doc.outputText == "Agent"
      st.agent(%*{"kind": "output text", "textAction": "save", "textTemplate":
        {"name": "Bad", "lines": ["{nope}"]}}) # refused as the window's command is
      doAssert st.project.doc.outputTexts.len == 1
      st.agent(%*{"kind": "output text", "textAction": "delete", "textTemplate": {"name": "AGENT"}})
      doAssert st.project.doc.outputTexts.len == 0 and st.project.doc.outputText == ""
      st.agent(%*{"kind": "output binary", "binaryAction": "save", "binarySet":
        {"name": "Agent", "entries": [{"field": "jobId", "value": "7"},
          {"field": "sweepLength", "value": "10000"}]}})
      doAssert st.project.doc.outputBinaries.len == 1 and
        st.project.doc.outputBinaries[0].entries.len == 2 and
        st.project.doc.outputBinaries[0].entries[0].field == "jobId"
      st.agent(%*{"kind": "output binary", "binaryAction": "choose", "binarySet":
        {"name": "agent"}})
      doAssert st.project.doc.outputBinary == "Agent"
      st.agent(%*{"kind": "output binary", "binaryAction": "save", "binarySet":
        {"name": "Bad", "entries": [{"field": "sampleInterval", "value": "1"}]}})
      doAssert st.project.doc.outputBinaries.len == 1 # refused as the window's command is
      st.agent(%*{"kind": "output binary", "binaryAction": "delete", "binarySet":
        {"name": "AGENT"}})
      doAssert st.project.doc.outputBinaries.len == 0 and st.project.doc.outputBinary == ""
      st.agent(%*{"kind": "qc limits", "qcSetTolerance": true, "qcPositionTolerance": 12.5,
        "qcSetSnr": true, "qcMinSnrDb": 4.5})
      let project = parseJson(parseJson(st.stateReport(fe, """{"parts":["project"]}"""))[
        "content"][0]["text"].getStr)["project"]
      doAssert project["qcLimits"]["snrStored"].getBool and
        project["qcLimits"]["qcMinSnrDb"].getFloat == 4.5 and
        project["qcLimits"]["qcPositionTolerance"].getFloat == 12.5
      st.agent(%*{"kind": "close project"})
      st.agent(%*{"kind": "reload vendor maps"})
      st.agent(%*{"kind": "open pair"}) # (the panel shows no signature file: ignored, in words)
      # an underlay an agent adds is for the session (a file that is not there: refused, in words)
      st.agent(%*{"kind": "underlay", "underlayDo": "add", "underlayFile": dir / "none.tif"})
      # a component number alone names no sensor: refused, in words
      let serial = st.log.nextSerial
      st.agent(%*{"kind": "receiver gather", "gatherLine": 100, "gatherPoint": 105,
        "gatherComponent": 1})
      var noSensor = false
      for e in st.log.since(serial): noSensor = noSensor or GatherNoSensor in e.text
      doAssert noSensor, "a component number alone was not refused"
      # (no seismic file is listed here: ignored, in words)
      st.agent(%*{"kind": "receiver gather", "gatherLine": 100, "gatherPoint": 105,
        "gatherComponent": 1, "gatherKind": "hydrophone"})
      st.agent(%*{"kind": "cmp gather", "cmpInline": 1, "cmpCrossline": 1})
      st.agent(%*{"kind": "trace rule", "ruleLine": 1001, "rulePoint": 101, "ruleIndex": 1,
        "ruleComponent": 12, "ruleKind": "killed", "ruleOn": true, "ruleFrom": 1772323230})
      st.agent(%*{"kind": "trace rule", "ruleLine": 1001, "rulePoint": 101, "ruleIndex": 1,
        "ruleComponent": 12, "ruleKind": "filter", "ruleOn": true, "ruleFrom": 1772323230,
        "ruleProcessing": {"band": "band-pass", "f1": 5, "f2": 10, "f3": 50, "f4": 70},
        "rulePlace": "instead"})
      doAssert st.project.doc.traceRules.len == 2 and st.project.doc.traceRules.holds(
        StationKey(line: 1001, point: 101, index: 1), 12, rkFilter, 1772323230.0)
      doAssert st.project.doc.traceRules.inForce(StationKey(line: 1001, point: 101, index: 1), 12,
        rkFilter, 1772323230.0).get.filter.place == fpInstead
      st.agent(%*{"kind": "window settings", "window": "files", "windowPatch": {"order":
        {"column": "size", "descending": true}}})
      doAssert st.windows.files.order.get.column == fscSize and
        st.windows.files.order.get.descending,
        "window settings did not change the Files sort"
      st.agent(%*{"kind": "window settings", "window": "files",
        "windowPatch": {"filter": "shot"}})
      doAssert st.windows.files.filter == "shot" and st.windows.files.order.get.column == fscSize,
        "a filter-only window setting changed the sort or was not taken"
      st.useLiveAgentLevel(alKeep)
      st.agent(%*{"kind": "map filters", "mapFilters": ["noisy", "killed"]})
      st.agent(%*{"kind": "map options", "mapOptions": {
        "spreadTemplate": {"shape": "box", "lines": 3, "channels": 44,
          "inlineHalf": 1800.0, "crosslineHalf": 700.0},
        "fold": {"layer": "difference", "stored": true, "along": 20.0, "across": 40.0,
          "offsets": "0, 10, 20", "offsetClass": 2, "sectors": 4},
        "colourBy": "faults", "colourSide": "sources", "colourComponent": "vertical",
        "folderShots": false}})
      # Before adding the Mean SNR choice, map options refused it.
      st.agent(%*{"kind": "map options", "mapOptions": {"colourBy": "mean SNR"}})
      let mapState = parseJson(parseJson(st.stateReport(fe, """{"parts":["map","mapOptions"]}"""))[
        "content"][0]["text"].getStr)
      doAssert mapState["map"]["colourBy"] == %*{"kind": "mean SNR", "side": "sources",
        "component": "vertical"}, "state did not return the Mean SNR selection"
      var choice = false
      for option in mapState["mapOptions"]["options"]:
        if option["id"].getStr == "map.colour.by":
          choice = option["value"].getStr == "mean SNR" and
            "\"mean SNR\"" in option["change"].getStr
      doAssert choice, "map options did not describe Mean SNR"
      st.agent(%*{"kind": "noise options", "noiseOptions": {"choice": "radius", "edgeMs": 85,
        "radius": 50}})
      st.agent(%*{"kind": "headers options", "headersOptions": {"tab": "Trace table",
        "traceTab": "Data", "followPointer": false, "asDisplayed": true,
        "columns": ["Description", "Offset"], "tableFields": ["keys.channel"],
        "tableScope": "file"}})
      st.agent(%*{"kind": "shot log options", "shotLogOptions": {"followPlot": true}})
      st.agent(%*{"kind": "follow latest", "followLatest": true})
      st.agent(%*{"kind": "component colours", "componentColours": {"vertical": "#ff0000"}})
      st.agent(%*{"kind": "report options", "reportWindow": "missing",
        "reportOptions": {"folder": agentDir, "subfolders": true, "untold": "receiver"}})
      st.agent(%*{"kind": "report options", "reportWindow": "quality",
        "reportOptions": {"folder": agentDir, "subfolders": true, "untold": "shot"}})
      doAssert st.settings.map.filters == {mfNoisy, mfKilled}
      doAssert st.settings.missing.folder == agentDir and st.settings.missing.subfolders and
        st.settings.missing.untold == ukReceiver
      doAssert st.settings.quality.folder == agentDir and st.settings.quality.subfolders and
        st.settings.quality.untold == ukShot
      # trace quality over the agent's folder, which exists: a job the helper waits
      # for. It writes no setting and stores no job counts. The other two runs are
      # ignored above (no relation records; vibrator QC is not configured).
      let countsBefore = storedJobMark(dir)
      doAssert countsBefore.countLines >= 2,
        "the project's stored job counts were not read: " & countsBefore
      st.agent(%*{"kind": "run trace quality"})
      doAssert st.folderRun(frQuality).stage == rsDone and
        st.folderRun(frQuality).folder == agentDir,
        "the trace quality run did not end over the agent's folder: " &
        $st.folderRun(frQuality).stage & " " & st.folderRun(frQuality).folder
      let receiverReport = QualitySink(st.folderRun(frQuality).sink).result.receivers
      doAssert receiverReport.stations.len > 0,
        "the trace quality run returned no receiver stations"
      let countsAfter = storedJobMark(dir)
      doAssert countsAfter == countsBefore,
        "the trace quality run stored job counts: " & countsBefore & " -> " & countsAfter
      doAssert given == Offered, "not given: " & $(Offered - given)
      let session = flat(st.settings)
      let kept = flat(st.keptSettings)
      for path, was in before:
        if path in KeepReached:
          doAssert kept[path] != was and session[path] != was,
            "the agent's \"" & reachedBy(path) & "\" did not keep " & path
        else:
          doAssert kept[path] == was, "the agent's \"" & reachedBy(path) & "\" reached " & path &
            ", which is saved: " & was & " -> " & kept[path]
          if reachedBy(path).len == 0:
            doAssert session[path] == was, "an agent changed " & path & " for the session (" &
              was & " -> " & session[path] & "): say so in `Reached`"
          else:
            doAssert session[path] != was, "the agent's \"" & reachedBy(path) & "\" did not " &
              "change " & path & " for the session: this test does not show it is not saved"
      doAssert theirs in st.settings.recentFiles and agentDir in st.settings.recentFolders,
        "the recent lists of the session hold what the agent opened"
      doAssert st.log.has("Opened shot.sgy")
      st.flushFiles()
      let persisted = readFile(dir / SettingsFileName)
      doAssert persisted != saved, "the keep-level option commands did not save settings"
      doAssert flat(loadSettings(dir / SettingsFileName).settings) == kept,
        "the settings file did not save exactly the kept settings"
      st.shutdown()
      doAssert readFile(dir / SettingsFileName) == persisted,
        "the settings file changed at the end"
      doAssert rowsWithEdits(dir).len == 0, "the agent's edits are remembered after the quit: " &
        dumpRows(dir)
      let again = appIn(dir)
      doAssert flat(again.settings) == kept,
        "a restart did not read the keep-level option values"

    block throughAWindowTheyAreSaved:
      var st = appIn(dir)
      let before = flat(st.keptSettings)
      var windowSettings = st.settings
      windowSettings.noise.choice = ncTime
      windowSettings.noise.edgeMs = 120
      windowSettings.noise.radius = 100
      windowSettings.headers = HeadersView(tab: htTrace, followPointer: true,
        columns: {hcDescription, hcName}, tableFields: @["keys.record"])
      # A class pick clears the sector, so the window's sector is not left at 0.
      windowSettings.map = MapOptions(foldLayer: true, foldActual: true, foldSector: 1)
      windowSettings.files.followLatest = false
      windowSettings.shotLog.followPlot = false
      windowSettings.componentColours = DefaultComponentColours
      st.apply Command(kind: ckSettings, settings: windowSettings)
      st.apply Command(kind: ckBrowse, paths: @[agentDir], showFirst: true)
      doAssert st.settle(st.sessions.len == 1 and busy(st, fe).len == 0)
      st.apply Command(kind: ckView, panel: MainPanel, view: Plot)
      st.apply Command(kind: ckOpen, paths: @[other])
      doAssert st.settle(st.sessions.len == 2)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: Everything)
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Mine")
      st.apply Command(kind: ckTheme, theme: "nord")
      st.apply Command(kind: ckUiSize, uiSize: ui150)
      st.apply Command(kind: ckIdleDraw, idleDraw: false)
      st.apply Command(kind: ckHeader, panel: MainPanel, header: Header)
      st.apply Command(kind: ckAuxWindow, onScreen: true)
      var auxShown = Everything
      auxShown.gain = dgFixed
      st.apply Command(kind: ckDisplay, panel: st.panels[st.auxIndex].id, display: auxShown)
      st.apply Command(kind: ckHeader, panel: st.panels[st.auxIndex].id, header: Header)
      st.apply Command(kind: ckSort, panel: MainPanel, order: Keys)
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: Filters)
      st.apply Command(kind: ckSpectrum, spectrumOf: MainPanel,
        spectrumTraces: @[st.firstTrace], spectrumShow: FftShown)
      st.apply Command(kind: ckSpectrumDisplay, spectrum: LiveSpectrum, spectrumShow: LiveShown)
      for v in PlotViews:
        st.apply Command(kind: ckOpenPlot, plotView: v, plotTraces: @[st.firstTrace,
          st.firstTrace + 1, st.firstTrace + 2, st.firstTrace + 3])
        var params = PlotShown
        if v == avVibrator:
          params.forceHundredHow = hhSweep
          params.forceHundredWeightedOrigin = HundredOrigin(how: hhSweep)
        st.apply Command(kind: ckPlotDisplay, plot: st.plots[^1].id, plotParams: params)
      st.apply Command(kind: ckOpenPlot, plotView: avVibrator, plotTraces: @[st.firstTrace,
        st.firstTrace + 1, st.firstTrace + 2, st.firstTrace + 3])
      var swapped = st.plots[^1].params
      swap(swapped.roles.mass, swapped.roles.baseplate)
      st.apply Command(kind: ckPlotDisplay, plot: st.plots[^1].id, plotParams: swapped)
      st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "window pilot",
        trace: st.firstTrace, fromMs: 0, toMs: -1))
      doAssert st.settle(st.references.entries.len >= 1 and busy(st, fe).len == 0),
        "the window's reference was not stored"
      st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
      st.apply Command(kind: ckSubfolders, subfolders: true)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "my job", dataFolders: @[agentDir])
      doAssert st.settle(st.inProject and busy(st, fe).len == 0)
      var d = st.panel(MainPanel).layers[0].display
      d.gain = dgFixed
      d.fixedClip = NaN
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.panel(MainPanel).layers[0].display.fixedClip > 0)
      st.apply Command(kind: ckFilter, panel: MainPanel,
        filter: TraceFilter(seismic: false, auxiliary: true,
          templateOnly: true))
      let kept = flat(st.keptSettings)
      for path, was in before:
        if reachedBy(path).len > 0:
          doAssert kept[path] != was, "a window's change of " & path & " was not kept"
      doAssert kept == flat(st.settings), "what a window changed is what is kept"
      st.shutdown()
      let again = appIn(dir)
      doAssert flat(again.settings) == kept, "a restart did not read what the window changed"
      doAssert again.settings.recentFiles[0..1] == @[other, theirs]

    block aWindowAfterAnAgent:
      var st = appIn(dir)
      let user = st.keptSettings
      st.apply Command(kind: ckOpen, paths: @[mine])
      doAssert st.settle(st.sessions.len == 1)
      st.apply Command(kind: ckView, panel: MainPanel, view: Plot)
      st.agent(%*{"kind": "display", "display": {"gain": "normalized", "mode": "density"}})
      st.agent(%*{"kind": "sort", "order": [{"field": "FFID"}]})
      st.agent(%*{"kind": "open", "paths": [fx.longSpreadSegy()]})
      doAssert st.settings.plot.display.gain == dgNormalized
      # the user, in the strip: another mode, on the display shown
      var d = st.panel(MainPanel).layers[0].display
      d.mode = dmWiggle
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.keptSettings.plot.display.mode == dmWiggle
      doAssert st.keptSettings.plot.display.gain == user.plot.display.gain,
        "the user's new mode kept the agent's gain: " & $st.keptSettings.plot.display.gain
      doAssert st.settings.plot.display.gain == dgNormalized, "the session keeps the agent's"
      # the status bar's fields, as the bar's menu sends them
      var s = st.settings
      s.readout = @[rfTime, rfAmplitude]
      st.apply Command(kind: ckSettings, settings: s)
      doAssert st.keptSettings.readout == @[rfTime, rfAmplitude]
      doAssert st.keptSettings.plot.order == user.plot.order,
        "the user's status bar fields kept the agent's sort: " & $st.keptSettings.plot.order
      doAssert fx.longSpreadSegy() notin st.keptSettings.recentFiles
      # File > Open recent > Clear
      s = st.settings
      s.recentFiles.setLen 0
      s.recentFolders.setLen 0
      st.apply Command(kind: ckSettings, settings: s)
      doAssert st.keptSettings.recentFiles.len == 0 and st.keptSettings.recentFolders.len == 0
      # the windows' arrangement, the project's: an agent's is not saved, the user's is
      let field = fx.dir / "layout field"
      createDir(field)
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "layout job",
        dataFolders: @[field])
      doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project did not open"
      let file = st.project.dir / ProjectLayoutName
      st.apply Command(origin: coAgent, kind: ckLayout, arrangement: "[Window][Agent]")
      st.flushFiles()
      if fileExists(file):
        doAssert "Agent" notin readFile(file), "an agent's arrangement was saved"
      st.apply Command(kind: ckLayout, arrangement: "[Window][Mine]")
      st.flushFiles()
      let layout = readFile(file)
      doAssert "Mine" in layout and "Agent" notin layout, layout
      st.shutdown()
      let again = appIn(dir)
      doAssert again.settings.plot.display.mode == dmWiggle and
        again.settings.plot.display.gain == user.plot.display.gain
      doAssert again.settings.readout == @[rfTime, rfAmplitude]
    block aReopenOfNoFile:
      # Seen to fail: "nope.sgy is opened again" was logged (the line is written
      # in `reopenWith` before the open), and the choice kept for the path that
      # is no file. The open job decides: a file that cannot be
      # opened gives one failure message and keeps no choice; a file that exists
      # outside the file list is opened (with a pre-check of the list, "was
      # opened" failed).
      var st = appIn(dir)
      st.apply Command(kind: ckOpen, paths: @[mine])
      doAssert st.settle(st.sessions.len == 1)
      let missing = agentDir / "nope.sgy"
      var applied = false
      let answer = st.runCommand(fe, $(%*{"kind": "reopen", "reopenPath": missing,
        "openChoice": toJson(OpenChoice(verifyAll: true))}), applied)
      doAssert applied, answer
      doAssert st.settle(busy(st, fe).len == 0), $busy(st, fe)
      var failures = 0
      for e in st.log:
        if "Cannot open " & missing in e.text: inc failures
      doAssert failures == 1, "the failure was said " & $failures & " times"
      doAssert not st.log.has("is opened again"), "said opened again before the open"
      doAssert st.openChoiceOf(canonical(missing)).isDefault, "a choice kept for no file"
      doAssert st.sessions.len == 1 and st.sessions[0].path == canonical(mine)
      let outside = agentDir / "outside.sgy"
      copyFile(mine, outside)
      discard st.runCommand(fe, $(%*{"kind": "reopen", "reopenPath": outside,
        "openChoice": toJson(OpenChoice(verifyAll: true))}), applied)
      doAssert st.settle(st.sessions.len >= 1 and
        st.sessions.anyIt(it.path == canonical(outside) and it.facts.opened.choice.verifyAll)),
        "a file outside the file list was not opened"
      st.shutdown()

    block aTableAskedBeyondTheLimits:
      # Seen to fail: rows at 9223372036854775000 raised OverflowDefect in the
      # Headers reader (the program ended), and 8000 columns were taken. The
      # rows are clamped to what an int32 holds and to MaxTableRows, and a table
      # of more than MaxTableColumns columns is refused, with the words said.
      var st = appIn(dir)
      st.apply Command(kind: ckOpen, paths: @[mine])
      doAssert st.settle(st.sessions.len == 1)
      var applied = false
      var view = toJson(TableView(fields: @["keys.channel"], scope: tsFile, rows: 0 .. 0))
      view["rows"]["a"] = newJInt(9223372036854775000'i64)
      view["rows"]["b"] = newJInt(9223372036854775000'i64)
      discard st.runCommand(fe, $(%*{"kind": "headers shown", "inspect": ["trace table"],
        "table": view}), applied)
      doAssert applied, "the command was not taken"
      doAssert st.settle(not st.inspection.waiting), "the table was not answered"
      let rows = st.inspection.table.rows
      doAssert rows.a == int(int32.high) and rows.b - rows.a < MaxTableRows and
        rows.b >= rows.a, $rows
      doAssert st.inspection.answer.table.first == rows.a and
        st.inspection.answer.table.rowTraces.len == 0, $st.inspection.answer.table.first
      var wide = toJson(TableView(fields: @["keys.channel"], scope: tsFile, rows: 0 .. 0))
      wide["fields"] = %*(newSeq[string](8000).mapIt("keys.channel"))
      applied = false
      let shown = st.inspection.table
      discard st.runCommand(fe, $(%*{"kind": "headers shown", "inspect": ["trace table"],
        "table": wide}), applied)
      doAssert st.inspection.table == shown, "the table of 8000 columns was taken"
      var said = false
      for e in st.log:
        if "Ignored \"headers shown\": 8000 columns asked" in e.text: said = true
      doAssert said, "the refusal was not said"
      st.shutdown()

    block aHeldBackCloseSaysSo:
      # A Close given while survey work runs is held until it ends: its reply carries the
      # line, and Messages holds it once. The program part names the start time.
      let dir = fx.dir / "heldClose"
      let job = fx.dir / "heldJob"
      var st = appIn(dir)
      st.logToProject(fromUnix(1_700_000_000))
      st.agentLevel = alKeep
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      let held = st.jobs.submit(JobSpec(title: "hold", lane: jlBackground),
        proc (ctx: JobContext) {.gcsafe.} =
        while true:
          ctx.checkCancelled()
          sleep 1)
      privateAccess(AppState)
      privateAccess(ProjectState)
      st.project.surveyJob = held
      var applied = false
      let reply = parseJson(parseJson(st.runCommand(fe, """{"kind": "close project"}""",
        applied))["content"][0]["text"].getStr)
      doAssert applied, $reply
      let texts = reply["messages"].mapIt(it["text"].getStr)
      doAssert texts.count("Closes once survey work ends") == 1, $texts
      doAssert st.project.dir == job, "the held Close closed the project"
      st.project.surveyJob = NoJob
      discard st.jobs.cancel(held)
      discard st.shutdown()

    block theProgramPartDistinguishesStartsWithinOneSecond:
      for (nanos, expected) in [(123_456_781, "2023-11-14T22:13:20.123456781Z"),
          (123_456_782, "2023-11-14T22:13:20.123456782Z")]:
        var st = appIn(fx.dir / ("startPart-" & $nanos))
        st.logToProject(initTime(1_700_000_000, nanos))
        for args in ["{}", """{"parts": ["program"]}"""]:
          let program = parseJson(parseJson(st.stateReport(fe, args))[
            "content"][0]["text"].getStr)["program"]
          let started = program["started"].getStr
          doAssert started == expected, "Expected " & expected & ", got " & started
        st.shutdown()

    doAssert (readFile(mine), getLastModificationTime(mine)) == fixtures, "a fixture changed"
    echo "tagentsession: ok"

when isMainModule:
  main()
