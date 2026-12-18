## The decisions `apply` and Close project take from `core/app/lifecycle`, every
## case: what becomes of a command while a project opens (`commandDisposition`)
## and what Close project does (`closeDisposition`, `leaves`).
## Each was seen to fail first, one condition removed at a time: the open project
## (`inProject or`), the open under way (`not opening or`), the cancel and remove
## exemption, the agent refusal, the trace-rule refusal; the missing project, the
## default project, the survey wait, the new start; `ccDefer` dropped from `leaves`.

import std/assertions
import viewSEG/core/command
import viewSEG/core/app/lifecycle

proc main*() =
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
        (ckCancelJob, coWindow, false, true, cmApply),
        (ckCancelJob, coAgent, false, true, cmApply),
        (ckRemoveJob, coWindow, false, true, cmApply),
        (ckRemoveJob, coAgent, false, true, cmApply)]:
      doAssert commandDisposition(kind, origin, inProject, opening) == want,
        $kind & " from " & $origin & ", open " & $inProject & ", opening " & $opening

  block every_command_kind:
    # With a project open, or none being opened, everything is carried out; while
    # one opens, only a cancel or remove is, an agent's is refused, and of a
    # window's only a single trace-rule edit is refused, the rest waits.
    for kind in CommandKind:
      for origin in CommandOrigin:
        let opening =
          if kind in {ckCancelJob, ckRemoveJob}: cmApply
          elif origin == coAgent or kind == ckTraceRule: cmRefuse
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

when isMainModule: main()
