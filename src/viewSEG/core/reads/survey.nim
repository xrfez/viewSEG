## What the survey, its joins and the map show of the open project: derived
## receivers, relations, spreads, copies and places, vendor folders, the leave
## ask, first-break filters, the keys an open file holds, whether a survey
## import is under way, and the coordinate system the map is in. The survey header
## checks, units, coordinate systems, underlays and import reports are read here too.

import std/importutils
import ../appstate
from ../app/joinreports import JoinReport, imported
from ../crsrows import CrsCatalog
import ../correlatejobs
import ../edits
import ../command
import ../filelist
import ../surveycrs
import ../filememory
import ../firstbreaks
import ../project
import ../join
import ../sensors
import std/[math, options, os, sequtils, strutils, tables, times]
from std/unicode import cmpRunesIgnoreCase
import ../outputbinary
import ../outputnames
import ../outputtext
import ../panels
import ../references
import ../recordqc
import ../spread
import ../survey
import ../stationindex
import ../stationmoves
import parseSEG/survey/join
import processSEG/core/units
import ../session
import ../openchoice
import ../filekinds
import ../sigtypes
import ../app/gathersources
import ../app/surveystate
import ../app/crsstate
import ../app/leaveask
import ../app/gatheredits
import ../records/travelnames
import ../crsdef
import ../agentlevels
import ../jobs
import ../joinedsurvey
import parseSEG/model/keys
import parseSEG/model/traceindex
import ../surveyunit
import parseSEG/model/keytypes
import ../underlays
import ../underlaystate
import ../vendormaps
privateAccess(AppState)
privateAccess(Pending)
privateAccess(ProjectState)
privateAccess(DerivedReceivers)
privateAccess(DerivedEntry)
privateAccess(Overlay)
privateAccess(VendorState)
privateAccess(AroundCache)
privateAccess(BreakFilterFind)


func templateAvailable*(state: AppState; k: int): bool


func earlierOf*(state: AppState; path: string): seq[FileRecord] =
  ## What is remembered about earlier outputs of the name of open file
  ## `path`: other files, whose edits are not its own.
  state.earlier.getOrDefault(path)


func derivedRuns*(state: AppState): int {.inline.} =
  ## How many times the O records were derived from the X records for the records'
  ## check (once for each relation file, not once for each file checked).
  state.derived.runs


func relationLayer*(state: AppState): int =
  ## The first loaded survey file with relations (X records): what the
  ## records of the open files are checked against; -1 for none.
  state.survey.relationLayer


func fileNames*(files: openArray[JoinFile]): string =
  ## The file names of `files`, comma-separated.
  var names: seq[string]
  for f in files: names.add f.path.extractFilename
  names.join(", ")


func derivedCount*(state: AppState): int {.inline.} =
  ## How many derivations of O records are held, or being made: the survey's X file's,
  ## and each joined file's own geometry's.
  state.derived.entries.len


func surveyXSource*(state: AppState): ref SurveyGeometry =
  ## What the survey's O records are derived from when no loaded file has O records: the
  ## X records of its relation file (`relationLayer`). Nil when a loaded file has O
  ## records (they serve, never derived ones), or none has X records.
  state.survey.surveyXSource


func wanted*(state: AppState; e: DerivedEntry): bool =
  ## Whether derivation `e` still serves: the survey's X file's as it is loaded now, or a
  ## join's own geometry's.
  e.source == state.surveyXSource or state.survey.isJoinOwn(e.source)


func derivedFailed*(state: AppState): string =
  ## Why the survey's derivation of the O records ended without them; "" when it did not.
  let x = state.surveyXSource
  if not x.isNil:
    for e in state.derived.entries:
      if e.source == x: return e.failed


func derivedReceivers*(state: AppState): ref SurveyGeometry =
  ## The O records derived from the survey's X file (`relationLayer`), when no loaded file
  ## has O records and they are made: the one derivation the Records window, the record
  ## shown and the map's template box read for a receiver gather. Nil for none, and while
  ## they are being made.
  let x = state.surveyXSource
  if not x.isNil:
    for e in state.derived.entries:
      if e.source == x: return e.relations


func madeRelations*(state: AppState; domain: RelationDomain): ref SurveyGeometry =
  ## The relation records of `domain` made, not read, that the map reads where no loaded
  ## file has records of `domain`: for a receiver gather the O records derived from the X
  ## file (`derivedReceivers`), else those made from the template (`spreads`); nil for none.
  result = if domain == rdReceiver: state.derivedReceivers else: nil
  if result.isNil: result = state.spreads.relations


