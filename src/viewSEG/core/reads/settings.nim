## Log paths, layouts, the window book, themes and save status, read from the
## application state. The routines that write those stay in `core/state`.

import std/importutils
import std/[algorithm, hashes, math, monotimes, options, os, sequtils, sets, strutils, tables,
  times]
from std/unicode import runeSubStr, cmpRunesIgnoreCase
import parseSEG
from processSEG/core/types import sameInterval
from processSEG/core/workspace import Workspace, initWorkspace
from processSEG/qc/amplitude import AmplitudeParams
from processSEG/pipeline import Pipeline, items, initPipeline
from ../cutfile import readProblem
from ../processing import changesSamples, ownShownWords, reverseShownWords
from ../editmarks import shiftNote
from ../shotfollow import ShotQuery, ShotMatch
import ../pathlist, ../signatures, ../sweeppairs, ../nif
import ../agentlevels, ../analysis, ../analysisreader, ../breaknorm, ../closer, ../compare,
    ../comparejobs, ../components,
  ../correlatejobs,
  ../coordreport, ../crsdef, ../crsrows,
  ../correlateread, ../cutgather, ../cutgatherjobs, ../diskio,
  ../edits, ../filejobs,
  ../filelist, ../filememory, ../filesystem, ../firstbreakjobs, ../firstbreaks, ../identity,
      ../inbox, ../inspector, ../jobs, ../join, ../joinedsurvey, ../layouts, ../leapfile, ../log,
  ../mapstate, ../memoryjobs, ../panels, ../persist, ../pick, ../project, ../projectjobs,
      ../projectnif, ../qclimits,
    ../receivergather,
    ../outputbinary, ../outputnames, ../outputtext, ../reader,
  ../recordingkind, ../recordqc, ../referencejobs, ../references, ../selection, ../session,
      ../settings, ../shotfollowtarget, ../shotlayout, ../shotlog, ../shotsort,
  ../ofile, ../jobsurvey, ../shotlogjobs, ../shotlogstore, ../shotlogsps, ../shotselect,
      ../shotselectjobs, ../shotspsjobs,
  ../shots, ../spectra,
  ../spectrumreader, ../spread, ../stationindex, ../stationmoves, ../stationzoom, ../survey,
      ../surveycrs, ../surveyjobs, ../threads,
      ../tiles, ../traceids, ../tracerules,
      ../vendorfieldjobs,
  ../traceorder, ../treatas, ../underlays, ../underlaystate, ../underlaywork, ../vendorfieldlist,
      ../vendorjobs,
  ../vendormaps, ../vibjudge, ../vibprofile, ../watch, ../windowbook, ../zoom
import ../records/[jobcountread, jobqueries, schema, storeprotocol, storethread, travelnames]
import ../records/queries except JoinOutcome
from ../writeest import sizeWords
import ../command
import ../app/agentoptions
import ../app/browsedrop
import ../app/comparestate
import ../app/leaveask
import ../app/jobcountsstate
import ../app/reportruns
import ../app/shotcalls
import ../app/shottable
import ../app/defaultproject
import ../app/messagefile
import ../app/crsstate
import ../app/jobcountpoll
import ../app/jobcounttabs
import ../app/mapcounts
import ../app/mapfold
import ../app/[gathersources, gatheredits]
import ../app/[joinreports, listsync, projectdbs, recordspage, surveycount, surveygrids,
  surveywork]
import ../app/refindexask
import ../app/relaunch
import ../app/shotimport
import ../app/surveystate
import ../appstate

privateAccess(AppState)
privateAccess(ProjectState)
privateAccess(VendorState)
privateAccess(Pending)
privateAccess(Reopen)
privateAccess(CorrelateHold)
privateAccess(AutoOPlan)
privateAccess(Asked)
privateAccess(LiveKey)
privateAccess(Remembered)
privateAccess(Bound)
privateAccess(RecWrite)
privateAccess(BreakView)
privateAccess(AroundCache)
privateAccess(BreakFilterFind)
privateAccess(ShotLogWork)
privateAccess(DerivedReceivers)
privateAccess(DerivedEntry)
privateAccess(SaveTrack)
privateAccess(Overlay)
privateAccess(CatalogHold)
privateAccess(KeptStep)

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
