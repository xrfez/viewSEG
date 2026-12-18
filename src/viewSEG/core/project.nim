## A project: one folder the user makes for one job, the home of what the
## job keeps (docs/project.md). This module holds its types and its rules,
## with no file read or written: where its parts are, how a path kept in
## it is looked for again (relative to the project folder first, then where
## it was last found, then beside the project), and what a folder named to
## the program is (a project, or a data folder).
##
## ```
## <project>/
##   project.nif          the project document (`core/projectnif`)
##   layout.nif           the windows' arrangement and the Files window's sort, filter,
##                        controller and vibrator, and the Records and Trace rules
##                        windows' sorts
##   references/          the project's reference traces and their archive index
##   grids/               the project's coordinate transformation grid files
##   vendormaps/          the project's vendor header maps (`core/vendormaps`)
##   Logs/                one message log per program start
##   owner.nif, .lock     who has the project open, and the lock between programs
##   records.vsdb         a copy of the local records database, written by Backup
## ```
##
## The project's survey, shot table, and remembered data-file edits live in its
## local records database.

import std/[options, os, strutils, times]
import parseSEG
import breakmodel, crsdef, displaypresets, edits, filesystem, join, nif, outputbinary, outputnames,
    outputtext, processing, shotlayout, shotlog,
  qclimits, sensors, stationmoves, survey, tracerules, underlays, vendormaps, vibprofile, windowbook
from records/jobqueries import SurveyPreplot
from session import SessionId
from records/travelnames import FolderCopyName
from records/projectdbfiles import FoundDb
from app/surveygrids import SurveyGrids
from app/surveyrequest import SpsChoices

const
  ProjectFileName* = "project.nif"       ## the project document, in the project folder
  ProjectVersion* = 1                    ## the document's format
  ProjectLayoutName* = "layout.nif"      ## the windows' arrangement in the project
  SurveyFolder* = "survey"               ## legacy survey folder and prefix of generated O paths
  GridsFolder* = "grids"                 ## coordinate transformation grid files of the project
  SurveyStoreName* = "survey/survey.bin" ## Legacy binary survey.
  SurveyNotImported* = "not imported on this computer" ## status of an entry missing from the database
  LockName* = ".lock"                    ## the lock between programs
  OwnerName* = "owner.nif"               ## who holds the lock
  MaxProjectData* = 64                   ## data folders a project keeps, at most
  MaxShotLogColumns* = 256               ## columns a stored map keeps, at most
  MaxShotLogSentinels* = 64              ## sentinels a stored map keeps, at most
  MaxShotLogName* = 120                  ## a shot log's name, at most, in characters
  MaxShotLogSkip* = 1_000_000            ## lines a stored map skips, at most
  MaxOutputTexts* = 32                   ## text header templates a project keeps, at most
  MaxOutputBinaries* = 32                ## binary header sets a project keeps, at most
  MaxOutputPatterns* = 32                ## name patterns a project keeps, at most

