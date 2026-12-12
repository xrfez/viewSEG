## The state's types refuse a walk of their fields: `fields` and `fieldPairs` on one stop
## the build with a sentence. A walk reads every private field with no access line, so the
## state's parts are read through their named reads. `core/state` passes this module on.

import appstate
import app/[browsedrop, comparestate, crsstate, defaultproject, gatheredits, gathersources,
  jobcountpoll, jobcountsstate, leaveask, listsync, messagefile, projectdbs, recordspage,
  refindexask, relaunch, reportruns, shotimport, shottable, surveystate]

const WalkRefused = "the state's private parts are read through named reads, " &
  "not walked with fields or fieldPairs"

template refuseWalk(T: typedesc) =
  iterator fields*(x: T): int {.error: WalkRefused.} = discard
  iterator fields*(x, y: T): (int, int) {.error: WalkRefused.} = discard
  iterator fieldPairs*(x: T): (string, int) {.error: WalkRefused.} = discard
  iterator fieldPairs*(x, y: T): (string, int, int) {.error: WalkRefused.} = discard

refuseWalk(AppState)
refuseWalk(ProjectState)
refuseWalk(VendorState)
refuseWalk(MemoryList)
refuseWalk(Asked)
refuseWalk(AutoOPlan)
refuseWalk(LiveKey)
refuseWalk(MessageFile)
refuseWalk(DerivedReceivers)
refuseWalk(BreakFilterFind)
refuseWalk(BrowseDrop)
refuseWalk(CompareState)
refuseWalk(CrsState)
refuseWalk(GatherEdits)
refuseWalk(GatherSources)
refuseWalk(JobCountPoll)
refuseWalk(JobCountsState)
refuseWalk(LeaveAsk)
refuseWalk(ListSync)
refuseWalk(ProjectDbs)
refuseWalk(ProjectGap)
refuseWalk(RecordsPage)
refuseWalk(RefIndexAsk)
refuseWalk(Relaunch)
refuseWalk(ReportRuns)
refuseWalk(ShotImport)
refuseWalk(ShotTable)
refuseWalk(SurveyState)
