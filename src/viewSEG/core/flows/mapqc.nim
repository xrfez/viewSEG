## Coordinates first-break picks shared by the overlay, the record check and the map filters.
## Runs the map's record checks and keeps their inputs alive while jobs need them.
## Combines record and survey results for template views and map filter marks.
## Plans the map's spreads and reads the folder's shots, and runs these follow-ups in order.
## Handles commands for the vibrator QC profile, weights and project QC limits.

import std/[importutils, monotimes, options, sequtils, sets, tables, times]
import parseSEG
from processSEG/qc/amplitude import AmplitudeParams
import ../[agentlevels, appstate, breakmodel, command, edits, firstbreakjobs, firstbreaks, inbox,
  jobs, log, mapkinds, noisearea, panels, recordqc, selection, session, spread, survey,
  tracerules]
import ../[filekinds, filelist, openchoice, project, shots, surveycrs, vibprofile]
import ../app/[surveyrequest, surveystate]
from ../app/reopenchoices import applied
from ../filesystem import fs, now
from ../surveyunit import SurveyUnit, suNotGiven
import ../qclimits except AmplitudeParams
from ../reads/files import editsAt, keyOf, shownKilled, templateTraces, traceRules
from ../reads/linking import noLayerWords, readingPositions
from ../reads/panels import amplitudeInEffect, gatherKind, geometryUnitsOf, joinedOf,
  madeView, noiseInEffect, positionToleranceSetting, sameView, shownBreaks,
  stationsOf, surveyPositionUnit, viewOfPanel, wantsTemplate
from ../reads/settings import stores, vibProfileInEffect
from ../reads/spectra import ownKeyOf, shiftsOfTraces
from ../reads/survey import derivedFailed, originIndex, qcRelations, recordPanel, shownDomain,
  shownPlace, stationMoves, stillHangs, surveyXSource, templateAvailable, wantedSpreads
from base import holdRef, ignore, refuseBelowKeep
from geometry as flowGeometry import followUnits, unitSources
from panelviews import refreshAround, resample
from plots import reseedHundreds
from fftwindows import ownOfTraces, reversedOf
from survey as flowSurvey import derivedFor, placeOfSurvey, projectChanged

privateAccess(AppState)
privateAccess(BreakView)
privateAccess(BreakFilterFind)
privateAccess(Overlay)

func gatherKilled(state: AppState; i, gather: int): seq[int] =
  ## `killedInTraces` of record `gather` of `sessions[i]`, from the effective edits of a
  ## record panel showing it when they are on hand (`shownKilled`).
  state.shownKilled(state.recordPanel(state.sessions[i].id, gather), i,
    state.sessions[i].gathers[gather].traces)

proc breakKeyOf(state: AppState; k: int; always = false): (bool, BreakKey, int) =
  ## What the first-break overlay of `panels[k]` is of, when it is on (or, with `always`,
  ## would be if it were) and the panel shows a record: its key, and the session's index. The
  ## scope "each trace, around the first break" needs the same result, overlay or not.
  result[2] = -1
  template p: untyped = state.panels[k]
  if p.shows != psTraces or p.layers.len == 0 or not (always or
      p.layers[0].display.firstBreaks or
      p.layers[0].display.normalizesAround(state.gatherKind(p.layers[0]))): return
  let src = p.layers[0].source
  if src.kind != lsRecord: return
  let i = state.findSession(src.file)
  if i < 0 or src.gather notin 0 ..< state.sessions[i].gathers.len: return
  let s = state.sessions[i]
  var off: seq[uint8]
  for c in 0 .. 255:
    if uint8(c) in p.layers[0].filter.components: off.add uint8(c)
  let model = p.layers[0].display.breakModel.bounded
  result = (true, (src.file, src.gather, s.keysRevision,
    state.shownKilled(k, i, s.gathers[src.gather].traces), off,
    (if model.given: model else: BreakModel()), p.layers[0].display.breakPickOn), i)

proc breakKeyFor*(state: AppState; i, gather: int): BreakKey =
  ## The key of the first breaks of record `gather` of session `i`: that of a
  ## panel showing it with the overlay on, or with a first-break filter of the map on (so the
  ## noisy-trace test, the overlay and the filters share one result), else its file's keys
  ## with the traces killed in it and no component switched off.
  let filters = state.settings.map.filters * BreakFilters != {}
  for k in 0 ..< state.panels.len:
    let (on, key, j) = state.breakKeyOf(k, always = filters)
    if on and j == i and key.gather == gather:
      # the record's check is not of the given model: it must not start again when that changes
      result = key
      result.guide = BreakModel()
      return
  let s = state.sessions[i]
  (s.id, gather, s.keysRevision, state.gatherKilled(i, gather), newSeq[uint8](), BreakModel(),
    pbSmoothed)

func breakFiltersKey(state: AppState): tuple[on: bool; key: BreakKey; session, panel: int] =
  ## What the map's first-break filters are of, while one is on and a record of a file that is
  ## not a signature is shown: the key the overlay of the panel showing it has, or would have
  ## with the overlay on (else the record's own: no component off, the default picking), the
  ## session's index and that panel's (-1 for none).
  result = (false, default(BreakKey), -1, -1)
  if state.settings.map.filters * BreakFilters == {}: return
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  if i < 0 or g.gather notin 0 ..< state.sessions[i].gathers.len or
      state.sessions[i].isSignature: return
  let k = state.recordPanel(g.file, g.gather)
  if k >= 0:
    let (on, key, j) = state.breakKeyOf(k, always = true)
    if on and j == i: return (true, key, i, k)
  let s = state.sessions[i]
  result = (true, (s.id, g.gather, s.keysRevision, state.shownKilled(k, i,
    s.gathers[g.gather].traces), newSeq[uint8](), BreakModel(), pbSmoothed), i, -1)