proc gridFolders*(state: AppState): seq[string] =
  ## The grid search paths, in order of preference: the open project's `grids`,
  ## then the settings and program paths. Each path appears once, in its first
  ## position, regardless of whether the folder exists.
  if state.project.dir.len > 0:
    result.add state.project.dir.partOf(GridsFolder)
  for dir in state.gridDirs:
    let folder = canonicalFolder(dir)
    if result.allIt(canonicalFolder(it) != folder):
      result.add dir


func placedAs*(l: SurveyLayer; place: FilePlace): bool =
  ## Whether `l` was placed into the target of `place`, from the system chosen in it; with no
  ## choice, from what its headers state or the target's. An SPS layer that kept no point
  ## (relations alone) has nothing to place.
  if l.kind in SpsKinds and l.contents * {scReceivers, scSources} == {}:
    result = true
  else:
    let target = if place.target.isSome: normalCode(place.target.get.code) else: ""
    let chosen = if place.source.isSome: normalCode(place.source.get.def.code) else: ""
    result = l.placed.target.id == target and
      (if chosen.len > 0: not l.placed.sourceFromHeader and l.placed.source.id == chosen
        else: l.placed.sourceFromHeader or l.placed.assumed or l.placed.source.id.len == 0)


func listedSurvey*(state: AppState; path: string): bool =
  ## Whether `path` is a survey file in the file list.
  let entry = state.files.find(path)
  entry >= 0 and state.files.entries[entry].kind.isSurvey


func orphanText*(name: string; held, orphans: set[SurveyContent]; how: string): string =
  ## What is said of a file of several kinds that a file of fewer took the place of (or
  ## kept out): the kinds no loaded file holds now.
  var what: seq[string] = @[]
  for k in orphans: what.add (if k in {scReceivers, scSources}: $k & " points" else: $k &
    " records")
  name & " held " & kindsText(held) & ": its " & what.join(" and ") & " " & how &
    ", and no " & kindsText(orphans, "or") & " file is loaded now."


proc ended*(text: string): string =
  ## `text` as a sentence: a full stop when it has none.
  if text.len == 0: return
  if text[^1] in {'.', '!', '?'}: text else: text & "."


proc derivedShown*(state: AppState; path: string): bool =
  ## Whether the Seismic window shows a derived view of the file at `path`.
  let k = state.findPanel(MainPanel)
  if k < 0: return false
  let i = state.shownFile(k)
  i >= 0 and state.sessions[i].derived and state.sessions[i].diskPath == diskOf(path)


proc originIndex*(state: AppState; path: string): int =
  ## The open raw session of the file at `path`; -1 when it is not open.
  result = -1
  let path = diskOf(path)
  for j, s in state.sessions:
    if not s.derived and s.diskPath == path: return j


func projectAuxMarks*(state: AppState): lent seq[AuxMarkEntry] =
  ## Borrows the project's effective correlation mark entries. Empty when
  ## no project is open.
  if state.auxOverlay.on: return state.auxOverlay.value
  if state.inProject: return state.project.doc.auxMarks
  state.noEdits.auxMarks


func marksKey*(marked: openArray[AuxMark]): string =
  ## The marks a correlation was made with, as text: a change of a mark is a change of the key.
  for m in marked: result.add "|" & $m.trace & ":" & $m.shiftMs


func madeWith*(refId: string; marked: openArray[AuxMark]): bool =
  ## Whether correlation key `refId` was made with `marked` (the marks follow the reference's id).
  let key = marksKey(marked)
  if key.len == 0: return '|' notin refId
  refId.endsWith(key)


func gatherSourcesOf*(state: AppState; s: Session): lent seq[SourceLook] {.inline.} =
  ## The source files of receiver gather `s` and what is remembered of each, in the order of
  ## its `gatherSources`; none for another session.
  state.gatherSources.sourcesOf(s.path)


func gathersBound*(state: AppState): int {.inline.} = state.gatherSources.len
  ## How many receiver gathers open are bound to their source files.


func gatherSteps*(state: AppState; path: string): tuple[undo, redo: string] {.inline.} =
  ## What Undo and Redo on receiver gather `path` act on, in words; "" for nothing.
  (state.gatherEdits.undoText(path), state.gatherEdits.redoText(path))


