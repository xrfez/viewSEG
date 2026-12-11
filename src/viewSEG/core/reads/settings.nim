## Log paths, layouts, the window book, themes and save status, read from the
## application state, and whether a command keeps or stores what is saved.
## What an agent below keep is told is read here too. The routines that write
## those stay in `core/state`.

import std/importutils
import std/[math, monotimes, os]
import ../[agentlevels, command, filesystem, inbox, jobs, layouts, leapfile, persist,
  project, windowbook]
import ../app/[messagefile, shottable]
import ../appstate

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(SaveTrack)

func messagesFile*(state: AppState): lent string {.inline.} =
  ## This run's messages file, as asked for; "" when none is written (yet).
  state.messageFile.path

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
  ## constrain the window. `core/state` and `core/stateplots` call it.
  origin == coWindow or admitsKept(level, need)