type
  ProjectPath* = object
    ## A folder or file a project names: relative to the project folder, and
    ## where it was last found.
    path*: string ## relative to the project folder ("/" between parts); "" when there is none
    absolute*: string ## where it was last found

  SurveyEntry* = object            ## An original in the project's survey listing, identified at import.
    kind*: JoinFileKind            ## format identified at import
    role*: CsvRole                 ## CSV: which stations its rows are
    choices*: SpsChoices           ## How the SPS records were read. Default for SEG P1 and CSV.
    onlyKinds*: set[SurveyContent] ## kinds held after a partial replacement
    original*: ProjectPath         ## the paths recorded for the original or generated layer
    size*: int64                   ## the original's size at import
    modified*: Time                ## its modification time then
    quick*: uint64                 ## its first and last 64 KiB's hash then (`quickIdentity`)
    full*: uint64                  ## the full hash of the original at import, or 0 when unknown
    changedModified*: Time
      ## the original's modification time when it was found changed by a read of every
      ## byte: not read again until its time moves
    crs*: Option[SourceCrs]
      ## the source system kept for this entry, if any
    crsLater*: seq[NifNode]
      ## children of its `(crs)` this version does not know, written back
    crsOfLater*: seq[NifNode]
      ## children of its `(of)` in `(surveycrs)` this version does not know, written back

  ImportFile* = object
    ## An interrupted import's original and reading choices, checked on reopen.
    kind*: JoinFileKind  ## as the import told it (`SurveyEntry.kind`)
    role*: CsvRole
    choices*: SpsChoices ## SPS reading choices recorded for the original.
    original*: ProjectPath
    known*: bool         ## the original's identity below was taken
    size*: int64         ## the original's size when the import began
    modified*: Time      ## its modification time then
    quick*: uint64       ## its first and last 64 KiB's hash then (`quickIdentity`)

  VibJobWeights* = object
    ## The job's vibrator weights, once for the project, in kilograms. Not a file
    ## header's. NaN: that weight was not set.
    holdDownKg*: float64 = NaN
    baseplateMassKg*: float64 = NaN
    reactionMassKg*: float64 = NaN
    later*: seq[NifNode]
      ## fields of the weights tree this version does not know, written back

  LastShotMap* = object
    ## The column map used last for a shot log in this project, and the header
    ## names it was read with. Removing a log does not clear it. Absent
    ## (`none`) means nothing is remembered. The names are not fields of
    ## `ShotLogMap`.
    map*: ShotLogMap
    headers*: seq[string]
    mapLater*: seq[NifNode]
      ## fields of the map this version does not know, written back inside it
    later*: seq[NifNode]
      ## fields beside the map this version does not know, written back

  StoreInfo* = object
    ## The survey as held in the records database: its station and relation counts, read
    ## with the list of held files and published with it; a station without coordinates
    ## counts. `format`, `bytes` and `hash` describe a `survey.bin` an earlier version wrote; 0 since
    ## the survey is held in the records database.
    format*: int
    bytes*: int64
    hash*: uint64 ## XXH64 of the whole file
    sources*, receivers*: int
    relations*: int
      ## the X records (source-domain relations; `(relations n)` in the document, as
      ## it always was, so an older build and an older document read as before)
    receiverRelations*: int ## the O records (receiver-domain relations)
    splitKnown*: bool
      ## `relations` and `receiverRelations` are the X and O counts apart; false for a
      ## document of an earlier build, whose `relations` held both

  ProjectDoc* = object
    ## What the project document holds.
    version*: int = ProjectVersion      ## as read: a later version's is not opened
    id*: string ## 32 lower-case hexadecimal characters, made with the project; "" when the document has none
    name*: string
    created*: Time
    data*: seq[ProjectPath]             ## the data folders, the first listed when the project opens
    survey*: seq[SurveyEntry]           ## the files confirmed by the records database
    unheld*: seq[SurveyEntry]           ## document entries the local database has yet to confirm
    importing*: seq[ImportFile]         ## entries of an interrupted import, checked on reopen
    retiredCsv*: string                 ## `readProject` names the omitted CSV survey entries; never saved
    options*: JoinOptions               ## the import's options
    units*: JoinUnits                   ## its units, as the user confirmed them or the headers said
    notes*: seq[string]                 ## Datum and unit notes from the survey files' headers.
    fileMoves*, fileRules*: int
      ## the moves and rules an older file's `(stationMoves)` and `(traceRules)` hold: read,
      ## counted and not kept (the records database holds the lists); never written
    crs*: Option[CrsDef] ## the project's coordinate reference system, when chosen
    crsLater*: seq[NifNode] ## children of its `(crs)` this version does not know
    surveyCrsLater*: seq[NifNode] ## children of `(surveycrs)` this version does not know
    underlays*: seq[UnderlayEntry] ## the pictures under the map, the top one first
    underlaysLater*: seq[NifNode] ## children of `(underlays)` this version does not know
    imported*: Time ## when the survey was imported
    store*: StoreInfo
    displayPresets*: seq[DisplayPreset] ## named displays in the order saved
    processing*: Processing ## stored plot filters, unfiltered when absent from the file
    outputPatterns*: seq[OutputPattern]
      ## how a file written from this project is named
    hasOutputPatterns*: bool
      ## `outputPatterns` were set in the project (else today's naming)
    outputPattern*: string
      ## the pattern used, by its label; "" is today's naming
    outputPatternLater*: seq[seq[NifNode]]
      ## children of each pattern this version does not know, written back
    outputPatternsLater*: seq[NifNode]
      ## children of `(outputPatterns)` this version does not know, written back
    outputTexts*: seq[OutputText]
      ## the SEG-Y text header templates of this project
    hasOutputTexts*: bool
      ## `outputTexts` were set in the project
    outputText*: string
      ## the template used, by its name; "" makes Output write the viewSEG default text header,
      ## while a slice by shot log writes its own header
    outputTextLater*: seq[seq[NifNode]]
      ## children of each template this version does not know, written back
    outputTextsLater*: seq[NifNode]
      ## children of `(outputTexts)` this version does not know, written back
    outputBinaries*: seq[OutputBinary]
      ## the SEG-Y binary header sets of this project
    hasOutputBinaries*: bool
      ## `outputBinaries` were set in the project
    outputBinary*: string
      ## the set used, by its name; "" writes no binary header values
    outputBinaryLater*: seq[seq[NifNode]]
      ## children of each set this version does not know, written back
    outputBinariesLater*: seq[NifNode]
      ## children of `(outputBinaries)` this version does not know, written back
    auxMarks*: seq[AuxMarkEntry]
      ## the auxiliary positions marked for correlation in every file of the project, ascending
      ## by position; each `marked`, with its shift in `ms`
    auxMarksLater*: seq[NifNode]
      ## children of `(auxMarks)` this version does not know, written back
    breakModel*: BreakModel ## the first-break model, fitted to each record by default
    referenceId*: string
      ## the reference the plots use in this project; "" is the recorded reference, or the aux reference
    lastFolder*: string
      ## the folder the Files panel listed last in this project, as "N|rest": data folder
      ## N (from 0, as listed in `data`) and the path below it ("" for the folder itself),
      ## so it is found again wherever the data folder is; listed again when the project
      ## opens. Removing a data folder forgets it when N was that folder, and drops N by
      ## one when N pointed past it
    includeSubfolders*: bool
      ## the Files panel lists the subfolders' files too
    vibRoles*: seq[string]
      ## the vibrator signature's roles chosen by hand in this project, per file layout
      ## (`choiceText`)
    vibTops*: seq[string]
      ## the vibrator signature's top frequency typed per reference in this project
      ## (`topText`: "220.0 reference-id")
    vibProfile*: VibQcProfile
      ## the job's vibrator QC profile, when `hasVibProfile`: settings taken from
      ## one Vibrator window so a QC run can apply them to other files
    hasVibProfile*: bool
      ## `vibProfile` was stored; an older project, or one with none, is false
    vibJobWeights*: VibJobWeights
      ## the job's hold-down, baseplate and reaction mass, in kilograms (`jobWeights`)
    qcLimits*: JobLimits
      ## the job's QC limits, when a part was set (`hasAmplitude` and the rest): not a
      ## copy of today's values. A part not set is absent
    stationMoves*: StationMoves
      ## receiver stations moved during a deployment: a new position from a time
      ## on, not written into the seismic file or the survey file
    traceRules*: TraceRules
      ## edits that hold for one receiver from a record on (`core/tracerules`), not written
      ## into the seismic file
    sensors*: SensorTable
      ## the sensors the traces were recorded with, one row per component, as typed
    sensorsLater*: seq[NifNode]
      ## children of `(sensors)` this version does not know, written back
    vendorChoice*: VendorChoice
      ## the vendor map rule of the project's files (`core/vendormaps`); automatic when
      ## the document says nothing
    lastShotMap*: Option[LastShotMap]
      ## the column map used last; absent in an older document is none
    shotLayout*: ShotLayout
      ## how the shot table's grid is laid out (its sort, column order, widths, hidden
      ## columns), by the table's column names (`tableKey`); the default when absent
    shotTableLater*: seq[NifNode]
      ## children of `(shotTable)` this version does not know, written back
    later*: seq[NifNode]
      ## what the document holds that this version does not know (a later
      ## version's), written back as it was

  FolderAction* = enum
    ## What `project folder` does to a project's data folders.
    faAdd = "add"
    faRemove = "remove"
    faLocate = "locate" ## a missing folder is at the place given

  PlaceState* = enum
    ## Where a folder or file a project names stands.
    psLooking = "looking"           ## not looked at yet
    psFound = "found"
    psMissing = "missing"           ## at none of its places
    psNotAnswering = "notAnswering" ## its drive did not answer

  OriginalState* = enum
    ## A survey original compared with its identity at import.
    osLooking = "looking"
    osAsCopied = "asCopied" ## its size, modification time and hash match the import
    osChanged = "changed"   ## it changed since import
    osNotFound = "notFound" ## the original could not be located

  OriginalLook* = object
    ## What a look at an original found.
    state*: OriginalState
    path*: string      ## where it was found ("" when it was not)
    size*: int64
    modified*: Time
    readChanged*: bool ## found changed by a read of every byte, its time having moved
    confirmed*: bool   ## the time changed but the full hash still matches

  Owner* = object
    ## Who has a project open (`owner.nif`): said to a second program.
    host*, user*: string
    pid*: int
    since*: Time

  PlaceLook* = object
    ## What a look at a data folder found.
    state*: PlaceState
    path*: string ## where it was found; "" when it was not

  NewsKind* = enum
    ## What a project's job posts (`mkProject`).
    pnOpened    ## a project opened (or made): its document, its lock, where its parts are
    pnInspected ## a project's document, lock availability and folder writability checked
    pnSurvey    ## Held survey geometry and map layers restored from the records database.
    pnLooked    ## its data folders looked at again
    pnOriginals ## its survey originals looked at (a job of their own: they may be large and far)

  StartProjectNews* = object
    ## Data paths and the refused first attempt, if any, of a startup open.
    files*: seq[string] ## data paths to browse once a project has opened
    quiet*: bool        ## list the recent folder quietly, without opening its first file
    useOrigin*: bool    ## the chosen project opened for the explicit request's origin
    refusal*: string    ## the first refusal after a successful fallback, otherwise ""

  ProjectNews* = object
    ## A project's job's result, for the UI thread.
    dir*: string                         ## the project folder
    folders*: seq[PlaceLook]             ## pnOpened, pnLooked: each data folder
    originals*: seq[OriginalLook]        ## pnOriginals only, in held file order
    problems*: seq[string]               ## pnOpened: recoverable problems to log
    case kind*: NewsKind
    of pnOpened:
      startup*: Option[StartProjectNews] ## startup data and any refusal kept after fallback
      doc*: ProjectDoc
      failure*: string                   ## why it could not be opened or made; "" when it was
      retiredCsv*: string                ## the warning for CSV survey entries the open omitted; "" for none
      refusal*: string                   ## why a project whose document was read cannot be used
      lock*: FileLock                    ## taken: this program writes the project
      owner*: Owner                      ## who holds the lock, when it was not taken
      layout*: string                    ## the project's window arrangement; "" for none
      windows*: WindowBook               ## its window book; the default when the file has none
      layoutFound*: bool                 ## a layout file was read
      created*: bool                     ## made by New project
      found*: FoundDb                    ## no records database here: one to offer (`findGoneDb`)
    of pnInspected:
      openProblem*: string               ## the startup refusal sentence, or "" when usable
    of pnSurvey:
      heldLayers*: seq[SurveyLayer]      ## Map layers of the held files, in import order.
      heldFiles*: seq[SurveyEntry]       ## Descriptions of the held originals.
      heldCounts*: StoreInfo
        ## What the held files hold, read with `heldFiles` in the same request.
      importOptions*: JoinOptions        ## Options from the import whose records were committed.
      importUnits*: JoinUnits            ## Units from the import whose records were committed.
      committed*: bool
        ## The import's records were committed, its map rebuilt or not: the document takes
        ## its options, units and held files (`heldFiles`) even when `surveyFailure` is set.
      importSentence*: string ## Import summary or a warning that the saved map needs reopening.
      importWarning*: bool ## The import reported conflicting positions.
      importSession*: SessionId ## File selected for matching at import.
      missingDatum*: seq[string] ## Originals waiting for a coordinate system.
      refusedCrsPaths*: seq[string] ## Originals sharing the choice that was refused.
      geometry*: ref SurveyGeometry ## moved, never shared; nil when it failed
      survey*: JoinSurvey
      preplot*: ref SurveyPreplot ## Placed stations from an import or update, nil for a map restore.
      layers*: int ## the layers posted before it
      surveyGrids*: Option[SurveyGrids] ## missing grids when the map layers were rebuilt
      restoreMs*: float64 ## how long the restore took
      surveyFailure*: string
    of pnLooked, pnOriginals:
      discard

