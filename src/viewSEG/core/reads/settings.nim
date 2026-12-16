## Log paths, layouts, the window book, themes and save status, read from the
## application state, and whether a command keeps or stores what is saved.
## What an agent below keep is told is read here too, as is which survey layer
## holds O records, which copy the program made, and the made-survey folder.
## Whether a vibrator QC profile is in effect, and which profile that is, is
## read here too. The routines that write those stay in `core/state`.

import std/importutils
import std/[math, monotimes, os, sequtils, strutils, times]
import ../[agentlevels, command, filesystem, inbox, jobs, layouts, leapfile, persist,
  project, windowbook]
import ../app/[layoutreads, messagefile, shottable]
import ../appstate
import ../app/surveystate
import ../survey

import ../ofile
import ../join
import ../app/joinreports
import ../vibprofile
privateAccess(AppState)
privateAccess(Overlay)
privateAccess(ProjectState)
privateAccess(SaveTrack)
privateAccess(AutoOPlan)

func messagesFile*(state: AppState): lent string {.inline.} =
  ## This run's messages file, as asked for; "" when none is written (yet).
  state.messageFile.path

proc startedAt*(state: AppState): string =
  ## The program's ISO-8601 UTC start time with nine fractional digits.
  ## Returns "" when the run keeps no messages file.
  state.messageFile.started

func logFile*(state: AppState): lent string {.inline.} =
  ## This run's session log; "" when the log is not written to a file.
  state.logFile

proc settingsFile*(state: AppState): string =
  ## Where the settings are saved; "" when they are not.
  if state.configDir.len == 0 or not state.keepsSettings: ""
  else: state.configDir / SettingsFileName

proc leapFilePath*(state: AppState): string =
  ## Where the leap-second table is saved; "" when settings are not kept.
  if state.configDir.len == 0 or not state.keepsSettings: ""
  else: leapPath(state.configDir)

func themeNames*(state: AppState): lent seq[string] {.inline.} =
  ## The themes `offerThemes` gave; none when no frontend said.
  state.themeNames

func layouts*(state: AppState): lent seq[SavedLayout] {.inline.} =
  ## The layouts that can be loaded: the user's, then the presets.
  state.layoutList

func loadedLayout*(state: AppState): lent Layout {.inline.} =
  ## The layout loaded last (`ckLoadLayout`, `ckImportLayout`): the
  ## frontend arranges its windows so when `layoutLoads` goes up.
  state.loaded

func layoutLoads*(state: AppState): int {.inline.} =
  ## Bumped each time a layout is loaded.
  state.loads

func layoutPending*(state: AppState; shown: int): bool {.inline.} =
  ## Whether a layout is still being read or has arrived since the frontend
  ## applied revision `shown` of `layoutLoads`.
  state.layoutReads.pending or state.loads != shown

func windows*(state: AppState): WindowBook {.inline.} =
  ## The window book in effect: the windows' job settings.
  state.windows

func keptWindows*(state: AppState): WindowBook {.inline.} =
  ## The window book a save writes.
  state.keptWindows

func windowsRevision*(state: AppState): int {.inline.} =
  ## Bumped when the window book in effect changes.
  state.windowsRev

proc mapFileToken*(dir, path: string): string =
  ## The project-relative path a map layer is named by in the window book, when `path`
  ## is inside the project folder `dir`; `ShotTablePath` for the shot table's layer. ""
  ## when there is no project, or the file is outside it: that layer's size and tick
  ## last the session only.
  if dir.len == 0 or path.len == 0: return
  if path == ShotTablePath: return path
  if not isInside(path, dir): return
  let rel = placeOf(dir, path).path
  if rel.isMapToken: result = rel

func arrangement*(state: AppState): lent string {.inline.} =
  ## How the windows are arranged, as the frontend last said (`ckLayout`).
  state.arrangement

func settingsRevision*(state: AppState): int {.inline.} =
  ## Bumped on every change of the settings.
  state.settingsRev

func itemThreads*(state: AppState): int =
  ## Files one folder report reads at once now (`Settings.itemThreads`, or the automatic number).
  state.jobs.itemThreads

func held*(t: SaveTrack; rev: int; now: MonoTime): bool =
  ## Whether the save of revision `rev` waits for its retry time: that very revision failed
  ## lately. A newer revision is not held.
  t.failed and t.failedRev == rev and now < t.retryAt

func needsSave*(state: AppState; doc: SavedDoc): bool =
  ## Whether `doc` holds a change that is not yet known to be written: not handed to the
  ## disk thread, or handed and not reported, or reported failed (it is tried again).
  case doc
  of sdSettings: state.savedRev != state.keptRev or state.saves[doc].inFlight
  of sdLayout: state.layoutSaved != state.layoutRev or state.saves[doc].inFlight
  of sdProject:
    state.project.docRev != state.project.savedRev or state.saves[doc].inFlight
  of sdNone: false

func saveSerial*(state: AppState; doc: SavedDoc): int {.inline.} =
  ## Which handing of `doc` to the disk thread was the last (its outcome carries it).
  state.saves[doc].serial

func savePending*(state: AppState; doc: SavedDoc): bool {.inline.} =
  ## Whether a save of `doc` was handed to the disk thread and its outcome has not come in.
  state.saves[doc].inFlight

func needsKeepWords*(level: AgentLevel): string =
  ## What an agent below keep is told: the command needs keep, the level this run is at,
  ## and where the user raises it. `core/state` refuses commands with it.
  "It needs keep; this run is at " & agentLevelWord(level) &
    ". The user raises it in Settings > Agent"

