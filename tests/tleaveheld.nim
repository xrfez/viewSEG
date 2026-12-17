## A project change or the quit while the open project's question to its records database
## (does it hold a survey file?) is still out, in the state, headless: the question is held
## out by a request the records thread never answers.
##
## - Close with project changes as new starts asks for the new start in the default project
##   at once; with them off it leaves the project inside the program at once;
## - Open of another project, inside the program, opens it; a leave inside the program
##   drops the question, so survey work in the next project does not wait for it;
## - a Close held for survey work goes on once that work ends, the question still out;
## - the quit does not wait for the answer;
## - new survey work still waits for the question (`surveyBusy`).
##
## Seen to fail, one at a time, with `surveyBusy` in place of `surveyWorkRuns`: in the close
## arm, "Close did not ask for the default"; in `takeOpened`, "Open did not open the other
## project"; where `drainInbox` lets a held Close go, "the held Close did not go on"; in
## `shutdown`, "the quit waited for the question".
## Without `dropHeldAsk` in `leaveProject`, "the left project's question holds survey work"
## (and tleaveflow's import, refused, "the database write did not begin").
## With `askingHeld` also in `surveyWorkRuns`, "the question holds a leave" (and trelaunch's
## "Close did not ask for the default").
## With New finished before the inbox drain, waiting only for idle jobs and the folder
## returned before the project opened. One simulated disk tick failed the zero-tick check.
## With the question answered just after shutdown, "the quit waited for the question".
##
## Quick; headless.

import std/[assertions, importutils, os, strutils]
import viewSEG/core/[appstate, jobs, state]
import viewSEG/core/app/surveystate
import viewSEG/core/records/storeprotocol
from viewSEG/core/flows/files import surveyBusy, surveyWorkRuns
import utils/[fixtures, waiting]

const
  Unanswered = RequestId(1_000_000) ## a question the records thread never answers
  Held = "Closes once survey work ends"

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  ## A run whose settings folder is `config`, in its default project, with project changes
  ## inside the program.
  result = initAppState()
  result.rememberFilesIn(config)
  result.keepDefaultProjectIn(config)
  result.openDefaultProject()
  doAssert result.settled(result.inProject and result.jobs.active.len == 0),
    "the default project was not opened"

proc finish(st: var AppState) =
  ## Answers the question held out, lets the jobs end, then quits.
  privateAccess(AppState)
  discard st.survey.tookHeld(Unanswered)
  discard st.settled(st.jobs.active.len == 0)
  st.shutdown()

proc said(st: AppState; part: string): int =
  ## How many messages of the log hold `part`.
  result = 0
  for e in st.log:
    if part in e.text: inc result

proc opened(st: var AppState; dir: string) =
  ## Opens the project `dir` inside the program and holds its question out.
  privateAccess(AppState)
  st.apply Command(kind: ckOpenProject, projectPath: dir)
  doAssert st.settled(st.project.dir == dir and st.jobs.active.len == 0 and
    not st.surveyBusy), "the project " & dir & " was not opened"
  st.survey.askedHeld(Unanswered)
  doAssert st.surveyBusy, "new survey work does not wait for the question"
  doAssert not st.surveyWorkRuns, "the question holds a leave"

proc main*() =
  ## Checks that an unanswered survey question blocks new survey work but allows leaving.
  privateAccess(AppState)
  withFixtures fx:
    let config = fx.dir / "config"
    let job = canonical(fx.dir / "Job")
    let other = canonical(fx.dir / "Other")
    block makeProjects:
      var st = start(config)
      for dir in [job, other]:
        st.apply Command(kind: ckNewProject, projectPath: dir)
        doAssert st.settled(st.project.dir == dir and st.jobs.active.len == 0 and dirExists(dir)),
          "the project " & dir & " was not made: " & $st.jobs.active.len & " jobs running"
      st.finish()
    block closeAsksForTheDefault:
      var st = start(config)
      st.opened(job)
      st.relaunchOnProjectChange(true)
      st.apply Command(kind: ckCloseProject)
      doAssert st.relaunchWanted, "Close did not ask for the default"
      doAssert st.relaunchProject == "", st.relaunchProject
      doAssert st.said(Held) == 0
      doAssert st.surveyBusy, "the question was dropped: a cancelled new start has no survey"
      st.finish()
    block closeInsideTheProgram:
      var st = start(config)
      st.opened(job)
      st.apply Command(kind: ckCloseProject)
      doAssert st.project.dir != job and st.said(Held) == 0,
        "Close did not leave inside the program"
      doAssert not st.surveyBusy, "the left project's question holds survey work"
      st.finish()
    block openAnother:
      var st = start(config)
      st.opened(job)
      st.apply Command(kind: ckOpenProject, projectPath: other)
      doAssert st.settled(st.project.dir == other) and st.said(Held) == 0,
        "Open did not open the other project"
      st.finish()
    block heldCloseGoesOn:
      var st = start(config)
      st.opened(job)
      st.relaunchOnProjectChange(true)
      let work = JobId(1_000_000) # survey work no job runner knows
      st.survey.surveyDbJobs.add work
      st.apply Command(kind: ckCloseProject)
      doAssert st.said(Held) == 1 and not st.relaunchWanted, "Close was not held"
      st.survey.surveyDbJobs.setLen 0
      doAssert st.settled(st.relaunchWanted), "the held Close did not go on"
      doAssert st.relaunchProject == "", st.relaunchProject
      st.finish()
    block quitLeavesTheQuestion:
      var st = start(config)
      st.opened(job)
      let survey = addr st.survey
      var ticks = 0
      st.shutdown(tick = proc () =
        inc ticks
        if ticks == 50: discard survey[].tookHeld(Unanswered)) # lets a waiting quit end
      doAssert st.survey.askingHeld, "the quit waited for the question"

when isMainModule: main()
