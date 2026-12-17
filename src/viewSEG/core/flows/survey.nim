## The survey's load side and its join. The load side: a survey file loaded on a job and its
## layer taken in, with the window book's size and tick for it; an open file's positions
## read; the O records derived from X records and an open file's records checked against the
## survey; an import's end; the survey copied into the project, kept in its document and
## restored from it; the survey's rows in the project's records database; and the commands
## that update, unload and read the units of the survey. `projectChanged`, which marks the
## project's document changed, is here because it drops the survey copies no layer uses and
## keeps the rest (`keepSurvey`). The join: an import started for an open file or for the map
## alone (`startJoin`, and the join command, `applyCmdJoin`), its plan taken and the job that
## changes the file's keys started (`takeJoinPlan`), that job's result taken (`takeJoined`),
## the readers of the panels that show the file paused for it and resumed, and its end
## (`endJoin`). `clearSurvey` stays in `core/state`, which calls in here and ends the join
## when its job ends.

import std/[importutils, math, monotimes, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
from ../agentlevels import knKeep
import ../[command, coordreport, crsdef, filelist, inbox, jobs, join, jobsurvey, log, mapstate,
  ofile, panels, project, projectjobs, reader, records, session, settings, spread, stationmoves,
  survey, surveycrs, surveyjobs, viewport, windowbook]
import ../records/[jobqueries, storeprotocol, storethread, travelnames]
import ../app/[crsstate, joinreports, surveycount, surveygrids, surveyrequest, surveystate,
  surveywork]
import ../appstate
from ../filekinds import fkP1, fkSps, fkSpsRelation, spsByName
from ../projectjobs/surveyimport import importSurveyWork
from ../reads/files import canonical, copyAt, readAs, recordsAccess, recordsOn,
  recordsWanted
from ../reads/helpers import onTheMap, plural
from ../reads/panels import joinedOf, joinedRelations, surveyLoading
from ../reads/project import contentsListed
from ../reads/settings import isMadeCopy, isMadeO, isMadePath, keeps, keepsX, madeIn,
  mapFileToken, planO, stores
from ../reads/survey import earlierCopy, fileNames, gridFolders, importing, mapCrs, moveBasesOf,
  orphanText, placedAs, stationMoves, surveyXSource, wanted
import base

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(DerivedReceivers)
privateAccess(DerivedEntry)
privateAccess(AutoOPlan)
privateAccess(SurveyState)
privateAccess(Joining)

proc loaded*(state: var AppState; job: JobId; layer: SurveyLayerId; path = ""; error = "")
  ## Finishes one load. A failed read excludes `path` from the import and reports
  ## `error`. The last load ends a map-only import.

proc projectChanged*(state: var AppState)
  ## The project's document changed: written `SaveDelay` later. A survey file the project
  ## named that no layer uses (another of its kind was loaded in its place) is dropped from
  ## it now.

proc adoptMapFile*(state: var AppState; origin: LayerOrigin; path: string;
    resetMissing = false) =
  ## The book's size and tick for `path`, onto the loaded layer, without a layout save.
  ## A file outside the project is left as it is. With `resetMissing`, a layer the book
  ## does not name is shown at scale 1: the live map and the book agree.
  let token = mapFileToken(state.project.dir, path)
  if token.len == 0: return
  let kind = case origin
    of loSurveyFile: mbkSurvey
    of loTraces: mbkTraces
    of loShotLog: mbkShotLog
  let layerKind = case origin
    of loSurveyFile: mlSurveyFile
    of loTraces: mlTraces
    of loShotLog: mlShotLog
  for role in PointRole:
    let bookRole = if role == prReceiver: mbrReceiver else: mbrSource
    let key = MapLayerKey(kind: layerKind, path: path, role: role)
    let at = state.windows.mapAt(token, bookRole, kind)
    if at < 0:
      if resetMissing:
        if not state.map.shown(key): state.map.show(key, true)
        if state.map.scaleOf(key) != 1'f32: state.map.setScale(key, 1)
    else:
      let e = state.windows.mapLayers[at]
      if state.map.shown(key) != e.shown: state.map.show(key, e.shown)
      if state.map.scaleOf(key) != e.scaleOf: state.map.setScale(key, e.scaleOf)

proc readPositions*(state: var AppState; s: Session) =
  ## Reads the source and receiver positions of open file `s` on a job: its
  ## layer of the survey. A derived view has no layer of its own: the file
  ## on disk was read when it was opened.
  if s.derived: return
  let job = state.jobs.submit(JobSpec(title: "Read the positions in " & s.name,
    lane: jlInteractive, reads: @[s.path]), positionsWork(s.filePtr, s.path,
    fileKind(s.file.kind), s.id, s.base, state.inbox.poster))
  state.survey.loading.add Loading(job: job, path: s.path, session: s.id)

proc resetDerived*(state: var AppState) =
  ## The derived O records dropped and their jobs cancelled (the survey went); the count
  ## of runs stays.
  for e in state.derived.entries:
    if e.job != NoJob: discard state.jobs.cancel(e.job)
  state.derived.entries.setLen 0

proc pruneDerived*(state: var AppState) =
  ## Drops the derivations no longer wanted, cancelling their jobs: the survey's when its
  ## X file was unloaded (or another is now first) or an O file loaded, a join's when its
  ## geometry is gone. Nothing of a removed layer stays held.
  template d: untyped = state.derived
  var k = 0
  while k < d.entries.len:
    if not state.wanted(d.entries[k]):
      if d.entries[k].job != NoJob: discard state.jobs.cancel(d.entries[k].job)
      d.entries.delete k
    else: inc k

proc derivedFor*(state: var AppState; source: ref SurveyGeometry; ready: var bool;
    retry = false): ref SurveyGeometry =
  ## The O records derived from the X records of `source` (the survey's X file,
  ## `surveyXSource`, or a join's own geometry), made on a job once for it
  ## (`state.derived`, found by the identity of `source`; one no longer wanted is
  ## dropped); nil for no `source`. `ready` false while the job runs: the check waits
  ## for it (`takeDerived`). A job that ended without them (cancelled, failed) is not
  ## started again but with `retry` (the user asking: a file opened, Retry); `ready` is
  ## false then too, and the cells keep the note why.
  ready = true
  if source.isNil: return nil
  template d: untyped = state.derived
  state.pruneDerived()
  var at = -1
  for i in 0 ..< d.entries.len:
    if d.entries[i].source == source: at = i
  if at < 0:
    d.entries.add DerivedEntry(source: source)
    at = d.entries.high
  if not d.entries[at].relations.isNil: return d.entries[at].relations
  ready = false
  if retry: d.entries[at].failed = ""
  if d.entries[at].job != NoJob or d.entries[at].failed.len > 0: return nil
  inc d.runs
  d.entries[at].job = state.jobs.submit(JobSpec(title: "Derive the receivers' shots from " &
    "the X records", lane: jlBackground, auto: true), deriveReceiversWork(addr source[],
    state.inbox.poster))
  state.survey.checking.add (d.entries[at].job, source)

proc surveyReceivers(state: var AppState; ready: var bool; retry = false): ref SurveyGeometry =
  ## The O records the survey's receiver gathers are checked against: the first loaded
  ## file's with O records, else those derived from its X file (`derivedFor`; `ready`
  ## false while they are made); nil for none.
  ready = true
  let o = state.survey.layers.listedLayer(rdReceiver)
  if o >= 0: state.survey.layers.layers[o].relations
  else: state.derivedFor(state.surveyXSource, ready, retry)

proc checkRecords*(state: var AppState; s: Session; retry = false) =
  ## Checks the records of open file `s` on a job (the Records window's
  ## planned and missing stations): against the survey it was joined with
  ## when that has relation records, else against the loaded relation file;
  ## or clears the check when there is neither. `retry`: the user asks, and O records
  ## whose derivation ended without them are derived again (`derivedFor`).
  if s.noSeismic:
    s.setChecks("", [], []) # nothing of it is on a survey's stations
    return
  var gathers = newSeq[Slice[int]](s.gathers.len)
  var kinds = newSeq[GatherKind](s.gathers.len)
  for i, g in s.gathers: (gathers[i], kinds[i]) = (g.traces, g.kind)
  let j = state.joinedRelations(s.id)
  let opts = state.settings.join
  var wantsReceivers = false
  for r in s.records:
    if r.side == sdReceiver: wantsReceivers = true
  if j >= 0:
    template x: untyped = state.survey.joins[j]
    let g = if x.relations.isNil: x.geometry else: x.relations
    var ready = true
    var orel: ref SurveyGeometry = nil
    if wantsReceivers and g[].relationCount(rdReceiver) == 0:
      # a loaded survey file's X records are the survey's: its O records, or the ones derived
      # from its X file; a join's own geometry is derived from itself alone
      orel = if state.survey.isSurveyFile(g): state.surveyReceivers(ready, retry)
             else: state.derivedFor(g, ready, retry)
    if not ready: return
    let job = state.jobs.submit(JobSpec(title: "Check the records of " & s.name &
      " against the survey imported", lane: jlBackground, auto: true, reads: @[s.path]), checkWork(
      s.filePtr,
      s.id, gathers, addr g[], fileNames(x.files), NoSurveyLayer, state.inbox.poster,
      x.options.traceMatch, kinds, (if orel.isNil: nil else: addr orel[])))
    state.survey.checking.add (job, g)
    if not orel.isNil: state.survey.checking.add (job, orel)
    return
  let r = state.survey.checkLayer
  if r < 0:
    s.setChecks("", [], [])
    return
  template l: untyped = state.survey.layers.layers[r]
  # The O records of a loaded file of their own serve the receiver gathers, else the ones
  # derived from the X file (the one derivation the record shown and the box read too).
  var ready = true
  var orel: ref SurveyGeometry = nil
  if l.relations[].relationCount(rdReceiver) == 0 and
      (wantsReceivers or state.survey.layers.listedLayer(rdReceiver) >= 0):
    orel = state.surveyReceivers(ready, retry)
  if not ready: return
  # The job reads the layer's relations where they are (a copy of a large X
  # file's took a frame per file opened); they are kept until it ends, also
  # when the layer is unloaded meanwhile.
  let job = state.jobs.submit(JobSpec(title: "Check the records of " & s.name & " against " &
    l.name, lane: jlBackground, auto: true, reads: @[s.path]), checkWork(s.filePtr, s.id, gathers,
    addr l.relations[], l.name, l.id, state.inbox.poster, opts.traceMatch, kinds,
    (if orel.isNil: nil else: addr orel[])))
  state.survey.checking.add (job, l.relations)
  if not orel.isNil: state.survey.checking.add (job, orel)

proc retryDerived*(state: var AppState) =
  ## The user asks again (Retry): O records whose derivation ended without them are
  ## derived again, and the records waiting for them checked.
  var failed = false
  for e in state.derived.entries:
    if e.failed.len > 0: failed = true
  if failed:
    for s in state.sessions: state.checkRecords(s, retry = true)

proc takeDerived*(state: var AppState; m: sink Msg) =
  ## The O records derived for the check: kept for their source, and every open file's
  ## records checked again with them; the survey's are the map's planned spreads too.
  if m.derived.isNil: return
  var at = -1
  for i in 0 ..< state.derived.entries.len:
    if state.derived.entries[i].job == m.job: at = i
  if at < 0: return
  state.derived.entries[at].relations = move m.derived
  if state.derived.entries[at].source == state.surveyXSource: inc state.spreads.revision
  for s in state.sessions: state.checkRecords(s)

proc takeChecked*(state: var AppState; m: sink Msg) =
  ## An open file's records checked against the survey it was joined with,
  ## or against a relation file that is still the one loaded, with the
  ## file's keys as they were.
  let i = state.findSession(m.checkedSession)
  if i < 0 or state.sessions[i].keysRevision != m.keysRevision: return
  let joined = state.joinedRelations(m.checkedSession) >= 0
  let r = state.survey.checkLayer
  if (m.againstLayer == NoSurveyLayer and joined) or (not joined and r >= 0 and
      state.survey.layers.layers[r].id == m.againstLayer):
    state.sessions[i].setChecks(m.against, m.planned, m.plannedMissing, m.unlisted,
      m.duplicates)

func importRefusal(state: AppState; path: string): string =
  ## Why survey file `path` is not loaded now: an import is under way that reads a file of
  ## its kind (or the file's kind is not known before it is read); "" when it may be.
  if not state.importing or state.survey.joining.auto: return "" # (the project's own match is none)
  let name = path.extractFilename
  let kinds = state.contentsListed(path)
  let orCancel = if state.inProject and not state.survey.joining.carried: "" else: " or cancel it"
  var first = ""
  for f in state.survey.joining.files:
    if f.kind == jkCsv: continue
    let theirs = state.contentsListed(f.path)
    if first.len == 0: first = f.path.extractFilename
    if f.path == path or kinds == {} or theirs == {} or kinds * theirs != {}:
      return f.path.extractFilename & " is being imported: wait for the import" & orCancel &
        ", then load " & name & "."
  if kinds == {}:
    return "A survey import is under way: wait for it" & orCancel & ", then load " & name & "."

proc placeOfSurvey*(state: AppState; path: string): FilePlace =
  ## Uses the source chosen for the copy or original, or the system kept on the copy.
  result = state.crs.placeOf(path, state.mapCrs, state.gridFolders)
  let i = state.copyAt(path)
  if i < 0: return
  template c: untyped = state.project.doc.survey[i]
  if result.source.isNone and c.original.absolute.len > 0 and c.original.absolute != path:
    let alt = state.crs.placeOf(c.original.absolute, state.mapCrs)
    if alt.source.isSome: result.source = alt.source
  if result.source.isNone and c.crs.isSome: result.source = c.crs

proc putUserCrs(c: var SurveyCopy; chosen: SourceCrs): bool =
  ## Stores `chosen` on `c` when it is not there already. The result says it changed.
  ## What the headers say is not stored.
  let next = some(chosen)
  if c.crs == next: return false
  c.crs = next
  c.crsLater = @[]
  result = true

proc stampChosenCopies*(state: var AppState; before: seq[SurveyCopy]) =
  ## A system chosen for a file just copied, and allowed to be stored when it was chosen,
  ## is kept on that new copy. A file the project already kept keeps the choice it had: a
  ## later keep does not write a session choice over it. What the headers say is not stored.
  if not state.inProject: return
  template p: untyped = state.project
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    let old = earlierCopy(before, c)
    if old >= 0:
      c.crs = before[old].crs
      c.crsLater = before[old].crsLater
    else:
      var chosen = state.crs.storableChose(c.original.absolute)
      if chosen.isNone: chosen = state.crs.storableChose(p.dir.partOf(c.copy))
      if chosen.isSome: discard putUserCrs(c, chosen.get)

proc keepChosenOnCopy*(state: var AppState; path: string; def: CrsDef) =
  ## The choice just applied for `path` is kept on that file's survey copy, when the
  ## project holds one and can be written.
  if not state.inProject or path.len == 0: return
  let next = SourceCrs(def: def, origin: coUser)
  template p: untyped = state.project
  var changed = false
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    if c.original.absolute == path or p.dir.partOf(c.copy) == path:
      if putUserCrs(c, next): changed = true
  if changed: state.projectChanged()

proc dropChosenOnCopy*(state: var AppState; path: string) =
  ## The choice for `path` was taken back: that copy keeps none, so the next open reads
  ## what the file says.
  if not state.inProject or path.len == 0: return
  template p: untyped = state.project
  var changed = false
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    if (c.original.absolute == path or p.dir.partOf(c.copy) == path) and
        c.crs.isSome and c.crs.get.origin == coUser:
      c.crs = none(SourceCrs)
      c.crsLater = @[]
      changed = true
  if changed: state.projectChanged()

proc currentLayer(state: AppState; path: string; lines: JoinOptions; place: FilePlace): int =
  # A map load or a rematch may reuse a layer while the folder list still agrees.
  let i = state.survey.layers.findFile(path)
  let e = state.files.find(path)
  result = -1
  if i >= 0 and e >= 0:
    template layer: untyped = state.survey.layers.layers[i]
    let entry = state.files.entries[e]
    if entry.size == layer.size and entry.modified == layer.modified and
        layer.readAs(lines) and layer.placedAs(place):
      result = i

proc submitSurveyLoad(state: var AppState; path: string; lines: JoinOptions; place: FilePlace;
    ordered, userWrite: bool; choices = SpsChoices()): JobId =
  let spec = initSurveyFileSpec(path, fkUnknown, choices, source = place.source)
  result = state.jobs.submit(JobSpec(title: "Load " & path.extractFilename, lane: jlInteractive,
    reads: @[path], ordered: ordered, cancellable: not state.inProject,
    userWrite: userWrite), surveyWork(spec, state.inbox.poster, lines, place))
  inc state.survey.loadSerial
  state.survey.loading.add Loading(job: result, path: path, order: state.survey.loadSerial)

proc loadSurvey*(state: var AppState; path: string; quiet = false;
    lines = state.settings.join; ordered = false; userWrite = false) =
  ## Loads survey file `path` (canonical) on a job, its text line names made
  ## numbers as the import's options `lines` say, unless it is being loaded
  ## already, or is loaded as the file list says it is now with those
  ## options; `quiet` says nothing then. A file the project keeps is placed from
  ## the system kept on its copy, as a restore is.
  let name = path.extractFilename
  let place = state.placeOfSurvey(path)
  let refusal = state.importRefusal(path)
  if state.surveyLoading(path):
    if not quiet: state.log.add(sevInfo, name, name & " is already being loaded.")
  elif refusal.len > 0:
    state.log.add(sevWarning, name, refusal)
  elif state.currentLayer(path, lines, place) >= 0:
    if not quiet: state.log.add(sevInfo, name, name & " is loaded already, as it is now.")
  else:
    discard state.submitSurveyLoad(path, lines, place, ordered, userWrite)

proc keepsCopy(state: AppState; path: string): bool =
  ## Whether the open project keeps a copy of the survey file `path` (the keep's rule).
  template p: untyped = state.project
  state.inProject and p.doc.survey.anyIt(p.dir.copyOf(it, path))

proc takeSurvey*(state: var AppState; layer: sink SurveyLayer; job: JobId) =
  ## A layer a job made: an open file's positions, kept while the file is
  ## open and its keys are as they were read; or a survey file, in place of
  ## its layer from before; the project's kept copy of a replaced file may supply
  ## the kinds it lacks.
  inc state.survey.loadSerial
  layer.order = state.survey.loadSerial # (a layer no ask made: now)
  for k in 0 ..< state.survey.joining.orders.len: # an import's read: when it was asked
    if job != NoJob and job == state.survey.joining.job and state.survey.joining.orders[k].path == layer.path:
      layer.order = state.survey.joining.orders[k].order
  for i, x in state.survey.loading:
    if x.job == job:
      layer.order = x.order
      state.survey.loading.delete(i)
      break
  let (name, path) = (layer.name, layer.path)
  let origin = layer.origin
  let problems = layer.problems
  case layer.origin
  of loTraces:
    let i = state.findSession(layer.session)
    if i < 0 or state.sessions[i].keysRevision != layer.keysRevision: return
    let placed = layer.points[prSource].len + layer.points[prReceiver].len
    let stations = layer.stationCount(prSource) + layer.stationCount(prReceiver)
    let located = layer.auxLocated
    discard state.survey.layers.add(layer)
    state.adoptMapFile(origin, path)
    if placed == 0:
      # Field records often carry stations only: said once a folder, and not
      # once survey files are loaded.
      let folder = (if located > 0: "only auxiliary coordinates: " else: "no coordinates: ") &
        path.parentDir
      var surveyFiles = false # by index: `anyIt` would copy every layer
      for i in 0 ..< state.survey.layers.layers.len:
        if state.survey.layers.layers[i].origin == loSurveyFile: surveyFiles = true
      if folder notin state.survey.saidPositions and (located > 0 or not surveyFiles):
        state.survey.saidPositions.incl folder
        if located > 0:
          # the headers do give coordinates, on traces that are not seismic
          state.log.add(sevInfo, name, "Only auxiliary traces of " & name & " carry " &
            "coordinates (" & plural(located, "trace") & "), and auxiliary traces " &
            "are not placed on the map.")
        else:
          state.log.add(sevInfo, name, name & " carries no source or receiver coordinates" &
            (if stations > 0: " (its traces name their stations): load its survey files " &
              "(SPS, P1) to place it on the map." else: "."))
    elif problems.len > 0:
      # the same words for the same folder once: a folder of files of one kind does not
      # say them again at every file
      let said = "unplaced: " & path.parentDir & ": " & problems.join("; ")
      if said notin state.survey.saidPositions:
        state.survey.saidPositions.incl said
        state.log.add(sevInfo, name, name & ": " & problems.join("; ") & ". They are left " &
          "off the map.")
  of loShotLog: discard # made with its log's job (`setShotLayer`), never posted as a layer
  of loSurveyFile:
    let dropped = state.survey.droppedLoads.find(job)
    if dropped >= 0: # a cancelled import's: the map stays as it was
      state.survey.droppedLoads.delete(dropped)
      return
    state.crs.unwait(path)
    let failed = state.files.failed.find(path)
    if failed >= 0:
      state.files.failed.delete(failed)
      inc state.files.revision
    let later = state.survey.layers.supersededBy(layer)
    if later >= 0:
      # a file of its kind asked after it is loaded already: the later of the two stays
      let winner = state.survey.layers.layers[later].id
      let other = state.survey.layers.layers[later].name
      let lost = layer.contents - state.survey.layers.layers[later].contents
      let kinds = kindsText(layer.contents * state.survey.layers.layers[later].contents)
      var said = name & " is not kept: " & other & ", asked after it, holds its " & kinds &
        " records, and one file of each kind is loaded at a time."
      let orphans = layer.contents - state.survey.layers.held
      if orphans != {}: said.add " " & orphanText(name, layer.contents, orphans, "was not kept")
      state.log.add(sevWarning, name, said)
      template j: untyped = state.survey.joining
      # (reached only with two interactive jobs running at once, which that lane does not
      # do now)
      if winner in j.added: # the import's: taken off at a cancel, this file is wanted then
        var at = -1
        for k in 0 ..< j.replaced.len:
          if j.replaced[k].by == winner: at = k
        if at < 0:
          j.replaced.add (winner, newSeq[SurveyLayer]())
          at = j.replaced.high
        # of the layers that hold a kind, the newest ask is the one put back at a cancel
        var newest = true
        var k = 0
        while k < j.replaced[at].layers.len:
          if j.replaced[at].layers[k].clashes(layer):
            if j.replaced[at].layers[k].order > layer.order: newest = false
            else:
              j.replaced[at].layers.delete k
              continue
          inc k
        if newest: j.replaced[at].layers.add move(layer)
      state.loaded(job, NoSurveyLayer)
      return
    let again = state.survey.layers.findFile(path) >= 0
    let placedWords = coordWords(layer.placed, name, mapLoad = true)
    var text = "Loaded " & name & " (" & $layer.kind & ")" & (if again: " again" else: "") &
      ": " & layer.summary & "." & (if problems.len > 0: " " & problems.join("; ") & "." else: "")
    var lost = 0
    for c in layer.counts: lost += c.missing + c.zero + c.moved
    let wasKey = state.survey.checkKey
    # An import's layer in place of the same file's keeps the one it
    # replaces until the import ends: a cancel or a failure puts it back.
    template j: untyped = state.survey.joining
    let ours = j.loads.find(job) >= 0 or (job != NoJob and job == j.job)
    var replaced: seq[SurveyLayer] = @[]
    let nowHolds = layer.contents
    let id = state.survey.layers.add(layer, replaced)
    state.adoptMapFile(origin, path)
    var orphaned = false
    let heldNow = state.survey.layers.held
    for k in 0 ..< replaced.len: # by index: a layer is large
      template r: untyped = replaced[k]
      if r.path != path:
        text.add " It replaces " & r.name & ": one " & kindsText(r.contents * nowHolds) &
          " file is loaded at a time."
        let orphans = (r.contents - nowHolds) - heldNow
        if orphans != {} and not (ours and state.keepsCopy(r.path)):
          orphaned = true
          text.add " " & orphanText(r.name, r.contents, orphans, "went with it")
    if ours and replaced.len > 0: j.replaced.add (id, move replaced)
    state.pruneDerived() # (an O file loaded: the survey's derivation serves no more)
    state.log.add(if lost > 0 or orphaned: sevWarning else: sevInfo, name, text)
    # An import's own read logs its placing lines once, when the import ends.
    if job == NoJob or job != state.survey.joining.job:
      for (severity, words) in placedWords: state.log.add(severity, name, words)
    if state.survey.checkLayer >= 0 and state.survey.checkKey != wasKey:
      for s in state.sessions: # against the relation file now loaded
        if state.survey.joining.job != NoJob and state.survey.joining.session == s.id:
          state.survey.joining.checkLater = true # its import checks it once, at its end
        elif state.joinedRelations(s.id) < 0: state.checkRecords(s)
    state.loaded(job, id)

proc dropLeftOut(state: var AppState): bool
proc showKeptCopies(state: var AppState; keeping: bool)
proc keptCopyUse(state: AppState): seq[string]
proc makeO*(state: var AppState; plan: AutoOPlan)
  ## Starts the job that makes the O file of `plan` (`autoOWork`); its end loads the file and
  ## the project keeps it (`finishAutoO`). The O file made before is off the map at once, also
  ## when none is made (no project to keep it in, an agent's import).

proc finishImport*(state: var AppState) =
  ## The import ends once its match and all its reads have finished. For successful files,
  ## what it did, the points on the map and the traces matched, is said in
  ## the log and kept for the dialog. A file a map-only import could not read
  ## leaves the map here unless cancelled. A project's match uses its held survey.
  template j: untyped = state.survey.joining
  let showKept = state.dropLeftOut()
  let plan = state.planO(j)
  var words = j.words
  if j.auto: words.add state.keptCopyUse()
  var flaggedStationRanges: seq[FlaggedStationRange] = @[]
  if j.outcome != joCancelled and j.outcome != joFailed and not j.auto:
    words.insert(state.onTheMap(j.files), 0)
  let matchWords = if j.fromHeldImport and words.len > 0: words[0 ..< words.high] else: words
  let i = state.findSession(j.session)
  let unmatched = if j.outcome == joJoined: j.plan.unmatched.len else: 0
  case j.outcome
  of joJoined, joNothing:
    # A carried rematch that matched nothing is the drop line below, once:
    # not this line as well.
    if i >= 0 and not (j.carried and j.outcome == joNothing):
      let s = state.sessions[i]
      state.log.add(if j.outcome == joNothing: sevWarning else: sevInfo, s.name,
        (if j.outcome == joNothing: "The survey matches none of the traces of " & s.name
          elif j.auto: "Matched " & s.name & " to the project's survey, without reading a " &
            "survey file"
          else: "Survey imported for " & s.name) & " (" & fileNames(j.files) & "): " &
        matchWords.join(" "))
  of joMapOnly:
    state.log.add(sevInfo, "survey", "Survey imported (" & fileNames(j.files) & "): " &
      words.join(" "))
  of joCancelled:
    if not j.carried and words.len > 0: state.log.add(sevInfo, j.name, words[0])
  of joFailed:
    if not j.carried and words.len > 0: state.log.add(sevError, j.name, words.join(" "))
  of joNone: discard
  if j.carried:
    case j.outcome
    of joJoined:
      state.log.add(sevInfo, j.name, j.name & " kept the survey join.")
    of joNothing:
      state.log.add(sevWarning, j.name, j.name & " dropped the survey join: the survey " &
        "matches none of its traces.")
      words.setLen 0 # the plan's "keys changed" was not applied; the line says it
    of joFailed, joCancelled:
      # One sentence, not the words again (they would say the same thing).
      let why = if j.outcome == joCancelled: "the match was cancelled."
                elif words.len > 0: "the match failed: " & words[0] & "."
                else: "the match failed."
      state.log.add(sevWarning, j.name, j.name & " dropped the survey join: " & why)
      words.setLen 0
    of joMapOnly, joNone: discard
  # Placing lines, once a file, after the summary so it does not say them twice.
  if j.outcome in {joJoined, joNothing} and not j.carried and (not j.auto or j.fromHeldImport):
    for c in j.survey.coords:
      let name = c.path.extractFilename
      for (severity, text) in coordWords(c.report, name):
        if not j.auto: state.log.add(severity, name, text)
        words.add text
    for c in j.survey.coords.mitems:
      let first = words.len
      words.moveFlaggedStationWords(c.report)
      flaggedStationRanges.add FlaggedStationRange(path: c.path,
        rows: first + 2 ..< words.len)
  elif j.outcome == joMapOnly:
    for f in j.files:
      let layer = state.survey.layers.findFile(f.path)
      if layer >= 0:
        let summary = mapImportFlagWords(state.survey.layers.layers[layer].placed,
            f.path.extractFilename)
        if summary.len > 0: words.add summary
  state.survey.joinReports.publish(JoinReport(session: j.session, name: j.name, outcome: j.outcome,
    words: words, flaggedStationRanges: flaggedStationRanges, unmatched: unmatched,
    heldAtJoin: j.held), replacesImport = j.fromHeldImport or not (j.auto or j.carried))
  if showKept: state.showKeptCopies(false)
  var made = plan
  made.options = j.options
  state.survey.joining = Joining()
  if made.sources.len > 0: state.makeO(made)

proc keptCopyUse(state: AppState): seq[string] =
  ## What a match to the project's survey takes from the copies shown in place of files
  ## the last import could not read, in a sentence each.
  for copy in state.survey.keptShown:
    let i = state.survey.layers.findFile(copy)
    if i >= 0:
      template l: untyped = state.survey.layers.layers[i]
      var parts: seq[string] = @[]
      if l.points[prSource].len > 0: parts.add plural(l.points[prSource].len, "source point")
      if l.points[prReceiver].len > 0:
        parts.add plural(l.points[prReceiver].len, "receiver point")
      if l.relationRuns > 0: parts.add plural(l.relationRuns, "relation record")
      if parts.len > 0:
        result.add "It uses the " & parts.join(" and ") & " of the project's kept copy of " &
          copy.extractFilename & ", whose original the last import could not read."

proc omitUnread(state: var AppState; path, reason: string) =
  template j: untyped = state.survey.joining
  j.files.keepItIf(it.path != path)
  if path notin j.leftOut: j.leftOut.add path
  j.words.add cannotLoadWords(path, reason)

proc dropFiles(state: var AppState; paths: seq[string]) =
  let wasKey = state.survey.checkKey
  var gone = false
  for path in paths:
    let i = state.survey.layers.findFile(path)
    if i >= 0 and state.survey.layers.remove(state.survey.layers.layers[i].id):
      gone = true
  if not gone: return
  state.pruneDerived()
  state.followMap()
  if state.survey.checkKey != wasKey:
    for s in state.sessions:
      if state.joinedRelations(s.id) < 0: state.checkRecords(s)

proc dropLeftOut(state: var AppState): bool =
  template j: untyped = state.survey.joining
  if j.outcome == joCancelled: return false
  if not (j.auto or j.carried): state.survey.keptShown.setLen 0
  if j.leftOut.len == 0: return false
  state.dropFiles(j.leftOut)
  state.survey.unread = move j.leftOut
  result = true

proc loaded*(state: var AppState; job: JobId; layer: SurveyLayerId; path = ""; error = "") =
  ## Finishes one load. A failed read excludes `path` from the import, reports
  ## `error`, and its older layer goes when the import ends. The last load ends
  ## a map-only import.
  template j: untyped = state.survey.joining
  let at = j.loads.find(job)
  if at >= 0:
    j.loads.delete(at)
    if layer != NoSurveyLayer:
      j.added.add layer
    elif error.len > 0:
      state.omitUnread(path, error)
      if j.files.len == 0:
        j.outcome = joFailed
        j.words[0] = "The survey import failed."
    if j.loads.len == 0 and j.waits: state.finishImport()
  elif job != NoJob and job == j.job and layer != NoSurveyLayer:
    j.added.add layer # a layer the import's read made (taken out again at a cancel)

proc keepSurvey*(state: var AppState; files: seq[JoinFile]; resume: seq[ImportFile] = @[];
  before: seq[SurveyCopy] = @[]; importData = none(SurveyImport); mapOnly = false;
  grids = none(SurveyGrids))
  ## Copies `files` into the project and keeps them in its document, on a background job
  ## (`startSurveyCopy`). With `importData`, the import's options, units and notes are
  ## written to the document at once; `resume`, `before`, `mapOnly` and `grids` go to the
  ## job as they are.

proc projectChanged*(state: var AppState) =
  ## The project's document changed: written `SaveDelay` later. A survey file the project
  ## named that no layer uses (another of its kind was loaded in its place) is dropped from
  ## it now.
  template p: untyped = state.project
  if p.unused.len > 0:
    var kept: seq[SurveyCopy] = @[]
    var looks: seq[OriginalLook] = @[]
    for n, c in p.doc.survey:
      if c.copy notin p.unused:
        kept.add c
        if n < p.originals.len: looks.add p.originals[n]
    p.doc.survey = kept
    p.originals = looks
    p.unused.setLen 0
  inc state.project.docRev
  inc state.project.revision
  state.project.changedAt = getMonoTime()

proc submitSurveyFill*(state: var AppState; geo: ref SurveyGeometry;
    identity: string; preplot: ref SurveyPreplot) =
  ## Queues the retained survey's stations and counts in order on its store.
  if not state.inProject: return
  if not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  if state.recordsPath != wanted: return
  let access = state.recordsAccess
  if access.isNone or access.store != state.recordsStore: return
  let keep = state.survey.surveyCount.sameWritten(identity)
  let old = state.survey.surveyCount.writtenGeometry
  let job = state.jobs.submit(fillSurveySpec(state.recordsPath), fillSurveyWork(access,
    addr geo[], keep, state.inbox.poster, addr preplot[], if old.isNil: nil else: addr old[]))
  state.holdGeometry(job, old)
  state.holdRef(job, preplot)
  state.holdGeometry(job, geo)
  state.survey.surveyDbJobs.add job
  state.survey.surveyCount.noteWritten(identity, geo)

proc submitSurveyClear*(state: var AppState) =
  ## One background clear of the survey's job rows. Nothing is submitted when the
  ## project database is not the one open, or when the project has no id.
  if not state.inProject: return
  if not isProjectId(state.project.doc.id): return
  let wanted = recordsWanted(state)
  if wanted.len == 0 or wanted == state.userRecordsPath: return
  if not state.recordsOn or state.recordsStore == NoStore: return
  if state.recordsPath != wanted: return
  let access = state.recordsAccess
  if access.isNone or access.store != state.recordsStore: return
  let id = state.jobs.submit(surveyClearSpec(state.recordsPath),
    surveyClearWork(access, state.inbox.poster))
  state.survey.surveyDbJobs.add id

proc projectSurveyAccess(state: AppState): RecordsAccess =
  # The store's open request is enqueued before a restore can ask for its pages.
  if state.recordsPath == state.recordsWanted and state.recordsPath != state.userRecordsPath:
    result = RecordsAccess(link: state.records.link, store: state.recordsStore)

proc refuseProjectImport(state: var AppState; request: SurveyKeep): bool

proc submitRestore(state: var AppState; access: RecordsAccess; layers: bool) =
  template p: untyped = state.project
  p.survey = srLoading
  p.surveyJob = state.jobs.submit(JobSpec(title: "Load the project's survey",
    lane: jlBackground, exclusive: @[state.recordsPath], ordered: true, cancellable: false),
    restoreWork(access, p.dir, p.doc, state.placeOfSurvey(""), layers,
      state.inbox.poster))
  state.survey.surveyDbJobs.add p.surveyJob
  inc p.revision

proc restoreSurvey*(state: var AppState; layers: bool) =
  ## Reads the held survey for this project on a background job.
  let access = state.projectSurveyAccess
  if access.isNone: return
  # Report invalid inputs in an interrupted import without replaying it.
  discard state.refuseProjectImport(SurveyKeep(resume: state.project.doc.importing))
  state.submitRestore(access, layers)

proc askHeldSurvey*(state: var AppState) =
  ## At a project's open: asks its records database for the survey files it holds, and
  ## restores the survey only when it holds one (`takeHeldAsk`). One that holds none
  ## starts no job and says nothing: the map stays empty.
  let access = state.projectSurveyAccess
  if access.isNone: return
  discard state.refuseProjectImport(SurveyKeep(resume: state.project.doc.importing))
  let request = state.records.send(Request(store: access.store, kind: rqHeldSurveyFiles))
  if request == NoRequest: state.submitRestore(access, layers = true)
  else: state.survey.askedHeld(request)

proc takeHeldAsk*(state: var AppState; ans: Answer;
    empty: proc (state: var AppState) {.nimcall.}): bool =
  ## Takes the answer to `askHeldSurvey`, calling `empty` when the database holds
  ## no files. A failed query starts the restore to report why. False for other requests.
  result = state.survey.tookHeld(ans.request)
  if not result: return
  let access = state.projectSurveyAccess
  if not access.isNone and access.store == ans.store and state.project.surveyJob == NoJob:
    if ans.kind != akOk or ans.surveyFiles.len > 0: state.submitRestore(access, layers = true)
    else: empty(state)

proc reportUnread*(state: var AppState) =
  ## Completes the import report and Messages from the final copies and their map layers.
  template p: untyped = state.project
  for path in state.survey.unread:
    let name = path.extractFilename
    var sentence = "Nothing from " & name & " is shown."
    for c in p.doc.survey:
      let copy = p.dir.partOf(c.copy)
      let i = state.survey.layers.findFile(copy)
      if i >= 0 and p.dir.copyOf(c, path):
        sentence = "The project's kept copy of " & name & " is shown with " &
          state.survey.layers.layers[i].summary & "."
        state.survey.keptShown.add copy
        break
    state.log.add(sevInfo, "survey", sentence)
    state.survey.joinReports.addImportWord(sentence)
  state.survey.unread.setLen 0

proc showKeptCopies(state: var AppState; keeping: bool) =
  # Report unread files once any active survey work finishes.
  template p: untyped = state.project
  if keeping or p.surveyJob != NoJob: p.layersAfterKeep = true
  else: state.reportUnread()

proc recoverImport(state: var AppState) =
  ## Removes the unsuccessful import's layers and reloads the previous survey, if any.
  template p: untyped = state.project
  state.dropFiles(p.doc.importing.mapIt(it.original.absolute))
  p.doc.importing.setLen 0
  state.projectChanged()
  state.showKeptCopies(keeping = false)

func alreadyAsksAgain(why: string): bool =
  # `why` already ends with the retry advice, apart from a final period or spaces.
  const Advice = "import the survey again"
  var n = why.len
  while n > 0 and why[n - 1] in {'.', ' '}: dec n
  result = n >= Advice.len and
    cmpIgnoreCase(why.substr(n - Advice.len, n - 1), Advice) == 0

proc keepFailed*(state: var AppState; why: string) =
  ## Says that the survey could not be kept in the project, and `why`. An import's
  ## report carries it and asks once for the import to be tried again.
  template p: untyped = state.project
  let imported = p.doc.hasImport
  let sayAgain = imported and not why.alreadyAsksAgain
  let tail =
    if sayAgain: ". Import the survey again."
    elif imported and why.len > 0 and why[^1] == '.': ""
    else: "."
  let sentence = "The survey could not be kept in the project " & p.doc.name & ": " &
    why & tail
  state.log.add(sevError, "project", sentence) # (before the sentences it leads to)
  if imported:
    state.survey.joinReports.addImportWord(sentence)
    state.recoverImport()
  else: state.reportUnread() # (a remake of the store: no restore follows)

proc markImporting*(state: var AppState; files: seq[JoinFile])
  ## Writes the import to the project document at once (its files, as
  ## their originals, with SPS choices, options and units): a close or a quit before
  ## the copy is whole leaves it there, and the next open copies it.
proc dropMadeLayers*(state: var AppState)
  ## The O file made before is taken off the map: its X file is not the survey's any more.

proc keptChoices(state: AppState; path: string): SpsChoices =
  template p: untyped = state.project
  result = SpsChoices()
  for i in countdown(p.doc.survey.high, 0):
    if p.dir.copyOf(p.doc.survey[i], path): return p.doc.survey[i].choices

proc fileReads(state: AppState; files: var openArray[JoinFile];
    places: openArray[FilePlace] = []): SurveyRequest =
  # The door's kind is for request validation. The worker checks the file's bytes.
  var specs: seq[SurveyFileSpec] = @[]
  for k, f in files.mpairs:
    let source = if k < places.len: places[k].source else: none(SourceCrs)
    let kind = case f.kind
      of jkSps: fkSps
      of jkP1: fkP1
      of jkCsv: fkUnknown
    let choices = importChoices(f.choices, state.keptChoices(f.path))
    f.choices = some(choices)
    specs.add initSurveyFileSpec(f.path, kind, choices, source = source)
  initSurveyRequest(specs)

func copyReads(dir: string; copies: openArray[SurveyCopy]): SurveyRequest =
  # Reread each copy with its own SPS choices and source system.
  var specs: seq[SurveyFileSpec] = @[]
  for c in copies:
    specs.add initSurveyFileSpec(dir.partOf(c.copy), fkUnknown, c.choices, source = c.crs)
  initSurveyRequest(specs)

proc refuseProjectImport(state: var AppState; request: SurveyKeep): bool =
  # Only new inputs count. An unchanged copy can be read while rebuilding the store.
  template p: untyped = state.project
  var inputs: seq[JoinFile] = @[]
  if request.update:
    for i in 0..<min(p.doc.survey.len, p.originals.len):
      let original = p.originals[i]
      if original.state == osChanged:
        var file = p.doc.survey[i].joinFile(p.dir)
        file.path = original.path
        inputs.add file
  else:
    for entry in request.resume:
      var file = entry.joinFile
      file.path = entry.original.displayName
      inputs.add file
  let problem = state.fileReads(inputs).relationProblem
  result = problem.len > 0
  if result:
    state.log.add(sevWarning, "commands", problem)

proc startSurveyCopy(state: var AppState; request: SurveyKeep) =
  template p: untyped = state.project
  if state.refuseProjectImport(request):
    if request.resume.len > 0:
      p.layersAfterKeep = false
      state.showKeptCopies(keeping = false)
    return
  var files = request.files
  var pendingO: seq[string] = @[]
  if state.autoPlan.staging.len > 0: pendingO.add state.autoPlan.staging
  if state.autoAwaits.len > 0: pendingO.add state.autoAwaits
  let made = request.madePath.len > 0
  if made:
    if not request.sources.allIt(p.keepsX(it)):
      state.dropMadeLayers()
      state.log.add(sevWarning, "O file", request.madePath.extractFilename &
        " is not kept in the project: the survey's X file is not the one it was made from any more.")
      return
    for c in p.doc.survey:
      if not c.isMadeCopy and c.copy notin p.unused:
        files.add c.joinFile(p.dir)
    files.add JoinFile(path: request.madePath, kind: jkSps)
  p.survey = srKeeping
  if request.importData.isSome:
    let data = request.importData.get
    p.doc.options = data.options
    p.doc.units = data.units
    p.doc.notes = data.notes
    p.doc.imported = getTime()
    state.markImporting(request.files)
    state.projectChanged()
  let resource = @[p.dir.partOf(SurveyFolder)]
  if request.update:
    p.offer = false
    p.surveyJob = state.jobs.submit(JobSpec(title: "Update the project's survey",
      lane: jlBackground, exclusive: resource, ordered: true, cancellable: false,
      userWrite: true),
      updateSurveyWork(p.dir, p.doc.survey, copyReads(p.dir, p.doc.survey), p.originals,
        state.inbox.poster, pendingO))
  else:
    let found = p.folders.filterIt(it.state == psFound).mapIt(it.path)
    let existing = if request.before.len > 0: request.before else: p.doc.survey
    let reads = state.fileReads(files)
    p.surveyJob = state.jobs.submit(JobSpec(title: "Keep the survey in the project",
      lane: jlBackground, exclusive: resource, ordered: true, cancellable: false,
      userWrite: not request.mapOnly),
      keepSurveyWork(p.dir, files, reads, existing, copyReads(p.dir, existing),
        state.inbox.poster, request.resume, found, relationsOnly = made,
        mergeKinds = request.importData.isSome or request.resume.len > 0, pendingO = pendingO,
        mapOnly = request.mapOnly, grids = request.grids))
  inc p.revision

proc keepSurvey*(state: var AppState; files: seq[JoinFile]; resume: seq[ImportFile] = @[];
    before: seq[SurveyCopy] = @[]; importData = none(SurveyImport); mapOnly = false;
    grids = none(SurveyGrids)) =
  state.startSurveyCopy SurveyKeep(files: files, resume: resume, before: before,
    importData: importData, mapOnly: mapOnly, grids: grids)

proc markImporting*(state: var AppState; files: seq[JoinFile]) =
  ## Writes the import to the project document at once (its files, as
  ## their originals, with SPS choices, options and units): a close or a quit before
  ## the copy is whole leaves it there, and the next open copies it.
  template p: untyped = state.project
  p.doc.importing.setLen 0
  for f in files:
    if p.doc.importing.len < 4096:
      p.doc.importing.add ImportFile(kind: f.kind, role: f.role, original: placeOf(p.dir, f.path),
        choices: f.kind.choicesFor(f.choices.get(SpsChoices())))

proc dropMadeLayers*(state: var AppState) =
  ## The O file made before is taken off the map: its X file is not the survey's any more.
  var ids: seq[SurveyLayerId] = @[]
  for i in 0 ..< state.survey.layers.layers.len:
    if state.isMadeO(state.survey.layers.layers[i]): ids.add state.survey.layers.layers[i].id
  for id in ids: discard state.survey.layers.remove(id)
  if ids.len > 0: state.pruneDerived()

proc makeO*(state: var AppState; plan: AutoOPlan) =
  ## Starts the job that makes the O file of `plan` (`autoOWork`); its end loads the file and
  ## the project keeps it (`finishAutoO`). The O file made before is off the map at once, also
  ## when none is made (no project to keep it in, an agent's import).
  if plan.staging.len == 0:
    let said = "No O file is made (" & plan.why & "): receiver gathers and the receiver-side " &
      "reports take the receivers' shots from the X records."
    state.oOutcome = said
    state.oPath = ""
    state.log.add(sevInfo, "O file", said)
    return
  state.dropMadeLayers()
  state.autoSink = AutoOSink(sources: plan.sources, targets: @[plan.staging])
  state.autoPlan = plan
  state.oOutcome = ""
  state.oPath = ""
  state.log.add(sevInfo, "O file", "The import brought X records and no O records: making " &
    "the O file from the X records of " & plan.names.join(", ") & " into the project.")
  var addresses: seq[ptr SurveyGeometry]
  for g in plan.geometries: addresses.add addr g[]
  state.autoJob = state.jobs.submit(autoOSpec(plan.names[0],
    @[plan.projectDir.partOf(SurveyFolder)], userWrite = not plan.mapOnly), autoOWork(addresses,
        initSurveyFileSpec(plan.sources[0], fkUnknown), addr state.autoSink[]))
  for g in plan.geometries: state.holdGeometry(state.autoJob, g)
  state.holdRef(state.autoJob, state.autoSink)

proc keepMadeO*(state: var AppState; path: string; sources: seq[string]; mapOnly: bool) =
  ## Keep the generated O in survey order, after checking that its X is still accepted.
  template p: untyped = state.project
  if p.dir.len == 0 or not path.startsWith(p.dir.madeIn & DirSep): return
  state.startSurveyCopy SurveyKeep(madePath: path, sources: sources, mapOnly: mapOnly)

proc addHeldLayer(state: var AppState; layer: sink SurveyLayer) =
  ## Places a layer rebuilt from the held survey in the map's load order.
  inc state.survey.loadSerial
  layer.order = state.survey.loadSerial
  let path = layer.path
  var replaced: seq[SurveyLayer] = @[]
  discard state.survey.layers.add(move layer, replaced, held = true)
  state.adoptMapFile(loSurveyFile, path)

proc replaceHeldLayers*(state: var AppState; layers: var seq[SurveyLayer]) =
  ## Replaces the previous survey layers with the ones read from the held set.
  var previous = initHashSet[string]()
  for f in state.project.doc.survey: previous.incl f.original.absolute
  for l in layers: previous.incl l.path
  for path in previous:
    var i = state.survey.layers.findFile(path)
    while i >= 0:
      discard state.survey.layers.remove(state.survey.layers.layers[i].id)
      i = state.survey.layers.findFile(path)
  for layer in layers.mitems: state.addHeldLayer(move layer)
  state.pruneDerived()

proc reportHeldCoordinates*(state: var AppState; mapOnly: bool) =
  ## Logs placement results for held survey files. Only a direct match has a full report.
  for c in state.project.joinSurvey.coords:
    let name = c.path.extractFilename
    for (severity, words) in coordWords(c.report, name, mapLoad = mapOnly):
      state.log.add(severity, name, words)

proc publishHeldMapImport*(state: var AppState; sentence: string) =
  ## Publishes a map-only import with short station warnings from the rebuilt layers.
  var words = @[sentence, "No seismic file is open, so no trace was matched."]
  for c in state.project.joinSurvey.coords:
    let warning = mapImportFlagWords(c.report, c.path.extractFilename)
    if warning.len > 0: words.add warning
  state.survey.joinReports.publish(JoinReport(outcome: joMapOnly, words: words),
    replacesImport = true)

func names(files: openArray[SurveyCopy]; c: SurveyCopy): bool =
  ## Whether `files` names the original of `c` (by its path in the project, or where it was).
  for f in files:
    if f.original.absolute == c.original.absolute or
        (f.original.path.len > 0 and f.original.path == c.original.path):
      return true

proc adoptSurveyOriginals*(state: var AppState; files: openArray[SurveyCopy])

proc adoptHeld*(state: var AppState; news: var ProjectNews; imported: bool) =
  ## Only the database's files take part in the live survey. Preserve the other entries
  ## for saving, including files absent from a replacement database.
  template p: untyped = state.project
  if imported: state.adoptSurveyOriginals(news.heldFiles)
  else: p.doc.unheld.add p.doc.survey
  p.doc.unheld.keepItIf(not news.heldFiles.names(it))
  p.doc.survey = move news.heldFiles
  if imported:
    p.doc.options = news.importOptions
    p.doc.units = news.importUnits
    p.doc.imported = getTime()
    p.doc.importing.setLen 0
    state.projectChanged()

proc adoptSurveyOriginals*(state: var AppState; files: openArray[SurveyCopy]) =
  ## Retains prior look results for the latest reading of each original and marks newly
  ## read originals without opening them again.
  template p: untyped = state.project
  if p.originalsJob != NoJob: discard state.jobs.cancel(p.originalsJob)
  p.originalsJob = NoJob
  var looked = initTable[(string, uint64), OriginalLook]()
  for i in 0 ..< min(p.doc.survey.len, p.originals.len):
    let c = p.doc.survey[i]
    if p.originals[i].state != osLooking:
      looked[(c.original.absolute, c.full)] = p.originals[i]
  p.originals = newSeqOfCap[OriginalLook](files.len)
  let latest = latestSurveyOriginals(files)
  for i, c in files:
    let path = c.original.absolute
    let imported = OriginalLook(state: osAsCopied, path: path, size: c.size, modified: c.modified)
    p.originals.add(if latest[i]: looked.getOrDefault((path, c.full), imported) else: imported)
  p.offer = p.originals.anyIt(it.state == osChanged)

func overwriteSurveyWords*(doc: ProjectDoc; files: openArray[JoinFile]): string =
  ## Describes the project's held survey before an overwrite starts reading `files`. The
  ## sentence on relations is added only when no file named is a relation file by its name.
  let xFiles = doc.survey.countIt(scXRecords in it.onlyKinds)
  result = "Replaces the whole survey (R " & $doc.store.receivers & ", S " &
    $doc.store.sources & ", X: " & $xFiles & (if xFiles == 1: " file)." else: " files).")
  if not files.anyIt(it.kind == jkSps and spsByName(it.path) == fkSpsRelation):
    result.add " Without incoming relations, the project then holds no relations."

proc startHeldImport*(state: var AppState; files: seq[JoinFile]; cmd: Command; session: SessionId) =
  ## Merges or overwrites selected originals on a project job. The map takes the committed
  ## survey after the database restore.
  template p: untyped = state.project
  let access = state.projectSurveyAccess
  if access.isNone:
    state.ignore(cmd, "the project's records database is unavailable")
    return
  var specs: seq[SurveyFileSpec] = @[]
  var places = initTable[string, FilePlace]()
  var paths: seq[string] = @[]
  for file in files:
    if file.path in paths: continue
    var place = state.placeOfSurvey(file.path)
    paths.add file.path
    let kept = state.copyAt(file.path)
    let choices = if kept >= 0: p.doc.survey[kept].choices else: SpsChoices()
    if kept >= 0: place.source = p.doc.survey[kept].crs
    places[file.path] = place
    specs.add initSurveyFileSpec(file.path, fkUnknown, file.choices.get(choices),
      source = place.source)
  let i = state.findSession(session)
  let title = if i < 0: "Import the survey" else: "Import the survey for " & state.sessions[i].name
  let fileUnit = if i < 0: suNotGiven else: headerUnitOf(state.sessions[i].crs)
  let old = if p.geometry.isNil: nil else: addr p.geometry[]
  let mode = if cmd.overwrite: simOverwrite else: simMerge
  if mode == simOverwrite:
    state.log.add(sevInfo, "survey", overwriteSurveyWords(p.doc, files))
  p.survey = srKeeping
  p.surveyJob = state.jobs.submit(JobSpec(title: title, lane: jlBackground,
    reads: paths, exclusive: @[state.recordsPath], ordered: true, cancellable: false,
        userWrite: true),
    importSurveyWork(access, p.dir, p.doc, initSurveyRequest(specs, mode), cmd.joinOptions,
      cmd.joinUnits, fileUnit, session, old, state.placeOfSurvey(""), places, state.inbox.poster))
  state.holdGeometry(p.surveyJob, p.geometry)
  state.survey.surveyDbJobs.add p.surveyJob
  inc p.revision

# ------------------------------------------------------------------ join --

func knownDatumless(state: AppState; path: string): bool =
  ## Whether survey file `path` is already known to give latitude and longitude and to name
  ## no datum, with a project system set and no system chosen for it. A file not yet read is
  ## not known here: the UI thread does not read it.
  if state.mapCrs.isNone or state.placeOfSurvey(path).source.isSome: return false
  let i = state.survey.layers.findFile(path)
  if i < 0: return false
  template l: untyped = state.survey.layers.layers[i]
  l.origin == loSurveyFile and l.headLatLon and l.headCrs.epsg == 0 and
    l.headCrs.datumEpsg == 0 and l.headCrs.datum.len == 0

proc startJoin*(state: var AppState; i: int; cmd: Command; carried = false) =
  ## An import reads its files even when they are on the map. With seismic open,
  ## joinReadWork builds the layers and plans the match. Otherwise each survey load
  ## builds its layer. Only a carried rematch can reuse a layer and its relations.
  ## `i` is the open file's index in `sessions`, or -1 when none is open. `carried` is the
  ## match made again for a file that was opened again: its job can be cancelled, is not a
  ## write the user asked for, and its report does not replace the import's.
  ## Resolves the SPS choices and refuses two known X files before submitting a read.
  var files: seq[JoinFile]
  var reads = if i >= 0: @[state.sessions[i].path] else: @[]
  for f in cmd.joinFiles:
    if f.path.len > 0:
      var c = f
      c.path = canonical(f.path)
      # the O file the program made is not one of the files chosen: it is made again
      if c.path notin reads and not (cmd.joinFiles.len > 1 and state.isMadePath(c.path)):
        reads.add c.path
        files.add c
  if files.len == 0:
    state.ignore(cmd, "no survey file was named")
    return
  let problem = state.fileReads(files).relationProblem
  if problem.len > 0:
    state.log.add(sevWarning, "commands", problem)
    return
  let keep = not carried and state.inProject and stores(cmd.origin, knKeep, state.agentLevel) and
    files.allIt(it.kind != jkCsv)
  if cmd.overwrite and not keep:
    state.ignore(cmd, "overwrite requires a project import of SPS or SEG P1 files")
    return
  if keep:
    for f in files:
      if state.knownDatumless(f.path):
        let sentence = onMapDatumWords(f.path.extractFilename)
        state.log.add(sevError, f.path.extractFilename, cannotLoadWords(f.path, sentence))
        state.survey.joinReports.publish(JoinReport(session: cmd.joinFile,
          outcome: joFailed, words: @[sentence]), replacesImport = true)
        return
    state.startHeldImport(files, cmd, if i >= 0: state.sessions[i].id else: NoSession)
    return
  if carried and not state.project.geometry.isNil and
      files.allIt(state.copyAt(it.path) >= 0):
    let id = state.sessions[i].id
    if id notin state.project.queue: state.project.queue.add id
    return
  # one file of each kind: of two the list names, the later is used (as far as the file list
  # says what a file holds; the rest is decided as their layers come)
  var taken: set[SurveyContent] = {}
  var unused = newSeq[bool](files.len)
  for k in countdown(files.high, 0):
    let kinds = state.contentsListed(files[k].path)
    if kinds * taken != {}:
      unused[k] = true
      state.log.add(sevWarning, "survey", files[k].path.extractFilename & " is left out of the " &
        "import: a later file in the list holds its " & kindsText(kinds * taken) & " records.")
    else: taken = taken + kinds
  if true in unused:
    var left: seq[JoinFile] = @[]
    for k, f in files:
      if not unused[k]: left.add f
    files = left
    reads = if i >= 0: @[state.sessions[i].path] else: @[]
    for f in files: reads.add f.path
  var orders: seq[tuple[path: string; order: int]] = @[]
  var loads: seq[JobId]
  var layers = newSeq[bool](files.len) # made by the import's read (a file open)
  var reuse = newSeq[ptr SurveyGeometry](files.len)
  var reused: seq[ref SurveyGeometry]
  var places = newSeq[FilePlace](files.len)
  for k, f in files:
    let place = state.placeOfSurvey(f.path)
    places[k] = place
    let l = if carried: state.currentLayer(f.path, cmd.joinOptions, place) else: -1
    if f.kind != jkCsv and l < 0 and not state.surveyLoading(f.path):
      if i >= 0:
        layers[k] = true
        inc state.survey.loadSerial
        orders.add (f.path, state.survey.loadSerial)
      else:
        loads.add state.submitSurveyLoad(f.path, cmd.joinOptions, place, ordered = true,
          userWrite = not carried, choices = f.choices.get(SpsChoices()))
    elif SharedRelations and f.kind == jkSps and l >= 0 and not cmd.joinOptions.multiComponent:
      # A rematch can use a current relation layer's records where they are.
      template layer: untyped = state.survey.layers.layers[l]
      if layer.relationRuns > 0 and layer.points[prSource].len + layer.points[prReceiver].len +
          layer.counts[prSource].given + layer.counts[prReceiver].given == 0:
        reuse[k] = addr layer.relations[]
        reused.add layer.relations
  if i < 0:
    state.survey.joining = Joining(name: "the map", files: files, options: cmd.joinOptions,
      units: cmd.joinUnits, loads: loads, waits: true, outcome: joMapOnly, by: cmd.origin, words: @[
      "No seismic file is open, so no trace was matched: open one and import the survey " &
      "again to match it."])
    state.log.add(sevInfo, "survey", "Importing the survey (" & fileNames(files) & "): no " &
      "seismic file is open, so it is put on the map only.")
    if loads.len == 0: state.finishImport()
  else:
    for f in files:
      if f.kind != jkCsv and state.knownDatumless(f.path):
        let name = f.path.extractFilename
        let sentence = onMapDatumWords(name)
        let s = state.sessions[i]
        state.log.add(sevError, name, cannotLoadWords(f.path, sentence))
        state.survey.joinReports.publish(JoinReport(session: s.id, name: s.name, outcome: joFailed,
          words: @[sentence]), replacesImport = not carried)
        return
    let s = state.sessions[i]
    let request = state.fileReads(files, places)
    let job = state.jobs.submit(JobSpec(title: "Import the survey for " & s.name,
      lane: jlInteractive, reads: reads, ordered: not carried,
      cancellable: carried or not state.inProject, userWrite: not carried),
      joinReadWork(s.filePtr, s.id, files, request, cmd.joinOptions,
        state.inbox.poster, layers, reuse, places, direct = not carried))
    state.survey.joining = Joining(job: job, step: jpReading, session: s.id, path: s.path,
      name: s.name, files: files, options: cmd.joinOptions, units: cmd.joinUnits, loads: loads,
      orders: orders, reused: reused, by: cmd.origin, carried: carried)
    state.log.add(sevInfo, s.name, "Importing the survey (" & fileNames(files) & ") for " &
      s.name & ".")

proc pauseReaders(state: var AppState; path: string) =
  ## Has the readers of the panels that show `path` let go of it, for the
  ## join that needs it to itself; their tiles stay drawn meanwhile.
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and state.sessions[i].path == path:
      if state.panels[k].id notin state.survey.joining.paused:
        state.survey.joining.paused.add state.panels[k].id
      if not state.readers[k].isNil:
        state.readers[k].show(ReaderSource(gen: state.panels[k].sourceGen))

proc resumeReaders(state: var AppState) =
  ## The panels the join paused show their file again: the same gather at
  ## the same scales, the tiles from before drawn until the first new one
  ## (made from the joined keys) comes.
  for id in state.survey.joining.paused:
    let k = state.findPanel(id)
    let i = if k >= 0: state.shownFile(k) else: -1
    if i >= 0:
      template p: untyped = state.panels[k]
      let s = state.sessions[i]
      let g = p.layers[0].source.gather
      if p.laidOut and p.layout.traces > 0 and not state.readers[k].isNil and
          g in 0 ..< s.gathers.len and state.jobs.hold(s.path):
        if p.view.traces.width > 0:
          p.carry = p.view
          p.carryLayout = p.layout
        inc p.requestGen
        p.sourceGen = p.requestGen
        p.samplesGen = p.requestGen # the first new tile replaces those from before
        p.pending = ReadRequest()
        inc p.revision
        state.readers[k].show(ReaderSource(gen: p.sourceGen, file: s.filePtr, session: s.id,
          path: s.path, size: s.size, traces: s.gathers[g].traces, filter: p.layers[0].filter,
          order: p.layers[0].order))
      else:
        state.newSource(k)
  state.survey.joining.paused.setLen 0

proc endJoin*(state: var AppState; outcome: JoinOutcome; error = "") =
  ## The match ends: the panels it paused read their file again, and what it
  ## did, or why it did nothing, is kept for the import's end (once its files
  ## are on the map: `finishImport`). A file joined keeps what it was joined
  ## with (its records are checked against that survey); its positions are read
  ## again if the join changed keys or moved stations. A cancelled or failed import takes
  ## off the map what it put there, and stops the loads it started.
  template j: untyped = state.survey.joining
  state.resumeReaders()
  let i = state.findSession(j.session)
  var words: seq[string] = @[]
  case outcome
  of joJoined, joNothing:
    # The distances in the unit confirmed, else the survey files' or the file's.
    # (the grid unit only: an `if` that gives the geometry copies it, every
    # relation record of a large X file, on the UI thread)
    let unit = wordsUnit(j.units.survey, (if j.geometry.isNil: GridUnit()
      else: j.geometry.gridUnit), (if i >= 0: headerUnitOf(state.sessions[i].crs) else: suNotGiven))
    words = planWords(j.plan, j.survey, j.options, unit)
    words.add j.words
    if i >= 0:
      let s = state.sessions[i]
      let before = state.joinedOf(s.id)
      if before >= 0: state.survey.joins.delete(before)
      if outcome == joJoined:
        if j.joined: s.setKeysRevision(j.revision) # before the jobs below read the keys
        state.survey.joins.add Joined(session: s.id, files: j.files, options: j.options,
          units: j.units, plan: j.plan, survey: j.survey, words: words, geometry: j.geometry,
          relations: j.relations)
        if j.plan.changes > 0 or j.movesTouched: state.readPositions(s) # the map's, from the keys
        if j.movesCount > 0:
          state.log.add(sevInfo, s.name, "Station moves applied to " & plural(j.movesCount,
              "trace") &
            " of " & s.name & ".")
        state.checkRecords(s)
      if j.survey.notes.len > 0:
        state.log.add(sevInfo, s.name, "The survey files' headers say: " &
          j.survey.notes.join("; ") & ".")
  of joCancelled:
    if not j.carried:
      words = @["The survey import was cancelled: " & j.name & " is as it was, and so is the map."]
  of joFailed:
    for path in state.crs.dropNotGeographic(error, j.files.mapIt(it.path)): state.dropChosenOnCopy(path)
    if j.carried: words = @[error] # the drop line names it; not shown as the words too
    elif j.leftOut.len == 0:
      words = @["The survey import failed: " & error & ". " & j.name & " is as it was, and " &
        "so is the map."]
    else:
      # A file left unread does not stay on the map, so this does not say the map is unchanged.
      words = @["The survey import failed: " & error & "."]
      words.add j.words
  of joNone, joMapOnly: discard
  (j.job, j.outcome, j.words, j.waits) = (NoJob, outcome, words, true)
  if outcome in {joCancelled, joFailed}:
    for job in j.loads:
      discard state.jobs.cancel(job, force = true)
      state.survey.droppedLoads.add job
    # its layers taken off, those they replaced put back as they were
    let wasKey = state.survey.checkKey
    for n in countdown(j.added.high, 0): # the last put back first: it may have replaced one added
      let id = j.added[n]
      var back = -1
      for k in 0 ..< j.replaced.len:
        if j.replaced[k].by == id: back = k
      if back >= 0:
        let skipped = state.survey.layers.putBack(id, move j.replaced[back].layers)
        for l in skipped: # one loaded since holds its kind
          let by = state.survey.layers.clashIndex(l)
          state.log.add(sevWarning, l.name, l.name & " is not put back: " &
            (if by >= 0: state.survey.layers.layers[by].name else: "a file") & ", loaded since, " &
            "holds its " & kindsText(l.contents) & " records.")
      else: discard state.survey.layers.remove(id)
    state.pruneDerived()
    if j.added.len > 0:
      state.followMap()
      if state.survey.checkLayer >= 0 and state.survey.checkKey != wasKey:
        for s in state.sessions: # against the relation file the map has again
          if s.id == j.session: j.checkLater = true # (below)
          elif state.joinedRelations(s.id) < 0: state.checkRecords(s)
    j.loads.setLen 0
  # A relation file loaded while it ran: checked against now, once (a file
  # joined was checked above).
  if j.checkLater and outcome != joJoined and i >= 0 and
      state.joinedRelations(state.sessions[i].id) < 0:
    state.checkRecords(state.sessions[i])
  j.checkLater = false
  if j.loads.len == 0: state.finishImport()

proc takeJoinPlan*(state: var AppState; m: sink Msg) =
  ## Applies the plan of the files read (those left out went as their reads failed:
  ## `takeUnread`); none read fails the import. When the join changes keys or
  ## station moves wait, the readers let go of the file and `joinApplyWork` does
  ## it; else (or a carried rematch matching no trace) it ends here.
  template j: untyped = state.survey.joining
  if m.job != j.job or j.step != jpReading: return # (a join no longer wanted)
  let i = state.findSession(m.planSession)
  if i < 0: return # closed meanwhile: the job's end says so
  if not m.geometry.isNil: j.geometry = move m.geometry # (a project's match keeps its own)
  j.relations = move m.relations
  if j.relations.isNil and m.reusedAt >= 0 and m.reusedAt < j.files.len:
    let l = state.survey.layers.findFile(j.files[m.reusedAt].path)
    for r in j.reused: # (the one the read used, kept alive since)
      if l >= 0 and state.survey.layers.layers[l].relations == r: j.relations = r
    if j.relations.isNil and j.reused.len == 1: j.relations = j.reused[0]
  if j.files.len == 0:
    # Every file failed to read. Ending through the plan would say the survey
    # matched nothing. Finish as a failed import, which takes the older layers off.
    j.outcome = joFailed
    j.words.insert("The survey import failed.", 0)
    state.finishImport()
    return
  j.plan = move m.plan
  if not j.auto: j.survey = move m.joinSurvey
  state.survey.layers.rememberJoinGridWays(j.survey)
  # The units not chosen: what the headers say, as the import read them.
  j.units = j.units.resolved(j.survey, headerUnitOf(state.sessions[i].crs))
  # A carried rematch that matches no seismic trace is dropped, not applied:
  # filling stations the headers lack still counts as a key change, so
  # `changes` alone would keep a join that matched nothing.
  let noTrace = j.carried and j.plan.matched == 0
  let moves = state.stationMoves
  let bases = state.moveBasesOf(j.session)
  let needMoves = moves.len > 0 or bases.len > 0
  if noTrace:
    # A carried rematch that matches no trace is dropped. Moves still waiting
    # are applied on their own once the join has ended.
    state.endJoin(joNothing)
    if needMoves: state.enqueueMoves(j.session)
  elif j.plan.changes == 0 and not needMoves:
    # Nothing to change: the readers need not stop.
    let nothing = j.plan.found[prSource] + j.plan.found[prReceiver] == 0
    state.endJoin(if nothing: joNothing else: joJoined)
  else:
    let s = state.sessions[i]
    state.moveQueue.keepItIf(it != j.session)
    state.pauseReaders(s.path)
    let tableOnly = j.files.allIt(it.kind == jkCsv)
    let relations = if j.relations.isNil: nil else: addr j.relations[]
    j.job = state.jobs.submit(JobSpec(title: "Import the survey for " & s.name,
      lane: jlInteractive, exclusive: @[s.path], ordered: state.inProject and not (j.auto or
          j.carried), cancellable: j.auto or j.carried or not state.inProject,
          userWrite: not (j.auto or j.carried)),
      joinApplyWork(s.filePtr, s.path, s.id, addr j.geometry[], j.plan.replace, tableOnly,
        state.jobs.holdRelease, state.inbox.poster, relations, moves, bases))
    j.step = jpJoining

proc takeUnread*(state: var AppState; m: Msg) =
  ## A file the import's read left out (`mkUnreadSurvey`): it leaves the import now,
  ## before the plan comes or the job ends some other way, and its older layer goes when
  ## the import ends (`dropLeftOut`).
  template j: untyped = state.survey.joining
  if m.job == j.job:
    state.omitUnread(m.unreadSurvey.path, m.unreadSurvey.reason)

proc takeJoined*(state: var AppState; m: Msg) =
  ## The join's second job did it (its end, `onFinished`, ends the join).
  template j: untyped = state.survey.joining
  if m.job == j.job and j.step == jpJoining and m.joinedSession == j.session:
    j.joined = true
    j.held = m.heldAtJoin
    j.revision = m.joinedRevision
    j.movesTouched = m.joinedMoves > 0
    j.movesCount = m.joinedMoves
    if state.findSession(m.joinedSession) >= 0:
      state.putMoveBases(m.joinedSession, m.joinedBases)
    if m.changed != j.plan.changes:
      state.log.add(sevWarning, j.name, "The import changed " & plural(m.changed, "trace") &
        " where " & $j.plan.changes & " were expected (parseSEG: " & $m.stats & ").")

proc applyCmdUpdateSurvey*(state: var AppState; cmd: Command) =
  ## `ckUpdateSurvey`: merge the changed originals using their latest saved reading choices.
  ## Stations they omit stay in the held survey and are counted. Ignored, with its line in the log,
  ## while a job-count commit runs, with no project, or no original changed.
  if state.busyJobCounts(cmd): return
  template p: untyped = state.project
  if not state.inProject: state.ignore(cmd, "no project is open")
  elif not p.originals.anyIt(it.state == osChanged):
    state.ignore(cmd, "no survey file of the project changed since it was copied in")
  else:
    if state.refuseProjectImport(SurveyKeep(update: true)): return
    var files: seq[JoinFile] = @[]
    for i, original in p.originals:
      if original.state == osChanged and i < p.doc.survey.len:
        let file = p.doc.survey[i]
        files.add JoinFile(path: original.path, kind: file.kind, choices: some(file.choices))
    let request = Command(kind: ckJoin, origin: cmd.origin, joinOptions: p.doc.options,
      joinUnits: p.doc.units)
    state.startHeldImport(files, request, NoSession)

proc applyCmdJoin*(state: var AppState; cmd: Command) =
  ## `ckJoin`: the survey files `cmd` names are imported for open file `cmd.joinFile`, or put
  ## on the map only when it names no file (`startJoin`). A derived view stands for the file
  ## on disk it was made from. Ignored, with its line in the log, while a job-count commit
  ## runs, when the file named is not open, or when no survey file is named.
  if state.busyJobCounts(cmd): return
  var i = state.findSession(cmd.joinFile)
  var blocked = false
  if i >= 0 and state.sessions[i].derived:
    let origin = state.sessions[i].diskPath
    i = -1
    for j, s in state.sessions:
      if not s.derived and s.diskPath == origin: i = j
    if i < 0:
      state.ignore(cmd, "the file on disk is not open")
      blocked = true
  if blocked: discard
  elif i < 0 and cmd.joinFile != NoSession:
    state.ignore(cmd, $cmd.joinFile & " is not open")
  elif cmd.joinFiles.len == 0: state.ignore(cmd, "no survey file was named")
  else: state.startJoin(i, cmd)

proc applyCmdSurveyUnits*(state: var AppState; cmd: Command) =
  ## `ckSurveyUnits`: the units named in the headers of each survey file `cmd` names are
  ## read, one short job a file (`crsstate.applyCmdSurveyUnits`).
  state.crs.applyCmdSurveyUnits(cmd, state.jobs, state.inbox, state.log)

proc applyCmdUnloadSurvey*(state: var AppState; cmd: Command) =
  ## `ckUnloadSurvey`: survey file layer `cmd.layer` is taken out of the survey, the
  ## derivations no longer wanted are dropped, and when the records were checked against it
  ## every open file's records are checked again. A layer that holds an open file's
  ## positions, or none loaded, is ignored with its line in the log.
  let i = state.survey.layers.find(cmd.layer)
  if i < 0: state.ignore(cmd, $cmd.layer & " is not loaded")
  elif state.survey.layers.layers[i].origin != loSurveyFile:
    state.ignore(cmd, $cmd.layer & " holds an open file's positions: they go when it is closed")
  else:
    let name = state.survey.layers.layers[i].name
    let wasKey = state.survey.checkKey
    discard state.survey.layers.remove(cmd.layer)
    state.pruneDerived()
    state.log.add(sevInfo, name, name & " was taken out of the survey.")
    if state.survey.checkKey != wasKey: # the records were checked against it
      for s in state.sessions:
        if state.joinedRelations(s.id) < 0: state.checkRecords(s)
