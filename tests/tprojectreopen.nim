## A project closed and opened again at once is not found held by the close that has not been
## carried out yet: the lock is let go on a job (a close on a share may wait), so a program that
## opens the project lets a release still waiting go itself. Without that, the second open is
## refused ("another program has it open", its own owner's note).
##
## The first program's lane is held by a job that waits for a gate, so its release of the lock
## is queued and cannot run; a second program (its own jobs) opens the project then.
##
## Seen to fail: with the open not letting a staged release go (`letGo` in `openProjectWork`
## left out), the second program's open is refused.
## With a Windows last folder joined as written, Linux misses the nested folder. With
## the stored spelling ignored when remembering it again, the reopen rewrites that path.
##
## Quick; headless.

import std/[assertions, os]
import viewSEG/core/[jobs, project, projectnif, state]
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond))

var gate: Gate

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc main*() =
  block foreignLastFolder:
    withFixtures fx:
      let job = fx.dir / "Remembered"
      let data = fx.dir / "data"
      let nested = data / "Day1" / "raw"
      let config = fx.dir / "config"
      createDir(nested)
      var st = start(config)
      st.apply(Command(kind: ckNewProject, projectPath: job, dataFolders: @[data]))
      doAssert st.settle(st.inProject)
      st.shutdown()
      var problems: seq[string] = @[]
      var doc = readProject(readFile(documentOf(job)), "Remembered", problems)
      doAssert problems.len == 0, $problems
      doc.lastFolder = r"0|Day1\raw"
      writeFile(documentOf(job), projectDocument(doc))
      st = start(config)
      defer: st.shutdown()
      st.apply(Command(kind: ckOpenProject, projectPath: job))
      doAssert st.settle(st.inProject and st.fileList.folder.len > 0 and not st.fileList.scanning)
      doAssert st.fileList.folder == nested, "reopen missed the remembered nested data folder"
      doAssert st.project.doc.lastFolder == doc.lastFolder,
        "reopen rewrote the remembered folder's spelling"

  withFixtures fx:
    let job = fx.dir / "Job"
    let config = fx.dir / "config"
    let other = fx.dir / "config2"
    createDir(other)
    var first = start(config)
    first.apply Command(kind: ckNewProject, projectPath: job)
    doAssert first.settle(first.inProject)
    discard first.settle(first.jobs.active.len == 0)
    # the lane is busy: the release the close queues cannot run
    gate.close()
    discard first.jobs.submit(JobSpec(title: "Hold the lane", lane: jlInteractive,
      cancellable: false), proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}: gate.waitAt(ctx))
    first.apply Command(kind: ckCloseProject)
    doAssert not first.inProject
    var second = start(other)
    second.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert second.settle(second.inProject), "the project did not open"
    gate.open()
    second.apply Command(kind: ckCloseProject)
    discard second.settle(not second.inProject and second.jobs.active.len == 0)
    discard first.settle(first.jobs.active.len == 0)
    discard second.shutdown()
    discard first.shutdown()
    echo "tprojectreopen: ok"

when isMainModule: main()