func gatherWrites*(state: AppState): int {.inline.} =
  ## How many gather write requests were handed to the records database.
  state.gatherEdits.writesSent


func keyHolder*(state: AppState; s: Session): SessionId =
  ## The open file that takes the station moves for the keys `s` reads, and that what they
  ## replaced is remembered for: the first open file with those keys. That is the raw file for
  ## a correlated view of it, which is opened after it; a view whose raw file was closed takes
  ## them itself. `NoSession` when no open file has them.
  result = NoSession
  for other in state.sessions:
    if other.filePtr == s.filePtr: return other.id

func joinedFor*(state: AppState): SessionId =
  ## The file that takes what the join under way does to the keys: the file matched to while
  ## it is open, else the one that took over from it (`Joining.heir`).
  result = state.survey.joining.heir
  for s in state.sessions:
    if s.id == state.survey.joining.session: return s.id

func keyPaths*(state: AppState; s: Session): seq[string] =
  ## The paths the readers of `s`'s keys hold: its own, and that of every other file with the
  ## same keys that is open or still closing (a raw file and its correlated views). A job that
  ## writes the keys needs them all to itself.
  result = @[s.path]
  for other in state.sessions:
    if other.filePtr == s.filePtr and other.path notin result: result.add other.path
  for closing in state.closing:
    if not closing.session.isNil:
      if closing.session.filePtr == s.filePtr and closing.path notin result:
        result.add closing.path

proc moveBasesOf*(state: AppState; id: SessionId): seq[ReceiverBase] =
  ## The receiver fields a station move replaced in open file `id`; empty when none.
  for b in state.moveBases:
    if b.session == id: return b.bases

func stationMoves*(state: AppState): StationMoves =
  ## The station moves in effect: the session overlay when one is set, else
  ## the document. A copy: a conditional `lent` would borrow a temporary.
  if state.moveOverlay.on: state.moveOverlay.value
  else: state.project.doc.stationMoves

func stationMoveAt*(state: AppState; key: StationKey; time: float64): Option[StationMove] =
  ## The receiver's move in force at `time`, looked up in the active list in memory.
  if state.moveOverlay.on: state.moveOverlay.value.moveInForce(key, time)
  else: state.project.doc.stationMoves.moveInForce(key, time)

func stationMovesRevision*(state: AppState): int {.inline.} =
  ## The revision of the station moves in effect, carried across project switches.
  state.project.stationMovesRevision

func movesAppliedTo*(state: AppState; key: StationKey): seq[StationMove] =
  ## The moves that position receiver station `key`: those of the first station the join
  ## would find for it (its own index, else an "any index" move, else for index 0 index 1),
  ## as `movedPosition` takes them; not a move that serves another index.
  for indexTry in stationIndexTries(key.index):
    let at = stationKey(key.line, key.point, indexTry)
    for m in state.stationMoves:
      if m.station == at: result.add m
    if result.len > 0: return


func leaveAsking*(state: AppState): bool {.inline.} =
  ## Whether a project change waits for the user's answer.
  state.leaveAsk.asking


proc vendorFolders*(state: AppState): seq[VendorFolder] =
  ## The folders the maps are loaded from, in order of preference: the
  ## project's, then those the frontend gave.
  if state.project.dir.len > 0:
    result.add VendorFolder(dir: state.project.dir.partOf(VendorFolderName), origin: voProject)
  result.add state.vendor.folders


func missingMap*(state: AppState): bool =
  ## The project names a vendor map that is not among those loaded.
  if state.vendor.choice.mode != vmNamed: return false
  for m in state.vendor.load.maps:
    if m.name == state.vendor.choice.name: return false
  true


func missingWords*(state: AppState): string =
  ## Why the project's vendor map decodes nothing: it is not among the maps loaded.
  "The project's vendor map " & state.vendor.choice.name & " is not among the vendor " &
    "header maps loaded: no vendor block is decoded in this project, and the choice is " &
    "kept (it is used again when the map is there)."


func vendorGen*(state: AppState): int {.inline.} =
  ## How many loads of the maps were taken in; a decode made with an earlier one is stale.
  state.vendor.gen


func addFolderRefusal*(state: AppState; path: string): string =
  ## Why `ckProjectFolder` `faAdd` of `path` (canonical) is refused, or ""; looks at no disk.
  template p: untyped = state.project
  if p.dir.len == 0: "no project is open"
  else: p.doc.dataRefusal(p.dir, p.folders, path)


