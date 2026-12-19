## Log paths, layouts, the window book, themes and save status, read from the
## application state, and whether a command keeps or stores what is saved.
## What an agent below keep is told is read here too, as is which survey layer
## holds O records and which O layer the program generated.
## The live, kept and default settings, the sensors, the output catalogs and the
## vibrator QC profile and weights in effect are read here too.

import std/importutils
import std/[math, monotimes, os, strutils]
import ../[agentlevels, command, filesystem, inbox, jobs, layouts, leapfile, persist,
  project, windowbook]
import ../app/[layoutreads, messagefile, shottable]
import ../appstate
from ../outputbinary import OutputBinary
from ../outputnames import OutputPattern
from ../outputtext import OutputText
from ../sensors import SensorTable
from ../settings import Settings
import ../app/surveystate
import ../survey

import ../vibprofile
privateAccess(AppState)
privateAccess(Overlay)
privateAccess(CatalogHold)
privateAccess(ProjectState)
privateAccess(SaveTrack)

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
  ## The layout for the frontend to arrange when `layoutLoads` goes up.
  ## `ckLoadLayout` and `ckImportLayout` supply the arrangement only.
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

const
  MadeFolder = "made" ## path component identifying generated O entries


func madeIn(dir: string): string {.inline.} =
  ## The directory prefix of generated O paths under `dir`.
  dir.partOf(SurveyFolder) / MadeFolder


func holdsO*(l: SurveyLayer): bool {.inline.} =
  ## Whether survey layer `l` holds O records (receiver-domain relations).
  l.origin == loSurveyFile and l.relationRuns > l.xRuns


func isMadeO*(state: AppState; l: SurveyLayer): bool =
  ## Whether survey layer `l` is the generated O layer of the project: never one the
  ## user chose.
  if not l.holdsO or state.project.dir.len == 0: return false
  result = l.path.startsWith(state.project.dir.madeIn & DirSep)


func isMadePath*(state: AppState; path: string): bool =
  ## Whether `path` identifies the O layer generated for the project's X file.
  let i = state.survey.layers.findFile(path)
  i >= 0 and state.isMadeO(state.survey.layers.layers[i])


func hasVibProfileInEffect*(state: AppState): bool =
  ## Whether a vibrator QC profile is in effect: a session overlay, or the document's.
  state.vibProfileOverlay.on or (state.inProject and state.project.doc.hasVibProfile)

func vibProfileInEffect*(state: AppState): VibQcProfile =
  ## The vibrator QC profile in effect. A copy.
  if state.vibProfileOverlay.on: state.vibProfileOverlay.value
  elif state.inProject: state.project.doc.vibProfile
  else: VibQcProfile()

func settings*(state: AppState): lent Settings {.inline.} =
  ## The settings in effect (`core/settings`): the user's, with what agents
  ## changed this session.
  state.settings

func sensors*(state: AppState): SensorTable =
  ## The sensors in effect: the session overlay when one is set, else the document.
  if state.sensorOverlay.on: state.sensorOverlay.value
  else: state.project.doc.sensors

func outputPatternsInEffect*(state: AppState): seq[OutputPattern] =
  ## The name patterns in effect. A copy: a conditional `lent` would borrow a temporary.
  if state.patternOverlay.on: state.patternOverlay.value.items
  else: state.project.doc.outputPatterns

func outputPatternInEffect*(state: AppState): string =
  ## The name pattern chosen, in effect.
  if state.patternOverlay.on: state.patternOverlay.value.chosen
  else: state.project.doc.outputPattern

func outputTextsInEffect*(state: AppState): seq[OutputText] =
  ## The text header templates in effect. A copy.
  if state.textOverlay.on: state.textOverlay.value.items
  else: state.project.doc.outputTexts

func outputTextInEffect*(state: AppState): string =
  ## The text header template chosen, in effect.
  if state.textOverlay.on: state.textOverlay.value.chosen
  else: state.project.doc.outputText

func outputBinariesInEffect*(state: AppState): seq[OutputBinary] =
  ## The binary header sets in effect. A copy.
  if state.binaryOverlay.on: state.binaryOverlay.value.items
  else: state.project.doc.outputBinaries

func outputBinaryInEffect*(state: AppState): string =
  ## The binary header set chosen, in effect.
  if state.binaryOverlay.on: state.binaryOverlay.value.chosen
  else: state.project.doc.outputBinary

func vibWeightsInEffect*(state: AppState): VibJobWeights =
  ## The vibrator weights in effect. A copy.
  if state.vibWeightsOverlay.on: state.vibWeightsOverlay.value
  elif state.inProject: state.project.doc.vibJobWeights
  else: VibJobWeights()

func keptSettings*(state: AppState): lent Settings {.inline.} =
  ## Saved window edits and keep-level map filters, report options and noise options.
  state.kept

func defaultSettings*(state: AppState): lent Settings {.inline.} =
  ## What a reset of the settings goes back to.
  state.defaults
