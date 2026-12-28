## The state's types refuse a walk of their fields: `fields` and `fieldPairs` on one stop
## the build with a sentence. A walk reads every private field with no access line, so the
## state's parts are read through their named reads. `core/state` passes this module on.
##
## The set is the list below: `AppState` and each type declared in `appstate.nim` or under
## `app/` that `AppState` holds in a field, directly or behind a reference, including a
## generic object (`Overlay[T]`, one mark for every instantiation). A tuple is not in it:
## its fields are public. A type held in a list or a table, a type of another core module
## and a type a step further down are not in it.

import appstate
import app/[browsedrop, cmpgathers, comparestate, crsstate, dbfind, defaultproject,
  gatheredits,
  gathersources,
  jobcountpoll, jobcountsstate, lasttraces, layoutreads, leaveask, listsync, mapcounts, mapfold,
  messagefile,
  namedfiles, newprojectattempt,
  pickstate, plotbook, projectdbs, recordspage, refindexask, relaunch, reportruns,
  shotimport, shottable, surveydoor, surveydraft, surveypreview, surveystate]

const WalkRefused = "the state's private parts are read through named reads, " &
  "not walked with fields or fieldPairs"

template refuseWalk(T: typedesc) =
  ## Marks the four walks of a `T` as errors. The result types only complete the signatures.
  iterator fields*(x: T): int {.error: WalkRefused.} =
    ## Refused: a walk of a state type's fields stops the build.
    discard
  iterator fields*(x, y: T): (int, int) {.error: WalkRefused.} =
    ## Refused: a walk of two values of a state type stops the build.
    discard
  iterator fieldPairs*(x: T): (string, int) {.error: WalkRefused.} =
    ## Refused: a walk of a state type's fields with their names stops the build.
    discard
  iterator fieldPairs*(x, y: T): (string, int, int) {.error: WalkRefused.} =
    ## Refused: a walk of two values of a state type with the names stops the build.
    discard

template refuseDeref(T: typedesc[ref]) =
  ## Marks a part kept behind a reference. It is walked as `x[]`, so the mark goes on the
  ## object type the reference points to, which has no name of its own.
  refuseWalk(typeof(default(T)[]))

refuseWalk(AppState)
refuseWalk(ProjectState)
refuseWalk(VendorState)
refuseWalk(MemoryList)
refuseWalk(Asked)
refuseWalk(LiveKey)
refuseWalk(MessageFile)
refuseWalk(DerivedReceivers)
refuseWalk(BreakFilterFind)
refuseWalk(BrowseDrop)
refuseWalk(NamedFiles)
refuseWalk(NewProjectAttempt)
refuseWalk(CompareState)
refuseWalk(LastTraces)
refuseWalk(PlotBookState)
refuseWalk(CmpGathers)
refuseWalk(CrsState)
refuseWalk(DbFind)
refuseWalk(SurveyDoor)
refuseWalk(SurveyDraft)
refuseWalk(SurveyPreviewState)
refuseWalk(GatherEdits)
refuseWalk(GatherSources)
refuseWalk(JobCountPoll)
refuseWalk(JobCountsState)
refuseWalk(LeaveAsk)
refuseWalk(ListSync)
refuseWalk(PickState)
refuseWalk(ProjectDbs)
refuseWalk(ProjectGap)
refuseWalk(RecordsPage)
refuseWalk(RefIndexAsk)
refuseWalk(Relaunch)
refuseWalk(ReportRuns)
refuseWalk(ShotImport)
refuseWalk(ShotTable)
refuseWalk(SurveyState)
refuseWalk(LayoutReads)
refuseWalk(Overlay)
refuseDeref(CorrelateHold)
refuseDeref(MapCounts)
refuseDeref(MapFold)