func keeps*(origin: CommandOrigin): bool {.inline.} =
  ## Whether a command from `origin` normally changes what is saved for the
  ## next run (settings, recent files and folders, window arrangement): a
  ## window's changes do; an agent's are for the session. Keep-level map
  ## filters, report and noise options are applied as window changes and are saved.
  ## Trace edits, file auxiliary marks and Treat as go by the agent's level (`stores`).
  origin == coWindow

func stores*(origin: CommandOrigin; need: KeepNeed; level: AgentLevel): bool {.inline.} =
  ## Whether a command from `origin` writes what a save keeps, at `level`.
  ## A window always does. An agent does only when `admitsKept` says so, so a
  ## change never is, and a keep is only from keep up. The level does not
  ## constrain the window. `core/state` and `core/flows/base` call it.
  origin == coWindow or admitsKept(level, need)

func isMadePath*(state: AppState; path: string): bool

proc planO*(state: AppState; j: Joining): AutoOPlan


const
  MadeFolder = "made" ## in the project's survey folder: the O files the program makes
  MadeCopy = SurveyFolder & "/" & MadeFolder & "/"


func madeIn*(dir: string): string {.inline.} =
  ## The project's made-survey folder under `dir`.
  dir.partOf(SurveyFolder) / MadeFolder


func holdsO*(l: SurveyLayer): bool {.inline.} =
  ## Whether survey layer `l` holds O records (receiver-domain relations).
  l.origin == loSurveyFile and l.relationRuns > l.xRuns


func isMadeCopy*(c: SurveyCopy): bool {.inline.}


func keepsX*(p: ProjectState; path: string): bool


func isMadeCopy*(c: SurveyCopy): bool {.inline.} =
  ## Whether the survey copy `c` is an O file the program made: it was copied from the
  ## project's own `survey/made` folder (an older project without such a mark names the
  ## same place).
  c.original.path.startsWith(MadeCopy)


func keepsX*(p: ProjectState; path: string): bool =
  ## Whether the project's survey (its document) has the file `path` (an original or a copy)
  ## among the files the user chose.
  for c in p.doc.survey:
    if not c.isMadeCopy and c.copy notin p.unused and
        (p.dir.partOf(c.copy) == path or c.original.absolute == path):
      return true


func isMadeO*(state: AppState; l: SurveyLayer): bool =
  ## Whether survey layer `l` is the O file the program made for the project: never one the
  ## user chose.
  if not l.holdsO or state.project.dir.len == 0: return false
  if l.path.startsWith(state.project.dir.madeIn & DirSep): return true
  for c in state.project.doc.survey:
    if c.isMadeCopy and state.project.dir.partOf(c.copy) == l.path: return true


func isMadePath*(state: AppState; path: string): bool =
  ## Whether the survey file `path` is the O file the program made for the project's X file.
  let i = state.survey.layers.findFile(path)
  i >= 0 and state.isMadeO(state.survey.layers.layers[i])


func xIdentity*(state: AppState; l: SurveyLayer): string =
  ## The X file of layer `l` as it was read: its path, size and modification time; for a
  ## project's copy, its original's as the copy was made.
  var (path, size, modified) = (l.path, l.size, l.modified)
  for c in state.project.doc.survey:
    if state.project.dir.len > 0 and state.project.dir.partOf(c.copy) == l.path:
      (path, size, modified) = (c.original.absolute, c.size, c.modified)
  path & '\t' & $size & '\t' & $modified.toUnix & '.' & $modified.nanosecond


proc planO*(state: AppState; j: Joining): AutoOPlan =
  ## The O file the import `j`, ending, is to make: it brought X records and none of the
  ## files chosen holds O records (an O file the program made is never one the user chose; no
  ## source here when it did not). With a project the user has open and may write to it is
  ## made into the project's folder, replacing the survey's O file; else none is made
  ## (`why` says why).
  if j.auto or j.carried or j.outcome notin {joJoined, joNothing, joMapOnly} or
      state.autoJob != NoJob: return
  var chosenO = false
  for f in j.files:
    let i = if f.kind == jkSps: state.survey.layers.findFile(f.path) else: -1
    if i >= 0:
      template l: untyped = state.survey.layers.layers[i]
      if l.holdsO:
        if not state.isMadeO(l): chosenO = true
      elif l.xRuns > 0:
        result.sources.add f.path
        result.names.add f.path.extractFilename
        result.geometries.add l.relations
        result.identity.add state.xIdentity(l) & '\n'
  if chosenO or result.sources.len == 0:
    reset(result)
    return
  let first = result.sources[0].extractFilename
  var name = result.sources[0].splitFile.name & OFileExt
  if name == first: name = result.sources[0].splitFile.name & ".o" & OFileExt
  let p = state.project
  if p.dir.len > 0 and keeps(j.by):
    result.staging = p.dir.madeIn / name
    result.projectDir = p.dir
  else:
    result.why = if p.dir.len == 0: "no project is open"
      else: "an agent's import writes no file"
  for i in 0 ..< state.survey.layers.layers.len:
    template l: untyped = state.survey.layers.layers[i]
    if l.holdsO and result.previous.len == 0 and not j.files.anyIt(it.path == l.path):
      result.previous = l.name

func hasVibProfileInEffect*(state: AppState): bool =
  ## Whether a vibrator QC profile is in effect: a session overlay, or the document's.
  state.vibProfileOverlay.on or (state.inProject and state.project.doc.hasVibProfile)

func vibProfileInEffect*(state: AppState): VibQcProfile =
  ## The vibrator QC profile in effect. A copy.
  if state.vibProfileOverlay.on: state.vibProfileOverlay.value
  elif state.inProject: state.project.doc.vibProfile
  else: VibQcProfile()
