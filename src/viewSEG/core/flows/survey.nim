## The survey's load side and its join. The load side: a survey file loaded on a job and its
## layer taken in, with the window book's size and tick for it; an open file's positions
## read; the O records derived from X records and an open file's records checked against the
## survey, imports and updates in the records database, the survey restored from it,
## and the commands that unload the survey and read its units. `projectChanged` marks
## the project document for saving. The join starts for an open file or for the map
## alone (`startJoin`, and the join command, `applyCmdJoin`), its plan taken and the job that
## changes the file's keys started (`takeJoinPlan`), that job's result taken (`takeJoined`),
## the readers of the panels that show the file paused for it and resumed, and its end
## (`endJoin`). `clearSurvey` stays in `core/state`, which calls in here and ends the join
## when its job ends. The project's restore and follow are here too: the survey restored from
## the records database (`takeRestored`), the match of a file opened in a project
## (`startAutoJoin`, `followProject`), the looks at the originals and folders and the draining
## of the match queue (`drainProjectMoves`).

import std/[importutils, math, monotimes, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
from ../agentlevels import knKeep
import ../[command, coordreport, crsdef, filelist, inbox, jobs, join, joinedsurvey, jobsurvey,
  log, mapstate, panels, project, projectjobs, reader, records, session, settings, spread,
  stationmoves,
  survey, surveycrs, surveyjobs, viewport, windowbook]
import ../records/[jobqueries, storeprotocol, storethread, travelnames]
import ../app/[crsstate, joinreports, shotcalls, surveycount, surveydraft, surveygrids,
  surveyrequest,
  surveystate]
import ../appstate
from ../filekinds import fkP1, fkSps, fkSpsReceiverRelation
from ../projectjobs/surveyimport import importSurveyWork
from ../reads/files import canonical, heldSurveyAt, readAs, recordsAccess, recordsOn,
  recordsWanted
from ../reads/helpers import onTheMap, plural
from ../reads/linking import readingPositions
from ../reads/panels import joinedOf, joinedRelations, keptJoin, surveyLoading
from ../reads/project import surveyNotice
from ../reads/settings import holdsO, isMadeO, isMadePath, mapFileToken, stores
from ../reads/survey import fileNames, gridFolders, importing, joinOptions, mapCrs,
  joinedFor, keyHolder, keyPaths, moveBasesOf, orphanText, placedAs, qcRelations, qualityJoinKey,
  stationMoves, surveyXSource, wanted
import base

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(DerivedReceivers)
privateAccess(DerivedEntry)
privateAccess(SurveyState)
privateAccess(Joining)

proc loaded*(state: var AppState; job: JobId; layer: SurveyLayerId; path = ""; error = "")
  ## Finishes one load. A failed read excludes `path` from the import and reports
  ## `error`. The last load ends a map-only import.

proc endJoin*(state: var AppState; outcome: JoinOutcome; error = ""; refused = false)
  ## Ends the match and rolls back the import's map changes on failure or cancellation.
  ## A refused selection keeps even the old layers of unreadable files.

proc projectChanged*(state: var AppState)
  ## Marks the project document for saving after `SaveDelay`.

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
  ## Makes open file `s`'s layer of the survey on a job: the positions its trace headers give
  ## and the stations its keys name. At the open, and again at the end of a join for a file
  ## still without one (`endJoin`). A view held in memory and a signature file have no layer.
  if not (s.derived or s.isSignature):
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
  ## A delayed Open can reach this point during an import. Its label cannot tell
  ## which layers it would replace. An automatic match reads only the held geometry.
  result = ""
  if state.importing and not state.survey.joining.auto:
    let orCancel = if state.inProject and not state.survey.joining.carried: "" else: " or cancel it"
    result = "A survey is being imported. Wait for it" & orCancel & ", then load " &
      path.extractFilename & "."

proc placeOfSurvey*(state: AppState; path: string): FilePlace =
  ## Uses the source chosen for the original, or the system kept on its held entry.
  result = state.crs.placeOf(path, state.mapCrs, state.gridFolders)
  let i = state.heldSurveyAt(path)
  if i < 0: return
  template c: untyped = state.project.doc.survey[i]
  if result.source.isNone and c.original.absolute.len > 0 and c.original.absolute != path:
    let alt = state.crs.placeOf(c.original.absolute, state.mapCrs)
    if alt.source.isSome: result.source = alt.source
  if result.source.isNone and c.crs.isSome: result.source = c.crs

proc putUserCrs(c: var SurveyEntry; chosen: SourceCrs): bool =
  ## Stores `chosen` on `c` when it is not there already. The result says it changed.
  let next = some(chosen)
  if c.crs == next: return false
  c.crs = next
  c.crsLater = @[]
  result = true

proc keepChosenOnSurvey*(state: var AppState; path: string; def: CrsDef) =
  ## Records the choice just applied for `path` on the held survey entry.
  if not state.inProject or path.len == 0: return
  let next = SourceCrs(def: def, origin: coUser)
  template p: untyped = state.project
  var changed = false
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    if c.matchesOriginal(p.dir, path):
      if putUserCrs(c, next): changed = true
  if changed: state.projectChanged()

proc dropChosenOnSurvey*(state: var AppState; path: string) =
  ## Removes the user's CRS choice for `path` from matching project entries.
  if not state.inProject or path.len == 0: return
  template p: untyped = state.project
  var changed = false
  for i in 0 ..< p.doc.survey.len:
    template c: untyped = p.doc.survey[i]
    if c.matchesOriginal(p.dir, path) and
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
  ## the system recorded on its entry. During an import or a carried rematch,
  ## a new load is refused even if its label differs from every imported file.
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

proc putRecorded(state: var AppState; layer: sink SurveyLayer) =
  ## Puts an open file's traces layer on the map, in place of the one the file had, and says
  ## once a folder what the headers lack. The caller has checked that it is of the file's keys.
  let (name, path) = (layer.name, layer.path)
  let problems = layer.problems
  let placed = layer.points[prSource].len + layer.points[prReceiver].len
  let stations = layer.stationCount(prSource) + layer.stationCount(prReceiver)
  let located = layer.auxLocated
  discard state.survey.layers.add(layer)
  state.adoptMapFile(loTraces, path)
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

proc takeSurvey*(state: var AppState; layer: sink SurveyLayer; job: JobId) =
  ## A layer a job made: an open file's positions, kept while the file is
  ## open (a join's job gives it the joined stations: `endJoin`); or a survey file, in place of
  ## its layer from before; the project's held records for a replaced file may supply
  ## the kinds it lacks. A second map load supplying X records fails the import
  ## before the new layer can replace another.
  inc state.survey.loadSerial
  layer.order = state.survey.loadSerial # (a layer no ask made: now)
  for k in 0 ..< state.survey.joining.orders.len: # an import's read: when it was asked
    if job != NoJob and job == state.survey.joining.job and state.survey.joining.orders[k].path == layer.path:
      layer.order = state.survey.joining.orders[k].order
  for i, x in state.survey.loading:
    if x.job == job:
      layer.order = x.order
      state.survey.loading.delete(i)
      template j: untyped = state.survey.joining
      let at = j.loads.find(job)
      let problem = j.xPath.noteX(layer.path, at >= 0 and layer.suppliesX)
      if problem.len > 0:
        j.loads.delete(at)
        state.endJoin(joFailed, problem, refused = true)
        return
      break
  let (name, path) = (layer.name, layer.path)
  let origin = layer.origin
  let problems = layer.problems
  case layer.origin
  of loTraces:
    let i = state.findSession(layer.session)
    if i < 0 or state.sessions[i].keysRevision != layer.keysRevision: return
    state.putRecorded(layer)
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
        if orphans != {} and not (ours and state.heldSurveyAt(r.path) >= 0):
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
proc reportUnread(state: var AppState)

proc reportSessionO(state: var AppState; j: Joining) =
  # A session import uses the X records directly. A project import derives O in the database.
  if j.auto or j.carried or j.outcome notin {joJoined, joNothing, joMapOnly}: return
  var hasX = false
  for f in j.files:
    let i = if f.kind == jkSps: state.survey.layers.findFile(f.path) else: -1
    if i >= 0:
      template layer: untyped = state.survey.layers.layers[i]
      if layer.holdsO:
        if not state.isMadeO(layer): return
      elif layer.xRuns > 0:
        hasX = true
  if hasX:
    let why = if not state.inProject: "no project is open"
      elif j.by == coAgent: "an agent's import writes no file"
      else: "the import was kept for this session"
    state.log.add(sevInfo, "O file", "No O file is made (" & why &
      "): receiver gathers and the receiver-side reports take the receivers' shots " &
      "from the X records.")

proc finishImport*(state: var AppState) =
  ## The import ends once its match and all its reads have finished. For successful files,
  ## what it did, the points on the map and the traces matched, is said in
  ## the log and kept for the dialog. A file a map-only import could not read
  ## leaves the map here unless cancelled. A project's match uses its held survey.
  template j: untyped = state.survey.joining
  let showKept = state.dropLeftOut()
  var words = j.words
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
  if showKept and state.project.surveyJob == NoJob: state.reportUnread()
  state.reportSessionO(j)
  state.survey.finishJoining(state.inProject)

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
  state.survey.dropUnusedMapUnits()
  state.followMap()
  if state.survey.checkKey != wasKey:
    for s in state.sessions:
      if state.joinedRelations(s.id) < 0: state.checkRecords(s)

proc dropLeftOut(state: var AppState): bool =
  template j: untyped = state.survey.joining
  if j.outcome == joCancelled: return false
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

proc projectChanged*(state: var AppState) =
  ## Marks the project document for saving after `SaveDelay`.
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
  ## project database is not the one open, or when the project's id cannot be read.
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

const SurveyDatabaseUnavailable = "the project's records database is unavailable"

proc projectSurveyAccess(state: AppState): RecordsAccess =
  # The store's open request is enqueued before a restore can ask for its pages.
  if state.recordsPath == state.recordsWanted and state.recordsPath != state.userRecordsPath:
    result = RecordsAccess(link: state.records.link, store: state.recordsStore)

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
  state.submitRestore(access, layers)

proc askHeldSurvey*(state: var AppState) =
  ## Checks for held survey files after the database's open status and lists are taken.
  ## Matching waits from project open through this check. An empty reply starts no restore.
  let access = state.projectSurveyAccess
  if access.isNone: return
  if state.recordsState == ssOpening:
    state.survey.waitForHeldStore()
    return
  let request = state.records.send(Request(store: access.store, kind: rqHeldSurveyFiles))
  state.survey.askedHeld(request)
  if request == NoRequest: state.submitRestore(access, layers = true)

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

proc reportUnread(state: var AppState) =
  # A manually loaded legacy layer can still be on the map when the original cannot be read.
  for path in state.survey.unread:
    let name = path.extractFilename
    let legacy = state.project.dir.partOf("survey/files") / name
    let layer = state.survey.layers.findFile(legacy)
    let sentence =
      if layer >= 0:
        let shown = state.survey.layers.layers[layer]
        "The map still shows " & shown.path & " with " & shown.summary & "."
      else: "Nothing from " & name & " is shown."
    state.log.add(sevInfo, "survey", sentence)
    state.survey.joinReports.addImportWord(sentence)
  state.survey.unread.setLen 0

proc keptChoices(state: AppState; path: string): SpsChoices =
  let at = state.heldSurveyAt(path)
  result = if at < 0: SpsChoices() else: state.project.doc.survey[at].choices

proc fileReads(state: AppState; files: var openArray[JoinFile];
    places: openArray[FilePlace] = []; heads: openArray[SurveyHead] = []): SurveyRequest =
  # Preflight uses a known O kind even when the file has an X name. The worker
  # checks the file's records again before importing it.
  var specs: seq[SurveyFileSpec] = @[]
  for k, f in files.mpairs:
    let source = if k < places.len: places[k].source else: none(SourceCrs)
    var kind = case f.kind
      of jkSps: fkSps
      of jkP1: fkP1
    for head in heads:
      if head.file.path == f.path and head.kind == fkSpsReceiverRelation:
        kind = head.kind
        break
    let choices = importChoices(f.choices, state.keptChoices(f.path))
    f.choices = some(choices)
    specs.add initSurveyFileSpec(f.path, kind, choices, source = source)
  initSurveyRequest(specs)

proc projectImportProblem(state: AppState): string =
  template p: untyped = state.project
  var inputs: seq[JoinFile] = @[]
  for i in 0..<min(p.doc.survey.len, p.originals.len):
    let original = p.originals[i]
    if original.state == osChanged:
      inputs.add p.doc.survey[i].joinFile(original.path)
  result = state.fileReads(inputs).relationProblem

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

func names(files: openArray[SurveyEntry]; c: SurveyEntry): bool =
  ## Whether `files` names the original of `c` (by its path in the project, or where it was).
  for f in files:
    if f.original.absolute == c.original.absolute or
        (f.original.path.len > 0 and f.original.path == c.original.path):
      return true

proc adoptSurveyOriginals*(state: var AppState; files: openArray[SurveyEntry])

proc adoptHeld*(state: var AppState; news: var ProjectNews; imported: bool) =
  ## Only the database's files take part in the live survey, with what they hold as the
  ## document's counts. Preserve the other entries for saving, including files absent from
  ## a replacement database.
  template p: untyped = state.project
  if imported: state.adoptSurveyOriginals(news.heldFiles)
  else: p.doc.unheld.add p.doc.survey
  p.doc.unheld.keepItIf(not news.heldFiles.names(it))
  p.doc.survey = move news.heldFiles
  p.doc.store = news.heldCounts
  if imported:
    p.doc.options = news.importOptions
    p.doc.units = news.importUnits
    p.doc.imported = getTime()
    state.projectChanged()

proc adoptSurveyOriginals*(state: var AppState; files: openArray[SurveyEntry]) =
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

proc startHeldImport*(state: var AppState; files: seq[JoinFile]; cmd: Command; session: SessionId;
    again = false) =
  ## Merges or overwrites selected originals on a project job. The map takes the committed
  ## survey after the database restore. With `again`, the worker resolves the document's
  ## listed originals instead of using a selection.
  template p: untyped = state.project
  let access = state.projectSurveyAccess
  if access.isNone:
    state.ignore(cmd, SurveyDatabaseUnavailable)
    return
  var specs: seq[SurveyFileSpec] = @[]
  var places = initTable[string, FilePlace]()
  var paths: seq[string] = @[]
  if again:
    for entry in p.doc.surveyOriginals:
      paths.add entry.original.originalPaths(p.dir)
  for file in files:
    if file.path in paths: continue
    var place = state.placeOfSurvey(file.path)
    paths.add file.path
    let kept = state.heldSurveyAt(file.path)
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
  if mode == simOverwrite and cmd.origin == coAgent:
    # The window already shows this sentence. An agent's answer is this line, before the job.
    state.log.add(sevInfo, "survey", overwriteSurveyWords(p.doc))
  p.survey = srKeeping
  p.surveyJob = state.jobs.submit(JobSpec(title: title, lane: jlBackground,
    reads: paths, exclusive: @[state.recordsPath], ordered: true, cancellable: false,
        userWrite: true),
    importSurveyWork(access, p.dir, p.doc, initSurveyRequest(specs, mode), cmd.joinOptions,
      cmd.joinUnits, fileUnit, session, old, state.placeOfSurvey(""), places, state.inbox.poster,
      again))
  state.holdGeometry(p.surveyJob, p.geometry)
  state.survey.surveyDbJobs.add p.surveyJob
  inc p.revision

# ------------------------------------------------------------------ join --

proc joinRelationProblem(state: AppState; files: var openArray[JoinFile];
    origin: CommandOrigin): string =
  if origin == coWindow:
    result = state.fileReads(files, heads = state.crs.heads).relationProblem
  else:
    result = state.fileReads(files).relationProblem

func knownDatumless(state: AppState; path: string): bool =
  ## Whether survey file `path` is already known to hold points in latitude and longitude and
  ## to name no datum, with a project system set and no system chosen for it. A file not yet read is
  ## not known here: the UI thread does not read it.
  if state.mapCrs.isNone or state.placeOfSurvey(path).source.isSome: return false
  let i = state.survey.layers.findFile(path)
  if i < 0: return false
  template l: untyped = state.survey.layers.layers[i]
  l.origin == loSurveyFile and l.contents * {scReceivers, scSources} != {} and l.headLatLon and
    l.headCrs.epsg == 0 and l.headCrs.datumEpsg == 0 and l.headCrs.datum.len == 0

proc startJoin*(state: var AppState; i: int; cmd: Command; carried = false) =
  ## An import reads its files even when they are on the map. With seismic open,
  ## joinReadWork builds the layers and plans the match. Otherwise each survey load
  ## builds its layer. Only a carried rematch can reuse a layer and its relations.
  ## `i` is the open file's index in `sessions`, or -1 when none is open. `carried` is the
  ## match made again for a file that was opened again: its job can be cancelled, is not a
  ## write the user asked for, and its report does not replace the import's.
  ## Resolves the SPS choices and refuses two known X files before submitting a read.
  ## Reads point files in request order. The map resolves overlaps by layer contents.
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
  let problem = state.joinRelationProblem(files, cmd.origin)
  if problem.len > 0:
    state.log.add(sevWarning, "commands", problem)
    return
  let keep = not carried and state.inProject and stores(cmd.origin, knKeep, state.agentLevel)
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
      files.allIt(state.heldSurveyAt(it.path) >= 0):
    let id = state.sessions[i].id
    if id notin state.project.queue: state.project.queue.add id
    return
  var orders: seq[tuple[path: string; order: int]] = @[]
  var loads: seq[JobId]
  var layers = newSeq[bool](files.len) # made by the import's read (a file open)
  var reuse = newSeq[ReusedRelations](files.len)
  var reused: seq[ref SurveyGeometry]
  var places = newSeq[FilePlace](files.len)
  for k, f in files:
    let place = state.placeOfSurvey(f.path)
    places[k] = place
    let l = if carried: state.currentLayer(f.path, cmd.joinOptions, place) else: -1
    if l < 0 and not state.surveyLoading(f.path):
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
        reuse[k] = ReusedRelations(geometry: addr layer.relations[], suppliesX: layer.suppliesX)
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
      if state.knownDatumless(f.path):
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

proc pauseReaders(state: var AppState; paths: openArray[string]) =
  ## Has the readers of the panels that show a file of `paths` let go of it, for the
  ## join that needs them to itself; their tiles stay drawn meanwhile.
  for k in 0 ..< state.panels.len:
    let i = state.shownFile(k)
    if i >= 0 and state.sessions[i].path in paths:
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
        state.readers[k].show(p.gatherSource(s))
      else:
        state.newSource(k)
  state.survey.joining.paused.setLen 0

proc showJoinedKeys(state: var AppState) =
  ## The file joined was closed: the open file that took over takes in the keys written.
  template j: untyped = state.survey.joining
  let i = state.findSession(state.joinedFor)
  if i >= 0:
    let s = state.sessions[i]
    s.setKeysRevision(j.revision)
    if j.movesCount > 0:
      state.log.add(sevInfo, s.name, "Station moves applied to " &
        plural(j.movesCount, "trace") & " of " & s.name & ".")

proc endJoin*(state: var AppState; outcome: JoinOutcome; error = ""; refused = false) =
  ## The match ends: the panels it paused read their file again, and what it
  ## did, or why it did nothing, is kept for the import's end (once its files
  ## are on the map: `finishImport`). A file joined keeps what it was joined
  ## with (its records are checked against that survey). The keys' revision and the map
  ## layer the join's job made for them are taken in together, so the layer never names other
  ## stations than the keys. A file that then has no layer and no job making one (its first
  ## was cancelled or failed, and the join ran no job or had no positions to make it from)
  ## has it made now (`readPositions`). A cancelled or failed import takes off the map what
  ## it put there, and stops the loads it started.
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
      if j.joined:
        s.setKeysRevision(j.revision) # before the jobs below read the keys
        if not j.layer.recorded.isNil: state.putRecorded(move j.layer)
      if state.survey.layers.findTraces(s.id) < 0 and not state.readingPositions(s):
        state.readPositions(s)
      if outcome == joJoined:
        state.survey.joins.add Joined(session: s.id, files: j.files, options: j.options,
          units: j.units, plan: j.plan, survey: j.survey, words: words, geometry: j.geometry,
          relations: j.relations)
        if j.movesCount > 0:
          state.log.add(sevInfo, s.name, "Station moves applied to " & plural(j.movesCount,
              "trace") &
            " of " & s.name & ".")
        state.checkRecords(s)
      if j.survey.notes.len > 0:
        state.log.add(sevInfo, s.name, "The survey files' headers say: " &
          j.survey.notes.join("; ") & ".")
    else: state.showJoinedKeys()
  of joCancelled:
    if not j.carried:
      words = @["The survey import was cancelled: " & j.name & " is as it was, and so is the map."]
  of joFailed:
    if refused: # a refused selection: even an earlier unread file keeps its layer
      j.leftOut.setLen(0)
    for path in state.crs.dropNotGeographic(error, j.files.mapIt(
        it.path)): state.dropChosenOnSurvey(path)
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
  j.layer = SurveyLayer() # (of a file closed meanwhile: not kept until the next join)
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
  let bases = state.moveBasesOf(state.keyHolder(state.sessions[i]))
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
    state.pauseReaders(state.keyPaths(s))
    let relations = if j.relations.isNil: nil else: addr j.relations[]
    let own = state.survey.layers.findTraces(s.id)
    let taken = if own < 0: nil else: state.survey.layers.layers[own].recorded
    j.job = state.jobs.submit(JobSpec(title: "Import the survey for " & s.name,
      lane: jlInteractive, exclusive: state.keyPaths(s), ordered: state.inProject and not (j.auto or
          j.carried), cancellable: j.auto or j.carried or not state.inProject,
          userWrite: not (j.auto or j.carried)),
      joinApplyWork(s.filePtr, s.path, s.id, addr j.geometry[], j.plan.replace,
        state.jobs.holdRelease, state.inbox.poster, relations, moves, bases, s.base,
        fileKind(s.file.kind), (if taken.isNil: nil else: addr taken[])))
    state.holdRef(j.job, taken)
    j.step = jpJoining

proc takeUnread*(state: var AppState; m: Msg) =
  ## A file the import's read left out (`mkUnreadSurvey`): it leaves the import now,
  ## before the plan comes or the job ends some other way, and its older layer goes when
  ## the import ends (`dropLeftOut`).
  template j: untyped = state.survey.joining
  if m.job == j.job:
    state.omitUnread(m.unreadSurvey.path, m.unreadSurvey.reason)

proc takeJoined*(state: var AppState; m: sink Msg) =
  ## The join's second job did it (its end, `onFinished`, ends the join): what it posted is
  ## kept until then, the file's new map layer with it.
  template j: untyped = state.survey.joining
  if m.job == j.job and j.step == jpJoining and m.joinedSession == j.session:
    j.joined = true
    j.held = m.heldAtJoin
    j.revision = m.joinedRevision
    j.layer = move m.joinedLayer
    j.movesCount = m.joinedMoves
    let i = state.findSession(state.joinedFor)
    if i >= 0: state.putMoveBases(state.keyHolder(state.sessions[i]), m.joinedBases)
    if m.changed != j.plan.changes:
      state.log.add(sevWarning, j.name, "The import changed " & plural(m.changed, "trace") &
        " where " & $j.plan.changes & " were expected (parseSEG: " & $m.stats & ").")

proc surveyUpdateRefusal*(state: AppState; kind: CommandKind): string =
  ## Why Update survey or Import survey again cannot run after the survey work check.
  ## Empty when the operation can go ahead.
  result = state.jobCountCommitRefusal
  if result.len > 0: return
  if not state.inProject: return "no project is open"
  if kind == ckImportAgain:
    if state.surveyNotice.len == 0: return "the project has no missing survey to import"
  else:
    if not state.project.originals.anyIt(it.state == osChanged):
      return "no survey file of the project changed since it was imported"
    result = state.projectImportProblem()
    if result.len > 0: return
  if state.recordsState != ssReady or state.projectSurveyAccess.isNone:
    result = SurveyDatabaseUnavailable

proc applyCmdUpdateSurvey*(state: var AppState; cmd: Command) =
  ## `ckUpdateSurvey` merges changed originals using their saved reading choices.
  ## Stations they omit stay in the held survey. `ckImportAgain` merges missing originals.
  ## Both require a ready project database. Two relation files are a plain warning;
  ## every other refusal is an ignored command.
  let why = state.surveyUpdateRefusal(cmd.kind)
  if why.len > 0:
    if cmd.kind != ckImportAgain and
        why == state.projectImportProblem():
      state.log.add(sevWarning, "commands", why)
    else:
      state.ignore(cmd, why)
    return
  template p: untyped = state.project
  let request = Command(kind: ckJoin, origin: cmd.origin, joinOptions: p.doc.options,
    joinUnits: p.doc.units)
  if cmd.kind == ckImportAgain:
    state.startHeldImport(@[], request, NoSession, again = true)
  else:
    var files: seq[JoinFile] = @[]
    for i, original in p.originals:
      if original.state == osChanged and i < p.doc.survey.len:
        files.add p.doc.survey[i].joinFile(original.path)
    state.startHeldImport(files, request, NoSession)

proc applyCmdJoin*(state: var AppState; cmd: Command) =
  ## `ckJoin`: the survey files `cmd` names are imported for open file `cmd.joinFile`, or put
  ## on the map only when it names no file (`startJoin`). A derived view stands for the file
  ## on disk it was made from. Ignored, with its line in the log, while a job-count commit
  ## runs, when the file named is not open, when no survey file is named, or when a CSV
  ## table is named.
  if cmd.joinFiles.hasCsvSurveyFile:
    state.log.add(sevWarning, "commands", CsvSurveyRefusal)
    return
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
  ## `ckSurveyUnits`: check each requested survey head on a short job and reread it
  ## when its disk stamp changed or the last read failed. A CSV entry refuses the request.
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
    state.surveyDraft.edit(state.survey.layers.layers[i].path, none(SpsChoices))
    discard state.survey.layers.remove(cmd.layer)
    state.pruneDerived()
    state.survey.dropUnusedMapUnits()
    state.log.add(sevInfo, name, name & " was taken out of the survey.")
    if state.survey.checkKey != wasKey: # the records were checked against it
      for s in state.sessions:
        if state.joinedRelations(s.id) < 0: state.checkRecords(s)


proc drainProjectMoves*(state: var AppState) =
  ## The project's survey will not be matched. Every file waiting for that
  ## join takes the station moves on its own.
  for id in state.project.queue: state.enqueueMoves(id)
  state.project.queue.setLen 0

proc lookAtOriginals*(state: var AppState) =
  ## Looks at the survey originals on a job of the originals' own lane
  ## (`jlOriginals`), with progress and a cancel (`originalsWork`): no open
  ## waits for them. A look already running is cancelled first.
  template p: untyped = state.project
  if p.originalsJob != NoJob: discard state.jobs.cancel(p.originalsJob)
  template held: untyped = p.doc.survey
  if held.len == 0:
    p.originals.setLen 0
    return
  p.originals = held.mapIt(OriginalLook(state: osLooking))
  p.originalsJob = state.jobs.submit(JobSpec(title: "Look at the survey's original files",
    lane: jlOriginals), originalsWork(p.dir, held, state.inbox.poster))
  inc p.revision

proc lookAgain*(state: var AppState) =
  ## Looks at the project's folders again on an interactive job
  ## (`lookWork`), cancelling a look already running.
  template p: untyped = state.project
  if p.lookJob != NoJob: discard state.jobs.cancel(p.lookJob)
  p.lookJob = state.jobs.submit(JobSpec(title: "Look at the project's folders",
    lane: jlInteractive), lookWork(p.dir, p.doc, state.inbox.poster))

proc reviewOriginals*(state: var AppState) =
  ## Refreshes cached heads, reports originals changed since import, and offers
  ## "Update from the original".
  template p: untyped = state.project
  var changed: seq[string] = @[]
  for i, o in p.originals:
    state.crs.refreshSurveyHead(o.path, o.size, o.modified, state.jobs, state.inbox)
    if o.state == osChanged and i < p.doc.survey.len: changed.add o.path.extractFilename
  p.offer = changed.len > 0
  if changed.len > 0:
    state.log.add(sevWarning, "project", (if changed.len == 1: changed[0] & " has" else:
      changed.join(", ") & " have") & " changed since " & (if changed.len == 1: "it was" else:
      "they were") & " imported into the project " & p.doc.name & "; the project uses " &
      "what is held in the records database until you choose Update from the original " &
      "(the Project window).")

proc startAutoJoin(state: var AppState; i: int; sentence = "") =
  # Matches open file `sessions[i]` to the project's survey, as the import
  # does, from the geometry made already (`planWork`): no window, no survey
  # file read.
  template p: untyped = state.project
  let s = state.sessions[i]
  var files: seq[JoinFile] = @[]
  for c in p.doc.survey:
    files.add JoinFile(path: c.original.absolute, kind: c.kind, choices: some(c.choices))
  let job = state.jobs.submit(JobSpec(title: "Match " & s.name & " to the project's survey",
    lane: jlInteractive, reads: @[s.path]), planWork(s.filePtr, s.id, addr p.geometry[],
    p.joinSurvey.files, p.doc.notes, p.doc.options, state.inbox.poster))
  state.survey.joining = Joining(job: job, step: jpReading, session: s.id, path: s.path,
    name: s.name, files: files, options: p.doc.options, units: p.doc.units, geometry: p.geometry,
    survey: p.joinSurvey, auto: true, by: coWindow)
  if sentence.len > 0:
    state.survey.joining.completesHeldImport()
    state.survey.joining.words.add sentence

proc takeRestored*(state: var AppState; m: sink Msg;
    dropOldJoins: proc (state: var AppState) {.nimcall.}) =
  ## Publishes held layers and geometry after import or project reopen. `dropOldJoins` (it
  ## stays in `core/state`, which reopens files) clears the joins before they rejoin.
  template p: untyped = state.project
  template news: untyped = m.news
  if news.dir != p.dir or m.job != p.surveyJob: return
  p.surveyJob = NoJob
  inc p.revision
  let imported = p.survey == srKeeping
  if news.surveyFailure.len > 0:
    p.survey = if not p.geometry.isNil: srLoaded else: srFailed
    p.surveyNote = news.surveyFailure
    let words = if news.importSentence.len > 0: news.importSentence
                elif imported: "The survey import failed: " & news.surveyFailure
                else: "The project's survey could not be read: " & news.surveyFailure
    state.log.add(sevError, "survey", words)
    if imported:
      state.crs.wantCrs(news.missingDatum)
      for path in state.crs.dropNotGeographic(news.surveyFailure, news.refusedCrsPaths):
        state.dropChosenOnSurvey(path)
      state.survey.joinReports.publish(JoinReport(outcome: joFailed, words: @[words]),
        replacesImport = true)
      if news.committed: state.adoptHeld(news, imported = true)
      state.drainProjectMoves()
    else:
      state.replaceHeldLayers(news.heldLayers)
      state.adoptHeld(news, imported = false)
      state.dropOldJoins()
    return
  state.replaceHeldLayers(news.heldLayers)
  p.geometry = if news.heldFiles.len > 0: move news.geometry else: nil
  p.joinSurvey = move news.survey
  let i = state.findSession(news.importSession)
  state.reportHeldCoordinates(mapOnly = i < 0)
  p.surveyGrids = news.surveyGrids.get(p.surveyGrids)
  p.survey = if p.geometry.isNil: srNone else: srLoaded
  p.surveyNote = ""
  p.restoreMs = news.restoreMs
  state.adoptHeld(news, imported)
  state.followMap()
  for s in state.sessions:
    if s.id != news.importSession and not p.geometry.isNil and not s.gathered and
        (imported or state.joinedOf(s.id) < 0) and s.id notin p.queue:
      p.queue.add s.id
  if imported:
    state.log.add(if news.importWarning: sevWarning else: sevInfo, "survey", news.importSentence)
    if i >= 0: state.startAutoJoin(i, news.importSentence)
    else: state.publishHeldMapImport(news.importSentence)
  else:
    state.dropOldJoins()
    state.lookAtOriginals()

proc followProject*(state: var AppState) =
  ## After every command and drained inbox: the next file opened in the
  ## project is matched to its survey, once no import runs and no station-move
  ## job holds a file.
  template p: untyped = state.project
  if p.dir.len == 0 or p.geometry.isNil or state.importing or state.movesJob != NoJob or
      state.leapJob != NoJob: return
  while p.queue.len > 0:
    let id = p.queue[0]
    p.queue.delete(0)
    let i = state.findSession(id)
    if i >= 0 and not state.sessions[i].noSeismic and not state.sessions[i].gathered:
      # (auxiliary traces are never matched, and a gather is no file)
      state.startAutoJoin(i)
      return

proc holdShotCalls*(state: AppState; job: JobId; calls: ShotCallSource) =
  ## Keeps what a shot-table write's worker reads by address (`calls`) until `job`'s work
  ## is back. The write drops its own copy when the job is listed ended, which an
  ## abandoned job is while its worker still reads (`holdGeometry`, `holdRef`). With no
  ## survey join (`calls.join` nil) no join is held.
  state.holdGeometry(job, calls.x)
  state.holdGeometry(job, calls.o)
  # (a nil `JoinedSurvey` is not made a `RootRef`: the conversion reads through the nil in C)
  if not calls.join.isNil: state.holdRef(job, calls.join)

proc keepJoin*(state: AppState; joined: RootRef) =
  ## Keeps `joined` (what the trace quality scans join, made from the survey as it is now) for
  ## the next scan, which is given it again (`keptJoin`); let go of when the survey changes.
  state.survey.keepJoin(joined)

proc holdSurvey*(state: AppState; job: JobId) =
  ## Keeps the project's survey (the one `projectSurvey` gave when `job` was
  ## submitted, in the same frame) alive until `job` has ended, whatever the
  ## project does meanwhile: a close, a clear, an update or a new import
  ## frees the state's own copy. Released when the job is seen finished or
  ## cancelled, and, for one abandoned, when its work is back.
  state.holdGeometry(job, state.project.geometry)

proc qualityJoin*(state: AppState): JoinedSurvey =
  ## The survey a job joins (`joinedsurvey`), taken on the UI thread as the recorded fold
  ## takes it: the survey files loaded on the map, the join options (the project's, else the
  ## session's) and the station moves; made once for each `qualityJoinKey`. The app keeps it
  ## until the survey changes (`keepJoin`); the caller holds it until its job's work is back.
  result = joinedSurveyFor(state.keptJoin, state.qualityJoinKey, state.survey.layers,
    state.joinOptions, state.stationMoves)
  if state.keptJoin != RootRef(result): state.keepJoin(result)

proc shotCallSource*(state: AppState): ShotCallSource =
  ## Where a shot-table write's worker finds a moved shot's calls and places them: the
  ## relation records a check reads (`qcRelations`) and the survey join a job-count Add
  ## places its traces with (`qualityJoin`), all held by the write until its work is back. The
  ## worker reads nothing else of the survey.
  ShotCallSource(x: state.qcRelations(rdSource)[0], o: state.qcRelations(rdReceiver)[0],
    join: state.qualityJoin)