func finiteWeight(x: float64): bool {.inline.} =
  x == x and x != Inf and x != -Inf

func sameWeight(x, y: float64): bool {.inline.} =
  x == y or (x != x and y != y)

func weightsSet*(w: VibJobWeights): bool =
  ## Whether any weight was set, or a newer document left a field to keep.
  finiteWeight(w.holdDownKg) or finiteWeight(w.baseplateMassKg) or
    finiteWeight(w.reactionMassKg) or w.later.len > 0

func `==`*(a, b: VibJobWeights): bool =
  ## Whether two jobs' weights are the same, a NaN (unset) equal to a NaN.
  ## `later` is what a newer document kept, not a weight, so it is not compared.
  sameWeight(a.holdDownKg, b.holdDownKg) and
    sameWeight(a.baseplateMassKg, b.baseplateMassKg) and
    sameWeight(a.reactionMassKg, b.reactionMassKg)

func jobWeights*(d: ProjectDoc): VibJobWeights =
  ## The job's vibrator weights (hold-down, baseplate, reaction mass), in kilograms.
  d.vibJobWeights

proc `jobWeights=`*(d: var ProjectDoc; w: VibJobWeights) =
  ## Stores the job's vibrator weights. A weight not set is NaN.
  d.vibJobWeights = w