func crsLocked*(state: AppState): bool =
  ## The project's coordinate system is locked while its database holds a survey.
  state.inProject and state.project.surveyHeld

func mapCrs*(state: AppState): Option[CrsDef] =
  ## The coordinate system the map is in: the project's when a project is open (none when it
  ## names none), else the one chosen for this run; none when neither is set.
  if state.project.dir.len > 0: state.project.doc.crs
  else: state.crs.runCrs

func importing*(state: AppState): bool {.inline.} =
  ## Whether a survey import is under way: its match, or the loads of its
  ## files onto the map.
  state.survey.importing or state.project.survey == srKeeping


func clearSurveyRefusal*(state: AppState; origin: CommandOrigin): string =
  ## Why the survey cannot be cleared now; "" when it can. An agent below the level
  ## clear needs cannot: keep while the project keeps it, otherwise change. A window is
  ## not held to a level. `clear survey` refuses with these words, and the locked
  ## survey-file sentence uses them.
  let kept = state.inProject and state.project.surveyHeld
  if origin != coWindow:
    let need =
      if kept: alKeep
      else: alChange
    if state.agentLevel < need:
      return "\"" & $ckClearSurvey & "\" needs " & agentLevelWord(need) &
        "; this run is at " & agentLevelWord(state.agentLevel) &
        ". The user raises it in Settings > Agent."
  ""


func fileCrsLockedWords*(state: AppState; name: string; origin: CommandOrigin): string =
  ## What is said when the source system of survey file `name` cannot be changed: the
  ## survey is loaded. The clear steps, when the survey can be cleared now; otherwise
  ## the reason `clear survey` would give (`clearSurveyRefusal`).
  let why = state.clearSurveyRefusal(origin)
  if why.len == 0:
    "The coordinate system of " & name & " cannot be changed while the survey is loaded: " &
      "clear the survey (Project > Survey > Clear survey), choose the system, " &
      "then load the survey files again."
  else:
    "The coordinate system of " & name & " cannot be changed while the survey is loaded. " & why


# --------------------------------------------------- pictures under the map --

proc underlayPaths*(state: AppState; e: UnderlayEntry): seq[string] =
  ## Where `e` is looked for: the project's candidates, or the path it was added with.
  if state.inProject:
    result = candidates(ProjectPath(path: e.path, absolute: e.absolute), state.project.dir)
  if result.len == 0 and e.key.len > 0: result = @[e.key]


proc shownUnderlayBounds*(state: AppState): Bounds =
  ## The box of the underlays drawn now. Empty (`Bounds`' default: nothing in it) when the
  ## Underlays group is hidden, or none is drawn. Passed to the map's limits so an underlay
  ## larger than the survey can be reached. An empty box adds nothing (`followed`).
  result = Bounds()
  if mgUnderlays in state.settings.map.hiddenGroups: return
  for r in state.underlays:
    if r.isDrawn:
      let b = r.placement.bounds
      if b.west <= b.east and b.south <= b.north:
        result.incl(b.west, b.south)
        result.incl(b.east, b.north)


proc keptPatched*(state: AppState; kept: UnderlayEntry; was: string): seq[UnderlayEntry] =
  ## The project's list with the entry `was` named replaced by `kept` (what an open of
  ## that file learnt). No row is added or dropped.
  result = state.project.doc.underlays
  let k = result.find(was)
  if k >= 0: result[k] = kept


func storesKept*(fromAgent, agentKeeps, own, sessionOnly, known: bool;
    kind: UnderlayActionKind): bool =
  ## Whether this command writes what the project keeps of the row. An agent's fade or
  ## hide never does. A row the project does not keep is not written.
  if kind == uaAdd: return not fromAgent or agentKeeps
  if not known or sessionOnly: return false
  if not fromAgent: return true
  if not agentKeeps or kind in {uaShow, uaOpacity}: return false
  if kind in {uaRemove, uaMoveUp, uaMoveDown, uaFind}: return true
  own


