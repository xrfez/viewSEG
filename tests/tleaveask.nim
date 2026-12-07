## Which running work a project change or a quit asks about (`core/app/leaveask`):
## the jobs of ordered writing work, and no job of the program's own reading.
## Each was seen to fail first: `userWrite: true` dropped from `outputBatchSpec`
## (the batch was not named), and the `cancelRequested` test dropped from
## `writingWork` (a cancelled slice was still named).

import std/[assertions, options, strutils]
import viewSEG/core/[command, cutfolderjobs, cutgatherjobs, jobs, jobsurvey, ofile,
  outputbatch, outputjobs, shotlogjobs, shotlogstore, shotspsjobs]
import viewSEG/core/app/leaveask

func info(spec: JobSpec; state = jsRunning; cancelRequested = false): JobInfo =
  JobInfo(spec: spec, state: state, cancelRequested: cancelRequested)

proc main*() =
  block ordered_writing_specs:
    for spec in [outputSpec("a.sgy", "b.sgy"), outputBatchSpec(BatchAsk(destRoot: "out")),
        cutGatherSpec("a.sgy", "b.sgy"), cutFolderSpec("data", write = true),
        spsExportSpec("x.sps"), autoOSpec("line", @[]), saveSpec("log.csv"),
        storeShotLogSpec("log", "records"), surveyClearSpec("records")]:
      doAssert writingWork([info(spec)]) == @[spec.title], spec.title

  block the_programs_own_work:
    for spec in [cutFolderSpec("data", write = false), autoOSpec("line", @[], userWrite = false),
        fillSurveySpec("records"), JobSpec(title: "List the files")]:
      doAssert writingWork([info(spec)]).len == 0, spec.title

  block waiting_counts_over_and_cancelled_do_not:
    let spec = cutGatherSpec("a.sgy", "b.sgy")
    doAssert writingWork([info(spec, jsQueued), info(spec)]) == @[spec.title], "once"
    for state in [jsDone, jsFailed, jsCancelled]:
      doAssert writingWork([info(spec, state)]).len == 0, $state
    doAssert writingWork([info(spec, cancelRequested = true)]).len == 0, "cancelled"

  block the_decision:
    let close = Command(kind: ckCloseProject)
    var ask = LeaveAsk()
    doAssert ask.consider(close, ["Write"]) == lrGo, "no frontend to ask"
    ask.turn(true)
    doAssert ask.consider(close, []) == lrGo and not ask.asking
    doAssert ask.consider(close, ["Write"]) == lrAsk and ask.asking
    doAssert ask.answer(goOn = false).isNone and not ask.asking, "stay"
    discard ask.consider(close, ["Write"])
    let again = ask.answer(goOn = true)
    doAssert again.isSome and again.get.stopsWork and not ask.asking
    doAssert ask.consider(again.get, ["Write"]) == lrGo, "asked once"
    doAssert ask.consider(Command(kind: ckCloseProject, origin: coAgent), ["Write files to out"]) ==
      lrRefuse
    doAssert "Write files to out" in refusalWords(["Write files to out"])

when isMainModule: main()