func choicesFor*(kind: JoinFileKind; choices: SpsChoices): SpsChoices {.inline.} =
  ## Only an SPS file keeps column choices. SEG P1 and CSV use their own readers.
  if kind == jkSps: choices else: SpsChoices()

iterator listedFiles*(d: ProjectDoc): SurveyEntry =
  ## All survey entries for saving the document and protecting paths from overwrite.
  for file in d.survey: yield file
  for file in d.unheld: yield file

iterator surveyOriginals*(doc: ProjectDoc): SurveyEntry =
  ## Listed originals missing here. The receiver relations made from X are rebuilt on import.
  for entry in doc.unheld:
    if not entry.original.path.startsWith("survey/made/"):
      yield entry

func counted(n: int; noun: string): string =
  ## `n` and `noun`, plural unless `n` is 1.
  $n & " " & noun & (if n == 1: "" else: "s")

proc missingSurveyWords*(doc: ProjectDoc): string =
  ## One Import again notice for a missing survey or missing SEG P1 originals.
  var count = 0
  var missingP1 = false
  for entry in doc.surveyOriginals:
    inc count
    missingP1 = missingP1 or entry.kind == jkP1
  result = ""
  if count > 0:
    let date =
      if doc.imported == Time(): ""
      else: ", imported " & doc.imported.utc.format("yyyy-MM-dd")
    let files = counted(count, "file") & date
    if missingP1:
      result = "SEG P1 shots are missing from this database. Choose Import again to read " &
        "the missing originals (" & files & ")."
    elif doc.survey.len == 0:
      result = "The survey of this project (" & files & ") is not on this computer"