proc nextBreakRevision(state: var AppState): int =
  ## A revision no result had before: a view made of a result is of that result as it was.
  inc state.breakRevisions
  state.breakRevisions

proc keepBreaks(state: var AppState; found: sink FirstBreaks) =
  # The first breaks a record's check found for itself (`core/recordqc`): kept
  # for the overlay, which then does not look for them. A result of the same key
  # that is not done (a job started at the same time) is given up for it.
  for b in state.breaks.mitems:
    if b.key == found.key:
      if b.state == bkDone: return
      if b.job != NoJob:
        discard state.jobs.cancel(b.job)
        state.breaksReplaced.add b.job
      let rev = state.nextBreakRevision
      b = move found
      (b.job, b.revision) = (NoJob, rev)
      return
  found.revision = state.nextBreakRevision
  state.breaks.add found

proc followFirstBreaks(state: var AppState) =
  # The first-break overlay's jobs follow what the panels show: a record a panel with the
  # overlay on shows, as its file's keys and killed traces are now, is found once
  # (`core/firstbreakjobs`) and kept (the last few records stay, so stepping back is instant);
  # a result or a job of a key no panel wants any more (an edit, a join, another record of the
  # same panel) is dropped, except a failed pick the record check still owns
  # (`RecordQc.pickKey`), and a job still running is cancelled.
  var wanted: seq[(BreakKey, int)]
  for k in 0 ..< state.panels.len:
    let (on, key, i) = state.breakKeyOf(k)
    if on and (key, i) notin wanted: wanted.add (key, i)
  # the map's first-break filters ask for the same result, with the overlay off too
  let forFilters = state.breakFiltersKey
  if forFilters.on and not state.sessions[forFilters.session].gathered and
      (forFilters.key, forFilters.session) notin wanted:
    wanted.add (forFilters.key, forFilters.session)
  # one result per record and guide: two panels on one record with different models each keep
  # theirs, and neither is given up for the other's
  var kept: seq[FirstBreaks]
  for b in state.breaks.mitems:
    var superseded = state.findSession(b.key.file) < 0
    var wantedNow = b.state == bkFailed and b.key == state.recordQc.pickKey
    for (key, _) in wanted:
      if key == b.key: wantedNow = true
      elif b.key.supersededBy(key):
        superseded = true
    # Keep completed picks for stepping back to a record or while another guide's picks run.
    if superseded or (not wantedNow and b.state != bkDone):
      if b.job != NoJob:
        discard state.jobs.cancel(b.job)
        state.breaksReplaced.add b.job
    else: kept.add move b
  func wantedKey(wanted: seq[(BreakKey, int)]; key: BreakKey): bool =
    for (k, _) in wanted:
      if k == key: return true
  for (key, _) in wanted: # at most a few guides a record: the oldest no panel wants go
    var count = 0
    for b in kept:
      if b.key.sameRecord(key): inc count
    var j = 0
    while count > MaxGuidesPerRecord and j < kept.len:
      if kept[j].key.sameRecord(key) and kept[j].state != bkComputing and
          not wanted.wantedKey(kept[j].key):
        kept.delete j
        dec count
      else: inc j
  var j = 0
  while kept.len > MaxBreakRecords and j < kept.len:
    if kept[j].state != bkComputing and not wanted.wantedKey(kept[j].key): kept.delete j
    else: inc j
  state.breaks = kept
  for (key, i) in wanted:
    var have = false
    let s = state.sessions[i]
    let traces = s.gathers[key.gather].traces
    for b in state.breaks:
      if b.key == key: have = true # computing, done or failed: an answer, never asked again
    # Keep the record check's own picks when it is already fitting this record.
    have = have or (not key.guide.given and state.recordQc.job != NoJob and
      state.recordQc.picks and state.recordQc.pickKey == key)
    if not have and s.findsFirstBreaks:
      var b = FirstBreaks(key: key, state: bkComputing, first: traces.a)
      b.job = state.jobs.submit(JobSpec(title: "Find the first breaks of the record shown",
        lane: jlBackground, auto: true, reads: @[s.path]), firstBreaksWork(s.filePtr, s.path,
        key, traces, state.inbox.poster, s.gathered, s.gatherUnitOff, s.correlatedView,
        state.surveyPositionUnit(s)))
      state.breaks.add b
  # what each panel's overlay shows, made again only when its result or model changed
  var views: seq[BreakView]
  for k in 0 ..< state.panels.len:
    var (bi, v) = state.viewOfPanel(k)
    if bi >= 0:
      var found = false
      for c in state.breakViews.mitems:
        if not found and c.sameView(v):
          views.add move c
          found = true
      if not found:
        v.shown = state.madeView(bi, v)
        views.add v
  state.breakViews = views
  # a panel that scales its traces on windows around the expected first break follows the model
  for k in 0 ..< state.panels.len:
    if state.refreshAround(k) and state.panels[k].laidOut:
      state.resample(k)