proc copyKept*(row: var UnderlayRow; kind: UnderlayActionKind) =
  ## Copies onto `kept` only the fields this command stores. Show and opacity are copied
  ## only when the caller has already decided the command writes them.
  case kind
  of uaShow: row.kept.shown = row.entry.shown
  of uaOpacity: row.kept.opacity = row.entry.opacity
  of uaSystem, uaClearSystem:
    row.kept.crs = row.entry.crs
    row.kept.crsLater = row.entry.crsLater
  of uaFind:
    row.kept.path = row.entry.path
    row.kept.absolute = row.entry.absolute
    row.kept.identified = row.entry.identified
    row.kept.size = row.entry.size
    row.kept.modified = row.entry.modified
    row.kept.quick = row.entry.quick
  of uaAdd, uaRemove, uaMoveUp, uaMoveDown: discard


func differingUnits*(state: AppState; all: seq[tuple[what: string; unit: SurveyUnit]]):
    seq[SurveyUnit] =
  ## The different units the sources name, the map's first; none when they agree.
  var units: seq[SurveyUnit]
  for (what, u) in all:
    # A seismic file's headers' "feet" may be US survey feet (SEG-Y cannot
    # tell them apart): no disagreement with a survey in US survey feet.
    let loose = u == suFeet and what.endsWith("'s headers") and
      not what.startsWith("the units confirmed")
    if u notin units and not (loose and suUsFeet in all.mapIt(it.unit)): units.add u
  if units.len >= 2: units
  else: @[]


func shownDomain*(state: AppState): RelationDomain =
  ## The domain of the record on show in the main panel: `rdReceiver` for a
  ## receiver gather (told from its stations, `relationside`: a time sliced
  ## receiver gather of one shot is one too), else `rdSource` (a shot, or no record).
  let g = state.selection.activeGather
  let i = state.findSession(g.file)
  if i >= 0: state.sessions[i].domainOf(g.gather) else: rdSource


func shownPlace*(state: AppState; s: Session; gather: int;
    domain: RelationDomain): Placed =
  ## For a record whose headers name no station of the role its relation
  ## record is found by (a shot's source, a receiver gather's receiver): the
  ## loaded survey files' station at the record's own place (`stationNear`).
  ## Not found when the headers name one, or nothing is there.
  state.survey.shownPlace(s, gather, domain)


func shownSpread*(state: AppState): PlannedSpread =
  ## The spread planned for the record on show in the main panel (its
  ## receivers; for a receiver gather, the receiver's shots): that of the
  ## relation record its check found (`followRecordQc`, as the map's
  ## filters use it), in the loaded relation records or those made from
  ## the template; `record` -1 for none, and while the check runs.
  let domain = state.shownDomain
  result = PlannedSpread(domain: domain)
  let g = state.selection.activeGather
  template q: untyped = state.recordQc
  if q.key.file != g.file or q.key.gather != g.gather or q.key.domain != domain or
      q.record < 0:
    return
  result = state.survey.layers.checkedSpread(state.madeRelations(domain), domain, q.records,
    q.fixed)
  result.byPlace = q.byPlace


func spreadAt*(state: AppState; p: PointRef): PlannedSpread =
  ## The spread planned at map point `p` when records of the domain shown
  ## are keyed by its role (a source; in a file of receiver gathers, a
  ## receiver): every record of its station together. `record` -1 for none.
  let domain = state.shownDomain
  result = PlannedSpread(domain: domain)
  let i = state.survey.layers.find(p.layer)
  if p.role != (if domain == rdSource: prSource else: prReceiver) or i < 0 or
      p.point notin 0 ..< state.survey.layers.layers[i].points[p.role].len:
    return
  template ps: untyped = state.survey.layers.layers[i].points[p.role]
  let st = ps.station[p.point]
  # An open file's own point whose headers name no station: the survey file's at its place.
  let (has, key) = if st.known: (true, stationKeyOf(st))
                   else: state.survey.layers.stationNear(p.role, ps.index.x(p.point), ps.index.y(p.point))
  if has: result = state.survey.layers.plannedSpread(state.madeRelations(domain), domain, key)