func heldWords*(held: StoreInfo): string =
  ## The stations and relation records `held` counts, as "R 26 stations, S 5 stations,
  ## X 3 records, O 24 records".
  "R " & counted(held.receivers, "station") & ", S " & counted(held.sources, "station") &
    ", X " & counted(held.relations, "record") & ", O " &
    counted(held.receiverRelations, "record")

func overwriteSurveyWords*(doc: ProjectDoc): string =
  ## Names the held stations and relation records an overwrite would replace, or that
  ## the project holds no survey yet (no survey file is held).
  if doc.survey.len == 0: "The project holds no survey yet."
  else: "Replaces the whole survey (" & heldWords(doc.store) & ")."

func hasImport*(d: ProjectDoc): bool {.inline.} =
  ## Whether the document lists an interrupted import.
  d.importing.len > 0

func projectDirOf*(path: string): string =
  ## The project folder `path` names: the folder itself, or the folder of a
  ## `project.nif` named. Touches no disk.
  if path.extractFilename == ProjectFileName: path.parentDir else: path

func documentOf*(dir: string): string {.inline.} =
  ## The project document of the project folder `dir`.
  dir / ProjectFileName

func partOf*(dir, part: string): string {.inline.} =
  ## A project-relative path resolved under `dir`.
  dir / part.replace('/', DirSep)