proc followBreakFilters(state: var AppState) =
  # The map's first-break filters follow the result the overlay shows for the record shown
  # (`shownBreaks` of its panel), or would show with the overlay on: one result, so the flags
  # on the map and on the plot are the same traces. Made again only when that changes.
  template bf: untyped = state.breakFilters
  let (on, key, i, k) = state.breakFiltersKey
  var made = (on: state.settings.map.filters * BreakFilters, file: NoSession, gather: -1,
    base: 0, key: key, revision: -1, model: BreakModel(), guided: gdOwn, state: bkComputing,
    why: "")
  var shown = FirstBreaks()
  var found = false
  if on:
    let s = state.sessions[i]
    (made.file, made.gather, made.base) = (s.id, key.gather, s.base)
    if s.derived:
      made.why = if s.gathered: GatherFilterWhy
                 else: "no first breaks are found for a record derived from another file"
    elif k >= 0:
      let (bi, v) = state.viewOfPanel(k)
      if bi >= 0:
        (made.key, made.revision, made.model, made.guided) = (v.key, v.revision, v.model,
          v.guided)
        made.state = state.breaks[bi].state
        found = true
    else:
      for b in state.breaks:
        if b.key == key:
          (made.revision, made.state, found) = (b.revision, b.state, true)
  elif made.on != {}:
    made.why = "no record is shown"
  if made == bf.made and bf.revision > 0: return
  bf.made = made
  inc bf.revision
  if made.on == {}: bf.hits = BreakFilterHits()
  elif made.why.len > 0:
    bf.hits = BreakFilterHits(offModel: FilterHits(state: fsNotChecked, note: made.why),
      offNeighbours: FilterHits(state: fsNotChecked, note: made.why))
  elif not found:
    bf.hits = FirstBreaks().filterHitsOf(made.base) # (computing: its job is asked for)
  else:
    if k >= 0: shown = state.shownBreaks(k)
    else:
      for b in state.breaks:
        if b.key == key: shown = b
    bf.hits = shown.filterHitsOf(made.base)

proc takeFirstBreaks*(state: var AppState; m: sink Msg) =
  ## A record's first breaks, while its key is still wanted; the answer of a
  ## job given up for a newer key is dropped.
  for b in state.breaks.mitems:
    if b.job == m.job and b.job != NoJob:
      let (job, key, rev) = (b.job, b.key, state.nextBreakRevision)
      b = move m.breaks
      (b.job, b.key, b.revision) = (job, key, rev)
      return

proc endBreaksWork*(state: var AppState; job: JobInfo): bool =
  ## A first-break job ended: forgotten, a failure or a stop said on its
  ## result; false when `job` is none of them.
  let gone = state.breaksReplaced.find(job.id)
  if gone >= 0:
    state.breaksReplaced.delete gone
    return true
  for b in state.breaks.mitems:
    if b.job == job.id:
      b.job = NoJob
      if b.state == bkComputing:
        b.state = bkFailed
        b.why = if job.state == jsFailed: "the record could not be read: " & job.error
                else: "stopped"
        b.revision = state.nextBreakRevision
      return true

const SignatureNoFilters = NoiseFilters + BreakFilters + {mfMissing, mfUnlisted, mfLowSnr}
  ## the filters a signature file has no receivers for: the noise test, the first breaks and
  ## their SNR, and the template's

func withoutSignatureFilters*(filters: set[MapFilter]): set[MapFilter] {.inline.} =
  ## The enabled filters that apply to a signature file.
  filters - SignatureNoFilters

type
  TemplateView* = object
    ## What the "Only traces in the template" button of a plot says.
    available*: bool    ## a relation file (or a generated template) is there to check against
    on*: bool           ## the plot's filter asks for it
    known*: bool
      ## the record's template was found, and which of its traces it lists (`shown`, `total`)
    waiting*: bool      ## on, and the record's check has not ended
    shown*, total*: int ## seismic traces the template lists, and seismic traces in the record

func templateView*(state: AppState; k: int): TemplateView =
  ## The template of the record plot `panels[k]` shows: whether there is a relation file for
  ## it, whether the plot asks for the template's traces only, and, once the record is
  ## checked, how many of its seismic traces the template lists.
  if k < 0 or k >= state.panels.len or state.panels[k].layers.len == 0: return
  if state.shownFile(k) < 0: return
  result.available = state.templateAvailable(k)
  result.on = state.panels[k].layers[0].filter.templateOnly
  let (known, unlisted, total) = state.templateTraces(k)
  result.known = known
  result.total = total
  result.shown = total - unlisted.len
  result.waiting = result.on and not known and
    (state.recordQc.job != NoJob or state.panels[k].templateWait)

func hitsWithoutLayer(state: AppState; s: Session): FilterHits =
  ## The No position filter for open file `s`, which has no layer on the map.
  if state.readingPositions(s): FilterHits(state: fsComputing)
  else: FilterHits(state: fsNotChecked, note: s.noLayerWords)

