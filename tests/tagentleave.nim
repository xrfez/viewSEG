## An agent's project change while work the user ordered is still writing, through
## `runCommand` as agent control gives it: `close project`, `open project` and
## `new project` are refused naming the work, with no question put in the window
## and nothing stopped; `new project`, a write, is refused before the user is asked
## to approve it, and also if an approval given earlier applies it. Once the work
## has been cancelled the change goes on.
##
## Seen to fail: with `holdsLeave` letting an agent's change through, "was not
## refused"; with the write door asking before `leaveRefusal`, "new project was put
## to the user".

import std/[json, options, os, strutils]
import viewSEG/core/[agentask, agentlevels, jobs, outputbatch, state]
import viewSEG/remote/tools
import utils/[fixtures, waiting]

template settled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    var st = initAppState()
    st.rememberFilesIn(config)
    st.keepDefaultProjectIn(config)
    st.openDefaultProject()
    doAssert st.settled(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settled(st.project.dir == job and st.jobs.active.len == 0)
    st.relaunchOnProjectChange(true)
    st.askBeforeLeaving(true)
    st.useLiveAgentLevel(alKeep)
    let id = st.jobs.submit(outputBatchSpec(BatchAsk(destRoot: fx.dir / "out")),
      proc (ctx: JobContext) {.gcsafe.} =
      while true:
        ctx.checkCancelled()
        sleep 1)

    let fe = Frontend()
    proc unchanged(st: var AppState; what: string) =
      discard st.drainInbox()
      doAssert not st.leaveAsking and not st.relaunchWanted and st.projectOpening.len == 0 and
        st.project.dir == job and not st.jobs.info(id).get.cancelRequested,
        what & " changed something"

    for command in [%*{"kind": "close project"},
        %*{"kind": "open project", "projectPath": config / "default"}]:
      var applied = false
      let answer = st.runCommand(fe, $command, applied)
      doAssert parseJson(answer){"isError"}.getBool and "Write files to out" in answer and
        "cancel job" in answer, $command & " was not refused: " & answer
      st.unchanged($command)

    st.useLiveAgentLevel(alWrite)
    var asked = false
    let newAnswer = st.runCommand(fe, $(%*{"kind": "new project",
      "projectPath": fx.dir / "Unmade"}), asked)
    doAssert parseJson(newAnswer){"isError"}.getBool and "Write files to out" in newAnswer and
      "cancel job" in newAnswer and st.openAsks.len == 0,
      "new project was put to the user: " & newAnswer
    st.unchanged("new project asked")
    st.useLiveAgentLevel(alKeep)

    # An approval given before the work started applies it now.
    st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Unmade", origin: coAgent)
    let said = st.log[st.log.len - 1].text
    doAssert "Write files to out" in said and "cancel job" in said,
      "new project was not refused: " & said
    st.unchanged("new project")
    doAssert not dirExists(fx.dir / "Unmade")

    discard st.jobs.cancel(id)
    var applied = false
    let answer = st.runCommand(fe, $(%*{"kind": "close project"}), applied)
    doAssert st.relaunchWanted, "close project after the cancel: " & answer
    discard st.shutdown()

when isMainModule: main()