func joinFile*(entry: SurveyEntry; path: string): JoinFile {.inline.} =
  ## The held file's reading choices with the original's resolved path.
  JoinFile(path: path, kind: entry.kind, role: entry.role, choices: some(entry.choices))

func joinFile*(f: ImportFile): JoinFile {.inline.} =
  ## The interrupted entry's reading choices. The caller supplies the original's path.
  JoinFile(kind: f.kind, role: f.role, choices: some(f.choices))

func folderSpelling(path: string): string =
  result = path.replace('\\', '/')
  while result.len > 1 and result[^1] == '/': result.setLen(result.len - 1)

func folderKey*(path: string): string =
  ## What identifies a data folder's row, whichever system wrote it: the path with both
  ## separators read as one and none left at the end, a drive letter kept as the text it
  ## is ("C:/Survey/Day1"), folded to lower case on Windows. For comparing only: a stored
  ## path is never rewritten.
  result = path.folderSpelling
  when defined(windows): result = result.toLowerAscii

func sameFolder*(a, b: string): bool =
  ## Whether two paths name one data folder row; an empty path names none.
  a.len > 0 and b.len > 0 and a.folderKey == b.folderKey

func lastPart*(path: string): string =
  ## The last part of `path` in its original case, split at both separators; the
  ## whole path when it has no other part ("/" or "C:").
  let s = path.folderSpelling
  result = s.substr(s.rfind('/') + 1)
  if result.len == 0: result = s

func parentPart(path: string): string =
  let s = path.folderSpelling
  result = s.substr(0, s.rfind('/') - 1)

func isInside*(path, folder: string): bool =
  ## Whether `path` is `folder` or inside it (absolute and normalized, in either system's
  ## separators).
  if folder.len == 0: return false
  let (p, q) = (path.folderKey, folder.folderKey)
  let q1 = q.strip(leading = false, chars = {'/'})
  p == q or (p.len > q1.len and p.startsWith(q1) and p[q1.len] == '/') or
    (q.endsWith('/') and p.startsWith(q))

func isDataFolder*(doc: ProjectDoc; found: openArray[PlaceLook]; path: string): bool =
  ## Whether `path` (canonical) is a data folder of `doc`: where the document names it, or
  ## where it was `found`.
  for f in found:
    if f.path.sameFolder(path): return true
  for d in doc.data:
    if d.absolute.sameFolder(path): return true
  false