func filterHits*(state: AppState): array[MapFilter, FilterHits] =
  ## What each filter the settings show marks now (the others `fsOff`): in
  ## the record shown, its job's findings (`TraceFilters`), its traces
  ## killed or reversed, its seismic traces the map cannot place (no point
  ## of the role its traces differ in: their receiver, in a receiver gather
  ## their source); and the shots whose listed spread is not the template's.
  ## With no record shown, each enabled record filter is `fsNotChecked` with
  ## the note "no record is shown"; the survey-wide spread check still applies.
  ## Low SNR says why when its limit is missing or no trace in the record has an SNR.
  let on = state.settings.map.filters
  for f in TraceFilters * on: result[f] = state.recordQc.hits[f]
  if mfBreakOffModel in on: result[mfBreakOffModel] = state.breakFilters.hits.offModel
  if mfBreakOffNeighbours in on:
    result[mfBreakOffNeighbours] = state.breakFilters.hits.offNeighbours
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  if state.shownDomain == rdReceiver and state.qcRelations(rdReceiver)[0].isNil and
      not state.surveyXSource.isNil:
    # The O records are being derived from the X records (or that ended without them).
    let why = state.derivedFailed
    for f in [mfMissing, mfUnlisted, mfDuplicate]:
      if f in on:
        result[f] = if why.len > 0: FilterHits(state: fsNotChecked,
                      note: "not checked: the O records were not derived (" & why & ")")
                    else: FilterHits(state: fsComputing,
                      note: "the receivers' shots are being derived from the X records")
  if i >= 0 and state.sessions[i].isSignature:
    for f in SignatureNoFilters * on:
      result[f] = FilterHits(state: fsDone, note: "does not apply to a signature file")
  if i >= 0 and g.gather in 0 ..< state.sessions[i].gathers.len:
    let s = state.sessions[i]
    let traces = s.gathers[g.gather].traces
    for (f, edit) in [(mfKilled, teKilled), (mfReversed, teReversed)]:
      if f in on:
        result[f] = FilterHits(state: fsDone, note: "traces")
        var have: seq[int] = @[]
        if state.keyOf(s.path) in state.edits:
          have = state.edits[state.keyOf(s.path)].listIn(edit, traces)
        if state.traceRules.len > 0 and s.filePtr != nil: # (the rules' too)
          have = sortedUnion(have, state.traceRules.ruleTraces(s.filePtr[], traces,
            if edit == teKilled: rkKilled else: rkReversed))
        for t in have: result[f].traces.add s.base + t
        result[f].count = result[f].traces.len
    if mfNoPosition in on:
      let role = if state.shownDomain == rdReceiver: prSource else: prReceiver
      result[mfNoPosition] = FilterHits(state: fsDone, note: "seismic traces whose " & $role &
        " the map cannot place")
      if state.survey.layers.findTraces(s.id) < 0:
        result[mfNoPosition] = state.hitsWithoutLayer(s)
      else:
        for t in traces:
          if s.file.index.isSeismic(t):
            var placed = false
            for p in state.survey.layers.tracePointsOf(s.base + t):
              if p.role == role: placed = true
            if not placed: result[mfNoPosition].traces.add s.base + t
        result[mfNoPosition].count = result[mfNoPosition].traces.len
  else:
    for f in (TraceFilters + BreakFilters + {mfKilled, mfReversed, mfNoPosition}) * on:
      result[f] = FilterHits(state: fsNotChecked, note: "no record is shown")
  if i < 0:
    for f in on - {mfSpreadDiffers}:
      result[f] = FilterHits(state: fsNotChecked, note: "no record is shown")
  if mfLowSnr in on and snrLimitOf(state.inProject, state.project.doc.qcLimits).isNone:
    result[mfLowSnr] = FilterHits(state: fsNotChecked, note: SnrLimitNeeded)
  if mfSpreadDiffers in on:
    template sp: untyped = state.spreads
    result[mfSpreadDiffers] = if snCompare notin sp.inputs.needs:
        FilterHits(state: fsNotChecked, note: "no relation (X) file is loaded")
      elif sp.job != NoJob: FilterHits(state: fsComputing)
      else: FilterHits(state: fsDone, count: sp.differing.len, note: "shots of the " &
        $sp.compared & " X records")
    if sp.job == NoJob:
      for d in sp.differing: result[mfSpreadDiffers].sources.add d.source

proc applyFoldBins*(state: var AppState; fold: FoldEdit) =
  ## Keeps the supplied bin sizes in the project, preserving either size left out.
  ## Marks the project for saving if a size changes.
  let along = fold.along.get(state.project.doc.foldAlong)
  let across = fold.across.get(state.project.doc.foldAcross)
  if (along, across) != (state.project.doc.foldAlong, state.project.doc.foldAcross):
    state.project.doc.foldAlong = along
    state.project.doc.foldAcross = across
    state.projectChanged()

proc storeVibProfile*(state: var AppState; origin: CommandOrigin; p: VibQcProfile) =
  ## Keeps `p` in the project's document when the origin may store a keep and
  ## the project can be written. An agent at change holds it for this run only.
  ## An agent below change does not take it. `profileNoted` is set when the
  ## profile in effect accepts it, including when it is already `p`. Open Vibrator
  ## windows take any changed 100 % forces from the accepted profile.
  if not state.inProject:
    state.log.add(sevWarning, "vibrator QC",
      "No project is open: the vibrator QC profile was not stored.")
    return
  if origin != coWindow and state.agentLevel < alChange:
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC profile was not stored.")
    return
  let before = state.vibProfileInEffect
  defer: state.reseedHundreds(before)
  if origin != coWindow and not stores(origin, knKeep, state.agentLevel):
    if not state.vibProfileOverlay.on:
      state.vibProfileOverlay = Overlay[VibQcProfile](on: true,
        value: state.project.doc.vibProfile)
    state.vibProfileOverlay.on = true
    state.vibProfileOverlay.value = p
    state.notKept = true
    state.profileNoted = true
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC profile was not stored.")
    return
  if state.vibProfileOverlay.on: state.vibProfileOverlay.value = p
  if not state.project.doc.hasVibProfile or state.project.doc.vibProfile != p:
    state.project.doc.vibProfile = p
    state.project.doc.hasVibProfile = true
    state.projectChanged()
  if state.vibProfileOverlay.on and state.vibProfileOverlay.value == state.project.doc.vibProfile:
    state.vibProfileOverlay.on = false
  state.profileNoted = true

