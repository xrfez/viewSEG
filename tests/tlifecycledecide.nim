## The decisions `apply` and the project flow take from `core/app/lifecycle`.
## Each was seen to fail first, one condition removed at a time: the open project
## (`inProject or`), the open under way (`not opening or`), the cancel and remove
## exemption, the agent refusal, the trace-rule and the hand-pick refusal; the missing project, the
## default project, the survey wait, the new start; `ccDefer` dropped from `leaves`.
## For Open, the tables also fail with each request, arrival, outcome, inspection,
## startup, fallback or job-end condition removed in isolation.
## Checking refusal before fallback and treating cancellation as a job failure
## each failed the corresponding Open table.
## The switch table fails without each close, store, replacement or creation choice.

import std/assertions
from viewSEG/core/agentlevels import alKeep, alLook
import viewSEG/core/command
from viewSEG/core/jobs import JobState, jsFailed
import viewSEG/core/app/lifecycle

proc main*() =
  ## Checks the command, Close and Open decision tables and failure outcomes.
  block command_rows:
    for (kind, origin, inProject, opening, want) in [
        (ckBrowse, coWindow, true, true, cmApply),
        (ckBrowse, coAgent, true, true, cmApply),
        (ckBrowse, coWindow, false, false, cmApply),
        (ckBrowse, coAgent, false, false, cmApply),
        (ckBrowse, coWindow, false, true, cmWait),
        (ckBrowse, coAgent, false, true, cmRefuse),
        (ckTraceRule, coWindow, false, true, cmRefuse),
        (ckTraceRule, coWindow, true, true, cmApply),
        (ckHandPick, coWindow, false, true, cmRefuse),
        (ckHandPick, coWindow, true, true, cmApply),
        (ckCancelJob, coWindow, false, true, cmApply),
        (ckCancelJob, coAgent, false, true, cmApply),
        (ckRemoveJob, coWindow, false, true, cmApply),
        (ckRemoveJob, coAgent, false, true, cmApply)]:
      doAssert commandDisposition(kind, origin, inProject, opening) == want,
        $kind & " from " & $origin & ", open " & $inProject & ", opening " & $opening

  block every_command_kind:
    # With a project open, or none being opened, everything is carried out; while
    # one opens, only a cancel or remove is, an agent's is refused, and of a
    # window's only a single trace-rule edit and a hand pick are refused, the rest waits.
    for kind in CommandKind:
      for origin in CommandOrigin:
        let opening =
          if kind in {ckCancelJob, ckRemoveJob}: cmApply
          elif origin == coAgent or kind in {ckTraceRule, ckHandPick}: cmRefuse
          else: cmWait
        for (inProject, isOpening, want) in [(true, true, cmApply), (true, false, cmApply),
            (false, false, cmApply), (false, true, opening)]:
          doAssert commandDisposition(kind, origin, inProject, isOpening) == want,
            $kind & " from " & $origin & ", open " & $inProject & ", opening " & $isOpening

  block close_every_case:
    # inProject, isDefault, surveyBusy, restarts: the first that holds decides.
    for inProject in [false, true]:
      for isDefault in [false, true]:
        for surveyBusy in [false, true]:
          for restarts in [false, true]:
            let want =
              if not inProject: ccNotOpen
              elif isDefault: ccDefault
              elif surveyBusy: ccDefer
              elif restarts: ccRestart
              else: ccHere
            doAssert closeDisposition(inProject, isDefault, surveyBusy, restarts) == want,
              "open " & $inProject & ", default " & $isDefault & ", survey " & $surveyBusy &
              ", restarts " & $restarts

  block close_rows:
    doAssert closeDisposition(false, true, true, true) == ccNotOpen
    doAssert closeDisposition(true, true, true, true) == ccDefault
    doAssert closeDisposition(true, false, true, true) == ccDefer
    doAssert closeDisposition(true, false, false, true) == ccRestart
    doAssert closeDisposition(true, false, false, false) == ccHere

  block only_a_leaving_close_is_asked_about:
    for d in CloseDisposition:
      doAssert d.leaves == (d in {ccDefer, ccRestart, ccHere}), $d
    doAssert not ccNotOpen.leaves and not ccDefault.leaves
    doAssert ccDefer.leaves and ccRestart.leaves and ccHere.leaves

  block switch_every_case:
    # Each row covers both records choices. Only a local leave may adopt the user store.
    for (wasIn, created, restoreUser, keepStore, switchStore) in [
        (false, false, false, swFirstOpen, swFirstOpen),
        (false, true, false, swFirstNew, swFirstNew),
        (true, false, false, swReplaceOpen, swReplaceOpen),
        (true, true, false, swReplaceNew, swReplaceNew),
        (false, false, true, swStay, swStay),
        (false, true, true, swStay, swStay),
        (true, false, true, swLeave, swUserRecords),
        (true, true, true, swLeave, swUserRecords)]:
      for (switchRecords, want) in [(false, keepStore), (true, switchStore)]:
        let got = switchDisposition(wasIn, created, restoreUser, switchRecords)
        doAssert got == want, "wanted " & $want & ", got " & $got

  block open_requests:
    for (origin, level, busy, sameDir, make, inProject, restarts, want) in [
        (coAgent, alLook, true, true, false, true, true, odBusy),
        (coAgent, alLook, false, true, false, true, true, odAlreadyOpen),
        (coAgent, alLook, false, false, false, true, true, odDenied),
        (coAgent, alKeep, false, false, false, true, true, odInspect),
        (coWindow, alLook, false, false, false, true, true, odInspect),
        (coAgent, alLook, false, false, true, true, true, odMakeForRelaunch),
        (coWindow, alKeep, false, true, true, true, false, odOpen),
        (coWindow, alKeep, false, false, false, true, false, odOpen),
        (coWindow, alKeep, false, false, true, false, true, odOpen)]:
      let got = projectOpenRequest(origin, level, busy, sameDir, make, inProject, restarts)
      doAssert got == want, "Open request: wanted " & $want & ", got " & $got

  block open_arrivals:
    for (current, locked, failed, refused, surveyBusy, want) in [
        (false, false, false, false, true, oaIgnore),
        (false, true, false, false, true, oaUnlock),
        (true, true, false, false, true, oaDefer),
        (true, true, true, false, true, oaSettle),
        (true, true, false, true, true, oaSettle),
        (true, true, false, false, false, oaSettle)]:
      let got = openArrival(current, locked, failed, refused, surveyBusy)
      doAssert got == want, "Open arrival: wanted " & $want & ", got " & $got

  block open_outcomes:
    for (failure, refusal, verdict, locked, made, want) in [
        ("failed", "refused", "verdict", true, true, ooFailed),
        ("", "refused", "verdict", true, true, ooRefused),
        ("", "", "verdict", false, true, ooRefuse),
        ("", "", "verdict", true, true, ooUnlockAndRefuse),
        ("", "", "", true, true, ooRelaunch),
        ("", "", "", true, false, ooAdopt)]:
      let got = openOutcome(failure, refusal, verdict, locked, made)
      doAssert got == want, "Open outcome: wanted " & $want & ", got " & $got

  block inspection_replies:
    for (current, problem, want) in [(false, "refused", idIgnore), (false, "", idIgnore),
        (true, "refused", idRefused), (true, "", idReady)]:
      let got = inspectionReply(current, problem)
      doAssert got == want, "Inspection reply: wanted " & $want & ", got " & $got

  block startup_replies:
    for (current, startup, failed, hasDir, want) in [
        (false, true, true, false, soOrdinary),
        (true, false, true, false, soOrdinary),
        (true, true, true, false, soFailed),
        (true, true, false, false, soEmpty),
        (true, true, false, true, soOpened)]:
      let got = startupReply(current, startup, failed, hasDir)
      doAssert got == want, "Startup reply: wanted " & $want & ", got " & $got

  block open_failures:
    for (inProject, hasDefault, tryDefault, refused, want) in [
        (false, true, true, false, fdFallback),
        (false, true, true, true, fdFallback),
        (false, true, false, false, fdKeep),
        (true, true, true, false, fdLog),
        (false, false, true, false, fdLog),
        (true, true, true, true, fdKeep),
        (false, false, false, true, fdKeep)]:
      let got = openFailure(inProject, hasDefault, tryDefault, refused)
      doAssert got == want, "Open failure: wanted " & $want & ", got " & $got

  block open_job_ends:
    for status in JobState:
      doAssert openJobEnd(true, status) == oeDeferred,
        "Open job end: keep the deferred reply after " & $status
      let want = if status == jsFailed: oeFailed else: oeCancelled
      let got = openJobEnd(false, status)
      doAssert got == want, "Open job end " & $status & " wanted " & $want & ", got " & $got

when isMainModule: main()