func wantedSpreads*(state: AppState): SpreadInputs =
  ## The relation records the map's template box and its filter "missing
  ## from the template" need made: none while both are off or the loaded
  ## survey files have them; X records from the template when no X records
  ## are loaded (S and R files are); O records from the X records for a
  ## receiver gather when no O records are loaded (not by the spreads' job: the
  ## survey's one derivation, `derivedReceivers`). With the filter "spread
  ## not the template" on, the X records loaded compared with theirs.
  let planned = state.settings.map.templateBox or mfMissing in state.settings.map.filters
  let compare = mfSpreadDiffers in state.settings.map.filters
  if not (planned or compare): return
  var (sources, receivers, xs, os) = (false, false, false, false)
  var files: typeof(result.files)
  for i in 0 ..< state.survey.layers.layers.len:
    template l: untyped = state.survey.layers.layers[i]
    if l.origin == loSurveyFile:
      files.add (l.path, l.size, l.modified, l.spsChoices)
      sources = sources or l.points[prSource].len > 0
      receivers = receivers or l.points[prReceiver].len > 0
      xs = xs or l.xRuns > 0
      os = os or l.relationRuns > l.xRuns
  if planned and not xs and sources and receivers:
    result = SpreadInputs(files: files, spec: state.settings.map.spreadTemplate,
      needs: {snGenerate})
  elif planned and xs and not os and state.shownDomain == rdReceiver:
    result = SpreadInputs(files: files, needs: {snReceivers})
  if compare and xs:
    result.files = files
    result.needs.incl snCompare


proc stillHangs*(state: AppState; path: string): bool =
  ## Whether a shots job given up on file `path` (it did not answer) still
  ## runs: the file is not tried again meanwhile, as each try that hangs
  ## holds a thread until the drive answers.
  for s in state.shots.stuck:
    if s.path == path and state.jobs.workingOn(s.job): return true


func qcRelations*(state: AppState; domain: RelationDomain): (ref SurveyGeometry, string) =
  ## The relation records the record shown is checked against: the first
  ## loaded survey file's of `domain`; else for a receiver gather the O records derived from
  ## the X file (`derivedReceivers`, as the Records window reads them); else those made
  ## from the template.
  let i = state.survey.layers.listedLayer(domain)
  let derived = if domain == rdReceiver: state.derivedReceivers else: nil
  if i >= 0: (state.survey.layers.layers[i].relations, state.survey.layers.layers[i].name)
  elif not derived.isNil: (derived, "the O records derived from the X records")
  elif not state.spreads.relations.isNil and state.spreads.relations[].relationCount(domain) > 0:
    (state.spreads.relations, "the template generated")
  else: (nil, "")


func joinOptions*(state: AppState): JoinOptions =
  ## The project's join options, else the session's.
  if state.inProject: state.project.doc.options else: state.settings.join


proc qualityJoinKey*(state: AppState): string =
  ## Identifies the cached quality join, cheaply enough for every frame, by survey files, join
  ## options, station moves and vendor maps.
  result = surveySignature(state.survey.layers) & "|" & $state.joinOptions & "|" &
    $state.stationMovesRevision & "|" & $state.vendorGen


func templateAvailable*(state: AppState; k: int): bool =
  ## Whether a relation file (or a generated template) is there to check the record
  ## `panels[k]` shows against.
  let i = state.shownFile(k)
  if i < 0: return false
  let domain = state.sessions[i].domainOf(state.panels[k].layers[0].source.gather)
  not state.sessions[i].noSeismic and not state.sessions[i].isSignature and
    not state.qcRelations(domain)[0].isNil


func recordPanel*(state: AppState; file: SessionId; gather: int): int =
  ## The record panel that shows record `gather` of open file `file` (the main panel first);
  ## -1 for none.
  result = -1
  for k in 0 ..< state.panels.len:
    template p: untyped = state.panels[k]
    if p.shows == psTraces and p.layers.len > 0 and p.layers[0].source.kind == lsRecord and
        p.layers[0].source.file == file and p.layers[0].source.gather == gather and
        (result < 0 or p.id == MainPanel):
      result = k


func aroundBuilt*(state: AppState; id: PanelId): int =
  ## How many times the windows of panel `id` were made (`refreshAround`); 0 when it has none.
  ## A pan or a zoom makes none.
  for c in state.arounds:
    if c.panel == id: result = c.built


func breakFilterWords*(state: AppState): string {.inline.} =
  ## The traces the first-break filters do not judge, in a line (no break found, beyond the
  ## offsets where breaks are seen); "" when none, or while no first-break filter is on.
  state.breakFilters.hits.notJudged


func breakFilterRevision*(state: AppState): int {.inline.} =
  ## Bumped whenever what the first-break filters show changes.
  state.breakFilters.revision


func chosenSignature*(c: SignatureChoice; kind: SignatureKind): SignatureChoice =
  ## `c` with the interval resolved, as a decoded session states it.
  result = c
  if result.intervalUs <= 0: result.intervalUs = defaultIntervalUs(kind)