proc storeVibWeights*(state: var AppState; origin: CommandOrigin; w: VibJobWeights) =
  ## Keeps `w` in the project's document when the origin may store a keep and
  ## the project can be written. An agent at change holds the weights for this
  ## run only. An agent below change does not take them. A NaN weight is not
  ## set. The core compares these with a file's header and never applies them.
  if not state.inProject:
    state.log.add(sevWarning, "vibrator QC",
      "No project is open: the vibrator QC weights were not stored.")
    return
  if origin != coWindow and state.agentLevel < alChange:
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC weights were not stored.")
    return
  if origin != coWindow and not stores(origin, knKeep, state.agentLevel):
    if not state.vibWeightsOverlay.on:
      state.vibWeightsOverlay = Overlay[VibJobWeights](on: true,
        value: state.project.doc.vibJobWeights)
    state.vibWeightsOverlay.on = true
    state.vibWeightsOverlay.value = w
    state.notKept = true
    state.log.add(sevWarning, "vibrator QC",
      "This change is for this run only: the vibrator QC weights were not stored.")
    return
  if state.vibWeightsOverlay.on: state.vibWeightsOverlay.value = w
  if state.project.doc.vibJobWeights != w:
    state.project.doc.vibJobWeights = w
    state.projectChanged()
  if state.vibWeightsOverlay.on and state.vibWeightsOverlay.value ==
      state.project.doc.vibJobWeights:
    state.vibWeightsOverlay.on = false

proc storeQcLimits*(state: var AppState; cmd: Command) =
  ## Keeps or clears the parts `cmd` names in the project. A part not named stays.
  ## No project, an agent below keep, or an invalid value stores nothing: the last refuses
  ## the whole command. A group both stored and given back refuses the command.
  ## Giving back a group that is not set changes nothing and says nothing.
  ## Unknown children of a cleared group stay, and are written back inside it.
  if not state.inProject:
    state.log.add(sevWarning, "QC limits",
      "No project is open: the QC limits were not stored.")
    return
  if state.refuseBelowKeep(cmd): return
  if (cmd.qcSetAmplitude and cmd.qcClearAmplitude) or
      (cmd.qcSetNoise and cmd.qcClearNoise) or
      (cmd.qcSetTolerance and cmd.qcClearTolerance) or (cmd.qcSetSnr and cmd.qcClearSnr):
    state.ignore(cmd, "a group cannot be stored and given back in the same command")
    return
  let why = limitsProblem(cmd.qcSetAmplitude, cmd.qcSetNoise, cmd.qcSetTolerance,
    cmd.qcAmplitude, cmd.qcNoise, cmd.qcPositionTolerance, cmd.qcNoiseFields,
    cmd.qcSetSnr, cmd.qcMinSnrDb)
  if why.len > 0:
    state.ignore(cmd, why)
    return
  var next = state.project.doc.qcLimits
  if cmd.qcSetAmplitude:
    next.hasAmplitude = true
    next.amplitude = cmd.qcAmplitude.keptAmplitude
    next.amplitudeSet = {AmpKept.low .. AmpKept.high}
  if cmd.qcSetNoise:
    next.noise = noiseOf(true, JobLimits(hasNoise: true, noise: cmd.qcNoise,
      noiseSet: cmd.qcNoiseFields), next.noise)
    next.noiseSet.incl cmd.qcNoiseFields
    next.hasNoise = next.noiseSet != {}
  if cmd.qcSetTolerance:
    next.hasPositionTolerance = true
    next.positionTolerance = cmd.qcPositionTolerance
  if cmd.qcClearAmplitude and next.hasAmplitude:
    next.hasAmplitude = false
    next.amplitude = AmplitudeParams()
    next.amplitudeSet = {}
  if cmd.qcClearNoise and next.hasNoise:
    next.hasNoise = false
    next.noise = NoiseSettings()
    next.noiseSet = {}
  if cmd.qcClearTolerance and next.hasPositionTolerance:
    next.hasPositionTolerance = false
    next.positionTolerance = 0
  if cmd.qcSetSnr: next.minSnrDb = some(cmd.qcMinSnrDb)
  if cmd.qcClearSnr: next.minSnrDb = none(float64)
  if next != state.project.doc.qcLimits:
    state.project.doc.qcLimits = next
    state.projectChanged()

type PositionSource = object
  ## Where the header positions of an open file or view come from: a Recorded layer.
  file: int
    ## the open file (an index in `sessions`) it is judged as: its keys, join and layer; -1
    ## for none
  recorded: ref RecordedPositions ## what that file's layer holds; nil without one
  waiting: bool ## a job is making that layer
  stations: ref SurveyGeometry
    ## the stations that file was joined with (`stationsOf`), or the one shown when `file` is -1
  why: string ## why there is none, when no job is making it

proc positionSourceOf(state: AppState; i: int): PositionSource =
  ## The one source of the position check of `sessions[i]`. A correlated view or copy has its
  ## raw file's, whose traces it holds in the same order, while that file is open with as many
  ## traces. A gather's headers hold the positions in force, and a signature file has none.
  let s = state.sessions[i]
  result = PositionSource(file: -1)
  case s.openKind
  of okFile: result.file = i
  of okCorrelatedView, okCorrelatedCopy:
    let raw = state.originIndex(s.origin)
    if raw >= 0:
      if state.sessions[raw].len == s.len: result.file = raw
  of okGather, okSignature: discard
  if result.file < 0: result.why = s.noLayerWords
  else:
    let source = state.sessions[result.file]
    let layer = state.survey.layers.findTraces(source.id)
    if layer >= 0: result.recorded = state.survey.layers.layers[layer].recorded
    elif state.readingPositions(source): result.waiting = true
    else: result.why = source.noLayerWords
  result.stations = state.stationsOf(if result.file >= 0: result.file else: i)

