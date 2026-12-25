## Correlate in the program on a SEG-D record with auxiliary traces whose survey is joined,
## as a copy in memory and as a view on demand: Rev 1, 2.1 and 3, one and three auxiliary
## traces; before a join, after one that replaces, after a station move, after Clear survey,
## after one that fills, and with a survey that has no source. The record's source is the
## seismic traces' own, and a file that states no unit gives a copy that states none.
##
## Seen to fail: with the auxiliary traces written from their own keys, "Rev 1, 1 auxiliary,
## copy, after a join that replaces: no correlated record".

import std/[os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/session
import viewSEG/core/state {.all.}
import utils/[auxrecords, fixtures, waiting]

proc shown(st: AppState): Session =
  st.sessions[st.shownFile(st.findPanel(MainPanel))]

proc said(st: AppState): string = st.log.mapIt(it.text).join("\n")

proc correlates(st: var AppState; copy: bool; what: string) =
  ## Correlate on, what it shows looked at, and off again.
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
  doAssert st.settle(st.shown.derived and st.jobs.active.len == 0),
    what & ": no correlated record; Messages: " & st.said
  let s = st.shown
  doAssert s.isCorrelatedView != copy, what & ": the copy and the view were swapped"
  if copy:
    let raw = st.sessions.filterIt(not it.derived)[0]
    doAssert int(s.filePtr[].traceEntry(0).numSamples) < Record, what & ": not in listen time"
    let seismic = toSeq(0 ..< s.filePtr[].len).filterIt(s.filePtr[].traceKeys(it).isSeismic)
    doAssert seismic.len == Receivers, what
    s.filePtr[].oneSource(raw.filePtr[].traceKeys(seismic[0]), what)
    doAssert s.crs.units == raw.crs.units, what & ": the copy's unit is " & $s.crs.units
  st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: false)
  doAssert st.settle(not st.shown.derived and st.jobs.active.len == 0), what

proc joins(st: var AppState; files: openArray[string]; how: HeaderCoordinates; what: string) =
  let before = st.joinReport.serial
  let raw = st.sessions.filterIt(not it.derived)[0]
  st.apply Command(kind: ckJoin, joinFile: raw.id,
    joinFiles: files.mapIt(JoinFile(path: it, kind: jkSps)),
    joinOptions: JoinOptions(coordinates: how), joinUnits: JoinUnits(survey: suMetres))
  doAssert st.settle(st.joinReport.serial > before and not st.importing), what
  doAssert st.joinReport.outcome == joJoined, what & ": " & st.joinReport.words.join(" ")

proc clears(st: var AppState; what: string) =
  st.apply Command(kind: ckClearSurvey)
  doAssert st.settle(not st.surveyInEffect and st.joins.len == 0 and st.sessions.len == 1 and
    st.panel(MainPanel).laidOut and st.jobs.active.len == 0), what & ": not cleared"

proc seismicX(st: AppState): float64 =
  let f = st.sessions.filterIt(not it.derived)[0].filePtr
  f[].traceKeys(f[].len - 1).srcX

proc checkProgram(fx: Fixtures; kind: Kind; aux: int; copy: bool) =
  let what = $kind & ", " & $aux & " auxiliary, " & (if copy: "copy" else: "view")
  let survey = fx.surveySps()
  let relation = fx.segdRelation()
  let dir = fx.dir / (what.multiReplace((" ", "-"), (",", "")))
  createDir(dir)
  let path = dir / "raw.sgd"
  path.writeRecord(kind, aux)
  let bytes = readFile(path)
  var st = initAppState(watchEvery = initDuration(hours = 1))
  var settings = st.settings
  settings.files.prepareNext = false
  st.apply Command(kind: ckSettings, settings: settings)
  st.rememberFilesIn(dir / "config")
  st.setCorrelateLimit(if copy: MaxPrepareBytes else: 1)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
    st.referencesLoaded), what
  st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "sweep",
    trace: st.sessions[0].base, fromMs: 0, toMs: float64(SweepLen) * DtMs))
  doAssert st.settle(st.references.entries.anyIt(it.name == "sweep")), what & ": not stored"
  for e in st.references.entries:
    if e.name == "sweep": st.apply Command(kind: ckSelectReference, refId: e.id)

  let own = st.seismicX
  st.correlates(copy, what & ", before a join")
  st.joins([survey.s, survey.r, relation], hcReplace, what)
  doAssert st.seismicX != own and st.seismicX != HeaderX, what & ": the join changed no source"
  st.correlates(copy, what & ", after a join that replaces")
  st.apply Command(kind: ckStationMove, moveLine: RcvLine, movePoint: FirstRcvPoint,
    moveIndex: 1, moveX: OriginX + 7, moveY: OriginY)
  doAssert st.settle(st.jobs.active.len == 0), what
  st.correlates(copy, what & ", after a station move")
  st.clears(what)
  st.correlates(copy, what & ", after Clear survey")
  st.joins([survey.s, survey.r, relation], hcFill, what)
  st.correlates(copy, what & ", after a join that fills")
  st.clears(what)
  st.joins([survey.r, relation], hcReplace, what)
  st.correlates(copy, what & ", with a survey that has no source")
  doAssert "has one source" notin st.said and "SegdOutputOptions" notin st.said, st.said
  discard st.shutdown()
  doAssert readFile(path) == bytes, what & ": the source file changed"

proc main*() =
  withFixtures fx:
    for kind in Kind:
      for aux in [1, 3]:
        for copy in [true, false]: checkProgram(fx, kind, aux, copy)
  echo "tcorrjoined: ok"

when isMainModule: main()