func includesSubfolders*(state: AppState): bool =
  ## Whether the file list lists the subfolders' files too: the open project's
  ## choice (the session overlay when one is set), else the settings'.
  if state.project.dir.len > 0:
    if state.subfolderOverlay.on: state.subfolderOverlay.value
    else: state.project.doc.includeSubfolders
  else: state.settings.files.subfolders


func newerSameController*(f: FileList; e: FileEntry): bool =
  ## Whether a `.dat` of the same controller with a later trigger is listed: the controller
  ## has moved on, so a stopped recording of it will not be written to again.
  for o in f.entries:
    if o.kind == fkDat and o.sweep.problem.len == 0 and o.sweep.controller == e.sweep.controller and
        o.sweep.triggerNs > e.sweep.triggerNs:
      return true


func followKey*(e: FileEntry): int64 =
  ## How new a file is for "Follow the latest": a signature file by its trigger (the copy's or
  ## the radio transfer's modification time says nothing), any other by its modification time.
  if e.kind in SignatureFileKinds: sweepKey(e)
  else: int64(e.modified.toUnix) * 1_000_000_000 + e.modified.nanosecond


func findPattern*(patterns: openArray[OutputPattern]; name: string): int =
  ## The pattern whose label matches `name`, spaces stripped, case ignored.
  ## -1 when `name` is empty or names nothing.
  let want = strip(name)
  if want.len == 0: return -1
  for i, p in patterns:
    if cmpRunesIgnoreCase(p.name, want) == 0: return i
  -1


func findText*(texts: openArray[OutputText]; name: string): int =
  ## The template whose name matches `name`, spaces stripped, case ignored.
  ## -1 when `name` is empty or names nothing.
  let want = strip(name)
  if want.len == 0: return -1
  for i, t in texts:
    if cmpRunesIgnoreCase(t.name, want) == 0: return i
  -1


func auxMarkWords*(position: int; state: AuxMarkState; ms: float64): string =
  ## What a window says of auxiliary trace `position`'s correlation mark.
  let what = "Auxiliary trace " & $position
  case state
  of amMarked:
    let text = if ms == trunc(ms) and abs(ms) < 1e15: $int64(ms) else: formatFloat(ms, ffDecimal, 3)
    what & " is marked for correlation, shifted by " & text & " ms"
  of amNotMarked: what & " is marked not for correlation"
  of amForget: what & " has no mark"


func stationWords*(k: StationKey): string =
  ## "12/1007", or "12/1007 index 2" for a station with an index above 1.
  func num(x: float64): string =
    if x == round(x) and abs(x) < 1e15: $int64(x) else: formatFloat(x, ffDecimal, 2)
  num(k.line) & "/" & num(k.point) & (if k.index > 1: " index " & $k.index else: "")


func keysInMemory*(state: AppState; trace: int): Option[TraceKeys] =
  ## The keys the index holds of survey-wide trace `trace`, as a survey join or a station
  ## move left them; none when no open file has it or the file has no keys. Reads no file.
  result = none(TraceKeys)
  let i = state.findTrace(trace)
  if i < 0: return
  let local = trace - state.sessions[i].base
  template keys: untyped = state.sessions[i].filePtr[].index.keys
  if local in 0 ..< keys.len: result = some(keys[local])


func sensorUnitOf*(word: string): Option[SensitivityUnit] =
  ## The unit a command names, by its symbol (`$unit`), or the plain-text form of one.
  let w = word.strip.replace("u", "µ")
  for u in OfferedUnits:
    if $u == w or $u == w.replace("2", "²"): return some(u)


func findBinary*(sets: openArray[OutputBinary]; name: string): int =
  ## The set whose name matches `name`, spaces stripped, case ignored.
  ## -1 when `name` is empty or names nothing.
  let want = strip(name)
  if want.len == 0: return -1
  for i, b in sets:
    if cmpRunesIgnoreCase(b.name, want) == 0: return i
  -1


proc refsWritable*(state: AppState): string =
  ## Why the archive in force cannot be written; "" when it can.
  if state.refsHome.len == 0: "there is no reference archive in this run"
  else: ""


proc shownDtMs*(state: AppState): float64 =
  ## The sample interval of the file the Seismic window shows, in ms; 0 when
  ## it shows none, or the headers give none.
  let k = state.findPanel(MainPanel)
  if k < 0 or not state.panels[k].laidOut or state.panels[k].layout.noInterval: return 0
  state.panels[k].layout.dtMs