proc geometryAskOf(state: AppState; shown: int; source: PositionSource;
    wanted: bool): GeometryAsk =
  ## What the position check of `sessions[shown]` is given, all of it of the file `source`
  ## names (of the one shown when it names none): its units, the stations it was joined with, the
  ## survey's unit (its join's, else the map's), the position tolerance in it, and, while the
  ## check is `wanted` (its filter is on), the station moves, the file's keys and the
  ## positions of `source`, or why there are none.
  let i = if source.file >= 0: source.file else: shown
  let s = state.sessions[i]
  let joined = state.joinedOf(s.id)
  let units = state.geometryUnitsOf(i)
  let mapUnits = state.unitSources
  var unit = if joined >= 0: state.survey.joins[joined].units.survey else: suNotGiven
  if unit == suNotGiven and mapUnits.len > 0: unit = mapUnits[0].unit
  if unit == suNotGiven: unit = units.unit
  result = GeometryAsk(units: units, unit: unit,
    survey: (if source.stations.isNil: nil else: addr source.stations[]),
    projectSurvey: joined < 0 and not source.stations.isNil,
    tolerance: positionTolerance(state.positionToleranceSetting, unit))
  if wanted:
    result.positionWhy = source.why
    if not source.recorded.isNil:
      (result.file, result.fileKeys) = (s.filePtr, s.keysRevision)
      (result.recorded, result.moves) = (addr source.recorded[], state.stationMoves)

