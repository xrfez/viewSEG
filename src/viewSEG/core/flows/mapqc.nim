## Coordinates first-break picks shared by the overlay, the record check and the map filters.

import std/importutils
import ../[appstate, breakmodel, firstbreakjobs, firstbreaks, inbox, jobs, mapkinds, panels,
  recordqc, selection, session]
from ../reads/files import shownKilled
from ../reads/panels import gatherKind, madeView, sameView, shownBreaks, viewOfPanel
from ../reads/survey import recordPanel
from plots import refreshAround, resample

privateAccess(AppState)
privateAccess(BreakView)
privateAccess(BreakFilterFind)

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

proc keepBreaks*(state: var AppState; found: sink FirstBreaks) =
  ## The first breaks a record's check found for itself (`core/recordqc`): kept
  ## for the overlay, which then does not look for them. A result of the same key
  ## that is not done (a job started at the same time) is given up for it.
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

proc followFirstBreaks*(state: var AppState) =
  ## The first-break overlay's jobs follow what the panels show: a record a
  ## panel with the overlay on shows, as its file's keys and killed traces
  ## are now, is found once (`core/firstbreakjobs`) and kept (the last few
  ## records stay, so stepping back is instant); a result or a job of a key
  ## no panel wants any more (an edit, a join, another record of the same
  ## panel) is dropped, and a job still running is cancelled.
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
    var wantedNow = false
    for (key, _) in wanted:
      if key == b.key: wantedNow = true
      elif b.key.supersededBy(key):
        superseded = true
    # a result no panel wants is kept only when done (to show while another guide's picks are
    # made, or to step back to); a failed one goes, so asking again picks again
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
    # the record's check is finding them itself (`RecordQc.picks`, guided by the record's fit):
    # its answer is kept
    have = have or (not key.guide.given and state.recordQc.job != NoJob and
      state.recordQc.picks and state.recordQc.pickKey == key)
    if not have and s.findsFirstBreaks:
      var b = FirstBreaks(key: key, state: bkComputing, first: traces.a)
      b.job = state.jobs.submit(JobSpec(title: "Find the first breaks of the record shown",
        lane: jlBackground, auto: true, reads: @[s.path]), firstBreaksWork(s.filePtr, s.path,
        key, traces, state.inbox.poster, gather = s.gathered, unitOff = s.gatherUnitOff))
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

proc followBreakFilters*(state: var AppState) =
  ## The map's first-break filters follow the result the overlay shows for the record shown
  ## (`shownBreaks` of its panel), or would show with the overlay on: one result, so the flags
  ## on the map and on the plot are the same traces. Made again only when that changes.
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