func dataFolderPlace*(doc: ProjectDoc; found: openArray[PlaceLook]; i: int): string =
  ## Where data folder `i` of `doc` is said to be: where it was `found`, else the absolute
  ## path the document stores, else its relative one, each as it stands. The Project window's
  ## row shows this string, and its Remove sends it.
  if i < found.len and found[i].path.len > 0: found[i].path
  elif doc.data[i].absolute.len > 0: doc.data[i].absolute
  else: doc.data[i].path

func findDataFolder*(doc: ProjectDoc; found: openArray[PlaceLook];
    asSent, canonical: string): int =
  ## The first data folder of `doc` that a path names, given `asSent` and made `canonical`:
  ## the one whose stored absolute path, stored relative path or `found` place equals either
  ## string, by `sameFolder`. The stored strings are compared, never rewritten: a document
  ## written on another system, or by hand, holds paths that making them canonical here
  ## would change. -1 when none does; an empty string names no folder.
  for i, d in doc.data:
    let at = if i < found.len: found[i].path else: ""
    for key in [asSent, canonical]:
      if key.sameFolder(d.absolute) or key.sameFolder(d.path) or key.sameFolder(at): return i
  -1

func dataRefusal*(doc: ProjectDoc; dir: string; found: openArray[PlaceLook];
    path: string): string =
  ## Why `path` (canonical) cannot be added to the data folders of the project in `dir`;
  ## "" when it can.
  if path.len == 0: "no folder was named"
  elif dir.isInside(path) or path.isInside(dir):
    "a project's data folder cannot hold the project, nor be inside it"
  elif doc.isDataFolder(found, path): path & " is a data folder of the project already"
  elif doc.data.len >= MaxProjectData:
    "a project has at most " & $MaxProjectData & " data folders"
  else: ""

proc placeOf*(dir, target: string): ProjectPath =
  ## `target` (absolute) as the project in `dir` keeps it: relative to `dir`
  ## where it can be (on another drive it cannot), and absolute.
  result = ProjectPath(absolute: target)
  try:
    let rel = relativePath(target, dir)
    if rel.len > 0 and not rel.isAbsolute: result.path = rel.replace(DirSep, '/')
  except Exception:
    discard

func matchesOriginal*(entry: SurveyEntry; dir, path: string): bool =
  ## Whether the canonical `path` is a recorded location of the original.
  path.len > 0 and (path == entry.original.absolute or
    (entry.original.path.len > 0 and path == dir.partOf(entry.original.path)))

func localProjectPath*(path: string): string =
  ## Use the host's separators in a temporary path for a project lookup. Preserves case.
  when defined(windows): path.replace('/', '\\')
  else: path.replace('\\', '/')

func originalPaths*(p: ProjectPath; dir: string): seq[string] =
  ## Recorded locations of `p` for import and export protection. Its path relative to the project
  ## folder `dir`, resolved there, and where it was last found. Not a file of
  ## the same name beside the project (`candidates` keeps that guess for opening).
  result = @[]
  if p.path.len > 0: result.add(normalizedPath(dir / p.path.localProjectPath))
  if p.absolute.len > 0 and p.absolute notin result: result.add p.absolute

func candidates*(p: ProjectPath; dir: string): seq[string] =
  ## The lookup order starts with `p` relative to `dir` using either separator, then its
  ## last found path, then a path of the same name beside the project folder.
  result = p.originalPaths(dir)
  let name = (if p.absolute.len > 0: p.absolute else: p.path).lastPart
  if name.len > 0:
    let beside = normalizedPath(dir.parentDir / name)
    if beside notin result: result.add beside

func displayName*(p: ProjectPath): string =
  ## What a folder or file is called: its last part in the stored case.
  (if p.absolute.len > 0: p.absolute else: p.path).lastPart