proc followRecordQc(state: var AppState) =
  # Reads the record shown on a job for the map's filters when one of
  # `TraceFilters` is on, or the template box (which draws the relation
  # record the check finds), and the record (its file, its keys, the
  # relation records it is checked against, how its traces are matched to
  # them, the station at its place) changed; what it found before goes.
  # The samples are read only for a filter that needs them.
  template q: untyped = state.recordQc
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  let shown = i >= 0 and g.gather in 0 ..< state.sessions[i].gathers.len
  var filters = state.settings.map.filters * TraceFilters
  let snr = snrLimitOf(state.inProject, state.project.doc.qcLimits)
  if snr.isNone: filters.excl mfLowSnr
  var box = state.settings.map.templateBox or state.wantsTemplate
  if shown and state.sessions[i].isSignature:
    # no receivers for these checks (`filterHits` says so)
    filters = filters.withoutSignatureFilters
    box = false
  if (filters == {} and not box) or not shown:
    if q.job != NoJob:
      discard state.jobs.cancel(q.job)
      q.replaced.add q.job
    if q.job != NoJob or q.key.file != NoSession:
      q = RecordQc(replaced: move q.replaced, revision: q.revision + 1)
    return
  let s = state.sessions[i]
  let domain = state.shownDomain
  let (rel, against) = state.qcRelations(domain)
  let placed = state.shownPlace(s, g.gather, domain)
  let source = state.positionSourceOf(i)
  let samples = filters * SampleFilters != {}
  let tr = s.gathers[g.gather].traces
  var gatherTraces = newSeq[int](tr.len)
  for i in 0 ..< tr.len: gatherTraces[i] = tr.a + i
  let own = state.ownOfTraces(i, gatherTraces)
  let reversed = state.reversedOf(i, gatherTraces)
  let shifts = shiftsOfTraces(state.editsAt(s.path), gatherTraces)
  let minSnrDb = if mfLowSnr in filters: snr else: none(float64)
  var work = NoiseWork(on: samples and filters * NoiseFilters != {},
    gather: s.gathered, unitOff: s.gatherUnitOff, positionUnit: state.surveyPositionUnit(s))
  var share = 0
  if work.on:
    work.settings = state.noiseInEffect.bounded
  let wantBreaks = work.on or minSnrDb.isSome
  if wantBreaks:
    work.key = state.breakKeyFor(i, g.gather)
    # (the record's check uses the picks guided by the record's fit, `FirstBreaks.picks`: any
    # guide's result has them; a done one first)
    for b in state.breaks:
      if b.key.sameRecord(work.key) and share != 2:
        if b.state == bkDone: (work.shared, share) = (b, 2)
        elif b.state == bkComputing: share = 1
    if share == 0:
      for b in state.breaks:
        if b.key.sameRecord(work.key):
          share = 2 # failed or stopped: a result too, the job does not ask again
  let ask = state.geometryAskOf(i, source, mfPositionOff in filters)
  let waitingRecorded = source.waiting and mfPositionOff in filters
  let key = (s.id, g.gather, s.keysRevision, (if rel.isNil: nil else: cast[pointer](rel)),
    domain, state.settings.join.traceMatch, placed, samples,
    ownKeyOf(state.editsAt(s.path), gatherTraces, state.rulesRevision), work.settings, work.key,
    share, ask, state.amplitudeInEffect, minSnrDb, waitingRecorded)
  if key == q.key: return
  if q.job != NoJob:
    discard state.jobs.cancel(q.job)
    q.replaced.add q.job
  q.key = key
  for m in TraceFilters: q.hits[m] = FilterHits(state: fsComputing)
  (q.record, q.byPlace, q.onStations) = (-1'i64, false, false)
  q.records = @[]
  q.noise = NoiseSummary()
  q.geometry = GeometrySummary()
  q.picks = wantBreaks and share == 0
  q.pickKey = work.key
  q.job = NoJob
  inc q.revision
  if waitingRecorded or share == 1: return # wait for the layer or the overlay's first breaks
  var reads = @[s.path]
  if not ask.file.isNil and source.file != i: reads.add state.sessions[source.file].path
  q.job = state.jobs.submit(JobSpec(title: "Check the record shown for the map's filters",
    lane: jlBackground, auto: true, reads: reads), recordQcWork(s.filePtr, s.path, s.id, s.base,
    g.gather, tr, domain, (if rel.isNil: nil else: addr rel[]), against,
    state.settings.join.traceMatch, placed, samples, own, reversed, shifts, work,
    state.inbox.poster, s.correlatedView, ask, amplitude = state.amplitudeInEffect,
    minSnrDb = minSnrDb))
  if not rel.isNil: state.survey.holdRecordQc(q.job, rel)
  if not source.stations.isNil: state.survey.holdRecordQc(q.job, source.stations)
  state.holdRef(q.job, source.recorded)

proc takeRecordQc*(state: var AppState; m: sink Msg) =
  ## What the filters' job found in the record it read, while that record,
  ## as it is now, is the one shown.
  template q: untyped = state.recordQc
  if m.job == q.job and m.qcSession == q.key.file and m.qcGather == q.key.gather and
      m.qcKeys == q.key.keys and m.qcGeometryOnly:
    for f in GeometryFilters: q.hits[f] = move m.qcHits[f]
    q.geometry = move m.qcGeometry
    inc q.revision
  elif m.job == q.job and m.qcSession == q.key.file and m.qcGather == q.key.gather and
      m.qcKeys == q.key.keys:
    for f in TraceFilters - GeometryFilters: q.hits[f] = move m.qcHits[f]
    (q.record, q.byPlace, q.onStations) = (m.qcRecord, m.qcByPlace, m.qcOnStations)
    q.records = move m.qcRecords
    q.fixed = m.qcFixed
    q.noise = move m.qcNoise
    q.picks = false
    inc q.revision
    if m.qcPicked:
      state.keepBreaks(move m.qcBreaks)
      q.key.share = 2 # the result it posted is the shared one now: no second job for it

proc endMapWork*(state: var AppState; job: JobInfo): bool =
  ## Finishes a record check, shot load or spread job and notes a failure on the filters, the
  ## log or the spreads' words.
  ## Keeps abandoned checks' survey inputs alive and returns whether the job was handled.
  state.survey.finishRecordQc(job)
  template q: untyped = state.recordQc
  let gone = q.replaced.find(job.id)
  if gone >= 0:
    q.replaced.delete(gone)
    return true
  if job.id == q.job:
    q.job = NoJob
    if job.state in {jsFailed, jsCancelled}:
      for f in TraceFilters:
        if q.hits[f].state == fsComputing:
          q.hits[f] = FilterHits(state: fsNotChecked, note: (if job.state == jsFailed:
            "the record could not be read: " & job.error else: "the check was cancelled"))
      inc q.revision
    return true
  template x: untyped = state.shots
  let given = x.replaced.find(job.id)
  if given >= 0:
    x.replaced.delete(given)
    return true
  if job.id == x.job:
    # Its files not answered (it failed, or was cancelled in the Jobs
    # window): tried again later.
    if job.abandoned: x.givenUp.add job.id # its work still hangs
    x.job = NoJob
    for path in x.jobPaths: x.later.add (path, fs.now() + RetryAfter)
    x.jobPaths.setLen 0
    if job.state == jsFailed:
      state.log.add(sevWarning, "map", "The shots in the folder's files could not all be " &
        "read: " & job.error & ". They are tried again in a minute.")
    return true
  let replaced = state.spreads.replaced.find(job.id)
  if replaced >= 0:
    state.spreads.replaced.delete(replaced)
    return true
  result = job.id == state.spreads.job
  if result:
    state.spreads.job = NoJob
    if job.state == jsFailed:
      state.spreads.words = @["The planned spreads could not be made: " & job.error & "."]
      inc state.spreads.revision
      state.log.add(sevWarning, "map", state.spreads.words[0])

# ------------------------------------------------------- the map's work --
# What the map shows besides the survey's layers, each made on a job that
# follows what it depends on (`followMapWork`, after every command and
# drained inbox): the relation records the planned spreads need.

const ReceiversDerived = "The receivers' planned shots are made from the X records (no O " &
  "records are loaded)."

proc followSpreads(state: var AppState) =
  ## Makes the relation records the map needs on a job when what they are
  ## made from changed (the survey files, the template); the records made
  ## before stay until the new ones come, and go when none are needed. A receiver
  ## gather's O records made from the X records are the survey's one derivation
  ## (`derivedFor`), which the Records window reads too: started here, not made again.
  let want = state.wantedSpreads
  template sp: untyped = state.spreads
  if snReceivers in want.needs:
    var ready = true
    discard state.derivedFor(state.surveyXSource, ready)
  if want == sp.inputs: return
  if sp.job != NoJob:
    discard state.jobs.cancel(sp.job)
    sp.replaced.add sp.job
  sp.job = NoJob
  sp.inputs = want
  let made = want.needs - {snReceivers}
  if made == {}:
    let words = if snReceivers in want.needs: @[ReceiversDerived] else: @[]
    if not sp.relations.isNil or sp.words != words or sp.differing.len > 0:
      sp.relations = nil
      sp.words = words
      sp.differing.setLen 0
      sp.compared = 0
      inc sp.revision
  else:
    var paths: seq[string] = @[]
    var specs: seq[SurveyFileSpec] = @[]
    var places: seq[FilePlace] = @[]
    for f in want.files:
      paths.add f.path
      places.add state.placeOfSurvey(f.path)
      specs.add initSurveyFileSpec(f.path, fkUnknown, f.choices, source = places[^1].source)
    sp.job = state.jobs.submit(JobSpec(title: "Plan the spreads for the map",
      lane: jlBackground, auto: true, reads: paths), spreadWork(initSurveyRequest(specs), places,
      want.spec, made, state.inbox.poster))

proc takeSpreads*(state: var AppState; m: sink Msg) =
  ## The relation records the job asked for last made.
  if m.job == state.spreads.job:
    state.spreads.relations = move m.spreads
    state.spreads.words = move m.spreadWords
    if snReceivers in state.spreads.inputs.needs: state.spreads.words.insert(ReceiversDerived, 0)
    state.spreads.differing = move m.differing
    state.spreads.compared = m.compared
    inc state.spreads.revision

proc queueShots(state: var AppState) =
  ## The listed files whose shots are to be read: seismic, steady, not read
  ## as they are now and not waiting already (later, for one a try given up
  ## on still hangs); and those no longer listed forgotten. Once per change
  ## of the list's entries.
  template x: untyped = state.shots
  if x.listedRev == state.files.entriesRev: return
  x.listedRev = state.files.entriesRev
  var listed: HashSet[string]
  for i in 0 ..< state.files.entries.len:
    template e: untyped = state.files.entries[i]
    # (a signature file is decoded in memory: it has no shots)
    if e.kind.isSeismic and e.kind notin SignatureFileKinds:
      listed.incl e.path
      if e.status == fsSteady and e.path notin x.queued:
        let now = e.path in x.files and x.files[e.path].size == e.size and
          x.files[e.path].modified == e.modified
        if not now:
          if state.stillHangs(e.path): x.later.add (e.path, fs.now() + RetryAfter)
          else: x.pending.add e.path
          x.queued.incl e.path
  var gone: seq[string]
  for path in x.files.keys:
    if path notin listed: gone.add path
  x.forget(state.survey.layers, gone)
  if x.started == MonoTime() and x.pending.len > 0: x.started = fs.now()

proc followShots(state: var AppState) =
  ## Reads the listed files' shots on background jobs, a batch at a time,
  ## while the map can use them (`wantsShots`); a new listing starts again;
  ## a job that does not answer is given up, the file it was on tried again
  ## later and the rest read by the next job.
  template x: untyped = state.shots
  if x.gen != state.files.gen: # another listing
    if x.job != NoJob:
      discard state.jobs.cancel(x.job)
      x.replaced.add x.job
      x.givenUp.add x.job
    x = ShotIndex(gen: state.files.gen, replaced: move x.replaced, stuck: move x.stuck,
      givenUp: move x.givenUp, revision: x.revision + 1, listedRev: -1,
      surveyRev: state.survey.layers.revision)
  if x.surveyRev != state.survey.layers.revision: x.match(state.survey.layers)
  if not state.survey.wantsShots: return
  state.queueShots()
  let now = fs.now()
  var i = 0
  while i < x.later.len:
    if now >= x.later[i].at:
      let path = x.later[i].path
      if not state.stillHangs(path): # (else once that try is back)
        x.stuck.keepItIf(it.path != path)
        x.pending.add path
        x.later.delete(i)
        continue
    inc i
  if x.job != NoJob:
    let info = state.jobs.info(x.job)
    if info.isSome and info.get.state == jsRunning and
        info.get.notAnsweringFor(now) >= StallAfter:
      # The file it is on does not answer: tried again later, the rest now.
      discard state.jobs.cancel(x.job)
      x.replaced.add x.job
      x.givenUp.add x.job
      if x.jobPaths.len > 0:
        x.stuck.add (x.jobPaths[0], x.job)
        x.later.add (x.jobPaths[0], now + RetryAfter)
        x.pending.insert(x.jobPaths[1 .. ^1], 0)
      x.job = NoJob
      x.jobPaths.setLen 0
  # A job given up holds a thread while its drive does not answer: no more
  # than `MaxHanging` of them; the next starts when one comes back.
  if x.givenUp.len > 0: x.givenUp.keepItIf(state.jobs.workingOn(it))
  let waiting = x.job == NoJob and x.pending.len > 0 and x.givenUp.len >= MaxHanging
  if waiting != x.waiting:
    x.waiting = waiting
    inc x.revision
  if x.job == NoJob and x.pending.len > 0 and not waiting:
    let n = min(ShotBatch, x.pending.len)
    x.jobPaths = x.pending[0 ..< n]
    x.pending.delete(0 ..< n)
    var choices: seq[OpenChoice]
    for p in x.jobPaths: choices.add state.openChoices.getOrDefault(p).applied
    x.job = state.jobs.submit(JobSpec(title: "Find the shots in the folder's files",
      lane: jlBackground, auto: true, reads: x.jobPaths), shotsWork(x.gen, x.jobPaths,
      state.indexCache,
      state.inbox.poster, choices))

proc takeShots*(state: var AppState; m: sink Msg) =
  ## A listed file's shots, read by a job of this listing.
  template x: untyped = state.shots
  if m.shotsGen == x.gen:
    let path = m.shots.path
    x.queued.excl path
    x.take(state.survey.layers, move m.shots)
    if x.pending.len == 0 and x.jobPaths.len == 0 and x.later.len == 0:
      x.finished = fs.now()
      let n = x.unplacedShots
      if n > 0 and n != x.unplacedSaid:
        state.log.add(sevInfo, "map", $n & (if n == 1: " shot has" else: " shots have") &
          " no source line and point and " & (if n == 1: "is" else: "are") &
          " not on the map.")
      x.unplacedSaid = n


proc followMapWork*(state: var AppState) =
  ## After every command and drained inbox: the map's jobs follow what they
  ## depend on.
  state.followSpreads()
  state.followShots()
  state.followRecordQc()
  state.followFirstBreaks()
  state.followBreakFilters()
  state.followUnits()