func shownLengthMs*(state: AppState): float64 =
  ## The length of the longest trace of the record the Seismic window shows, in ms
  ## (samples × interval, 12 000 samples at 1 ms are 12 000 ms); 0 when it shows none, or the
  ## headers give no interval.
  let k = state.findPanel(MainPanel)
  if k < 0 or not state.panels[k].laidOut or state.panels[k].layout.noInterval or
      state.panels[k].layout.samples < 2: return 0
  float64(state.panels[k].layout.samples) * state.panels[k].layout.dtMs


func shownIntervalMs*(state: AppState): float64 {.inline.} =
  ## `shownDtMs`, for the Generate dialog's default.
  state.shownDtMs


proc pilotKey*(rule: PilotRule; file, record: string; trace: int; flip: bool;
    filters, own: string): string =
  ## What a pilot of the record depends on, so a late answer is dropped and a
  ## change of its reversal, filters or own filter asks again.
  file & "|" & record & "|" & $trace & "|" & $flip & "|" & $rule.aux & "|" & $rule.trace &
    "|" & $rule.startMs & "|" & $rule.spanMs & "|" & $rule.phaseDeg & "|" & filters & "|" & own


proc shownRecord*(state: AppState): tuple[i, g: int] =
  ## The file and the gather (record) the Seismic window shows; -1 for none.
  result = (-1, -1)
  let k = state.findPanel(MainPanel)
  if k < 0 or not state.panels[k].laidOut or state.panels[k].layers.len == 0: return
  let i = state.shownFile(k)
  if i < 0: return
  result = (i, state.panels[k].layers[0].source.gather)


func pilotShownKey*(state: AppState): string =
  ## Which record the Seismic window shows (its file and gather): what the Generate
  ## dialog's pilot preview must follow.
  let (i, g) = state.shownRecord
  if i < 0: "" else: state.sessions[i].path & "#" & $g

func surveyHead*(state: AppState; path: string): int {.inline.} =
  ## Index in `heads` for this path, or -1 if never requested.
  state.crs.surveyHead(path)

func unitChoices*(state: AppState): lent ImportUnits {.inline.} =
  ## The units the user chose by hand (`ckChooseUnit`): per survey (its
  ## files) and per seismic file; what the headers say never replaces them.
  state.crs.unitChoices

func crsCatalog*(state: AppState): lent CrsCatalog {.inline.} =
  ## The coordinate systems the library lists, for the chooser: `catIdle` until
  ## `needCrsCatalog` asked, `catLoading` while the job reads them, then
  ## `catReady` with the rows or `catUnavailable` with the reason (`retry`: a later
  ## ask tries again).
  state.crs.catalog

func crsChoices*(state: AppState): lent ImportCrs {.inline.} =
  ## The systems the user chose by hand for survey files (`ckChooseCrs`); what the headers
  ## say never replaces them.
  state.crs.crsChoices

func crsSerial*(state: AppState): int {.inline.} =
  ## The number of the last CRS lookup asked for or voided.
  state.crs.crsSerial

func runCrs*(state: AppState): lent Option[CrsDef] {.inline.} =
  ## The coordinate system chosen for this run without a project.
  state.crs.runCrs

func heads*(state: AppState): lent seq[SurveyHead] {.inline.} =
  ## What survey files' headers say of their unit (`ckSurveyUnits`); `done`
  ## false until a file's first job answers.
  state.crs.heads

func underlays*(state: AppState): lent seq[UnderlayRow] {.inline.} =
  ## The pictures under the map, the top one first, with how each opened.
  state.underlays

func keptUnderlays*(state: AppState): seq[UnderlayEntry] =
  ## What a project keeps of the underlays. With a project open, that list. A writable
  ## project's list is the kept rows on the map, in that order; a session-only row is
  ## not in it. With none, the user's underlays in the session.
  if state.inProject: return state.project.doc.underlays
  for r in state.underlays:
    if not r.sessionOnly: result.add r.kept

func joinReport*(state: AppState): lent JoinReport {.inline.} =
  ## How the last join ended (its `serial` goes up with each).
  state.survey.joinReport

func surveyImportReport*(state: AppState): lent JoinReport {.inline.} =
  ## The direct import report that supplies the flagged-stations table.
  state.survey.joinReports.imported