func locateFolder*(doc: ProjectDoc; was: string): int =
  ## The first data folder in document order whose absolute path, relative path or
  ## name matches `was` by `sameFolder`. Returns -1 if no row matches.
  result = -1
  for i, d in doc.data:
    if was.sameFolder(d.absolute) or was.sameFolder(d.path) or was.sameFolder(d.displayName):
      return i

type ProtectedFiles* = object ## Files and legacy survey folder an export must leave alone.
  paths: seq[string]
  copies: string

proc protect*(files: var ProtectedFiles; path: string) {.inline.} =
  ## Include a file by its normalized path.
  files.paths.add normalizedPath(path)

func contains*(files: ProtectedFiles; path: string): bool {.inline.} =
  ## Whether the normalized destination names a protected file or lies in the old copy folder.
  path in files.paths or path.isInside(files.copies)

func ownFiles*(dir: string; doc: ProjectDoc): ProtectedFiles =
  ## The files the project in `dir` holds and those its survey came from, each normalised:
  ## the project document and the windows' arrangement, the folder's copy of the records
  ## database, the legacy `survey.bin` and `survey/files/` tree, each listed original
  ## (relative to the project and where it was last found), and the originals of an
  ## interrupted import in the same way. A shot log is not copied into the project.
  ## A file of the same name beside the project is not one of them. None for no project
  ## (`dir` ""). An export the user names a file for never writes over one of them.
  ## Touches no disk.
  result = ProtectedFiles()
  if dir.len > 0:
    result.copies = normalizedPath(dir / SurveyFolder / "files")
    result.paths = @[documentOf(dir), dir / ProjectLayoutName, dir / FolderCopyName,
      partOf(dir, SurveyStoreName)]
    for s in doc.listedFiles: result.paths.add s.original.originalPaths(dir)
    for f in doc.importing: result.paths.add f.original.originalPaths(dir)
    for path in result.paths.mitems: path = normalizedPath(path)

func moved*(p: ProjectPath; fromDir, toDir: string): ProjectPath =
  ## `p` re-pointed when the folder `fromDir` it was under is now `toDir`
  ## (a drive mounted elsewhere). Its absolute suffix can use either separator.
  result = p
  if p.absolute.isInside(fromDir):
    let prefix = fromDir.strip(leading = false, chars = {'/', '\\'})
    let suffix = p.absolute.substr(prefix.len).strip(trailing = false, chars = {'/', '\\'})
    result.absolute = normalizedPath(toDir / suffix.localProjectPath)

proc relocateDataFolder*(doc: var ProjectDoc; found: seq[PlaceLook]; at: int;
    dir, path: string): int =
  ## Re-points row `at` to `path` in the project at `dir`. Returns the number of
  ## additional missing rows re-pointed from its stored parent to its new parent.
  ## The stored parent is read using both separators and keeps its share or drive prefix.
  ## A root-level POSIX path supplies no parent for this lookup.
  result = 0
  let oldParent = doc.data[at].absolute.parentPart
  let newParent = path.parentDir
  for i, folder in doc.data.mpairs:
    if i != at and (i >= found.len or found[i].state != psFound) and
        folder.absolute.isInside(oldParent):
      folder = placeOf(dir, folder.moved(oldParent, newParent).absolute)
      inc result
  doc.data[at] = placeOf(dir, path)

func projectNameProblem*(name: string): string =
  ## Why `name` cannot name a project folder ("" when it can).
  let n = name.strip
  if n.len == 0: "it is empty"
  elif n.len > 120: "it is longer than 120 characters"
  elif n in [".", ".."]: "it is not a name"
  else:
    var bad = ""
    for c in n:
      if c in {'/', '\\', ':', '*', '?', '"', '<', '>', '|'} or ord(c) < 32:
        bad = "it holds " & (if ord(c) < 32: "a control character" else: "'" & c & "'")
        break
    bad

func untitled*(dir: string): string =
  ## A project's name when its document gives none: its folder's original spelling.
  dir.lastPart
