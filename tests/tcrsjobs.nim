## The chooser's grid requests count and create on a job, with the original failure
## reasons and a folder to open as soon as creation succeeds.
## Seen to fail with the failure reasons discarded, the creation reply delayed until
## after counting, or polling left pending after a cancellation.
## Rendering unreported counts as zero after a stop showed "none" on both rows.

import std/[options, os, strutils]
import viewSEG/core/[crsjobs, gridfolders, inbox, jobs, threads]
import viewSEG/core/app/gridfolderstate
import viewSEG/view/gridwords
import utils/[faultyfs, fixtures, waiting]

template take(s: var GridFolderState; jobs: Jobs): bool =
  waitUntil((discard s.pollGrids(jobs); not s.counting))

proc main*() =
  ## Checks the chooser's grid counts, creation replies and cancellation.
  withFixtures fx:
    let project = fx.dir / "project" / "grids"
    let settings = fx.dir / "settings" / "grids"
    let bundled = fx.dir / "bundled" / "grids"
    let folders = @[project, settings, bundled, ""]
    createDir(settings)
    createDir(bundled)
    writeFile(settings / "a.tiff", "x")
    writeFile(settings / "b.GSB", "x")
    markUiThread()
    faultyfs.install()
    let jobs = initJobs()
    defer:
      releaseAll()
      discard jobs.stop()
      setFsHook(nil)
      setIoHook(nil)
      markWorkerThread()

    var s: GridFolderState
    doAssert s.pollGrids(jobs) == ("", ""), "an idle chooser has no folder to open"
    fault(bundled, fkFail, {foList})
    s.requestGrids(jobs, folders)
    doAssert s.take(jobs), "the counts did not arrive"
    let readFailure = newOSError(OSErrorCode(5)).msg.splitLines[0]
    doAssert s.counts == @[GridFileCount(), GridFileCount(files: 2),
      GridFileCount(problem: readFailure), GridFileCount()], "keep each count or read failure"
    doAssert calls(foStat) == 3, "skip the empty path"
    doAssert calls(foWrite) == 0 and s.problem == "", "counting must not request folder creation"

    fault(project, fkFail, {foWrite})
    s.requestGrids(jobs, folders, create = project)
    var opened = ""
    var refusal = ""
    doAssert waitUntil((
      let reply = s.pollGrids(jobs)
      opened.add reply.opened
      refusal.add reply.refusal
      not s.counting))
    doAssert refusal == readFailure, "deliver the mkdir refusal once with its original reason"
    doAssert s.problem == readFailure, "show the refused mkdir reason"
    doAssert opened == "", "a refused mkdir must not open a folder"
    doAssert s.counts[1].files == 2, "a refused mkdir still refreshes the counts"

    release(project)
    fault(settings, fkHang, {foList})
    s.requestGrids(jobs, folders, create = project)
    doAssert waitUntil(hung() == 1), "the creation job did not reach the blocked count"
    opened.add s.pollGrids(jobs).opened
    doAssert opened == project and s.counting and not s.creating,
      "creation must report before a blocked count"
    doAssert dirExists(project), "the job created the project grids folder"
    doAssert s.pollGrids(jobs) == ("", ""), "notify the chooser only once"
    release(settings)
    doAssert s.take(jobs)
    doAssert s.problem == "" and s.counts[0] == GridFileCount(), "refresh after creating"

    fault(project, fkHang, {foStat})
    s.requestGrids(jobs, @[project])
    doAssert waitUntil(hung() == 1), "the first count did not start"
    let firstCount = jobs.active[0].id
    s.requestGrids(jobs, @[settings])
    doAssert jobs.info(firstCount).get.cancelRequested, "stop a replaced count"
    jobs.tend(fs.now() + CancelGrace)
    doAssert s.take(jobs) and s.counts == @[GridFileCount(files: 2)],
      "a new request can finish while the old folder is stalled"
    release(project)
    doAssert waitUntil(hung() == 0 and jobs.holdsLeft() == 0)
    doAssert s.pollGrids(jobs) == ("", "") and s.counts[0].files == 2, "ignore the old request"

    s.requestGrids(jobs, @[project], create = project)
    doAssert waitUntil(jobs.active.len == 0), "the old request did not finish"
    fault(settings, fkHang, {foList})
    s.requestGrids(jobs, @[settings])
    doAssert waitUntil(hung() == 1), "the new count did not start"
    doAssert s.pollGrids(jobs) == ("", "") and s.counting, "drop unread replies to the old request"
    release(settings)
    doAssert s.take(jobs)

    fault(project, fkHang, {foWrite})
    s.requestGrids(jobs, @[project], create = project)
    doAssert waitUntil(hung() == 1), "mkdir did not start"
    let creating = jobs.active[0].id
    doAssert jobs.cancel(creating)
    release(project)
    doAssert waitUntil(jobs.info(creating).get.state notin {jsRunning, jsQueued})
    opened.add s.pollGrids(jobs).opened
    doAssert opened == project, "cancelled creation must not open the folder"
    doAssert not s.counting and not s.creating and s.problem == "The grid folder job was stopped.",
      "cancelled work leaves a reason and clears pending status"

    fault(settings, fkHang, {foList})
    s.requestGrids(jobs, @[settings, bundled])
    doAssert waitUntil(hung() == 1), "counting did not reach the first folder"
    let laterStats = calls(foStat, bundled)
    doAssert jobs.cancel(jobs.active[0].id)
    release(settings)
    doAssert s.take(jobs)
    doAssert calls(foStat, bundled) == laterStats, "cancelled counting skips later folders"
    doAssert s.problem == "The grid folder job was stopped." and s.counts.len == 0
    let rows = gridRowsFor([settings, bundled], inProject = false, settingsFolder = settings,
      counts = s.counts)
    let stopped = rows.gridLineWords(s.counting)
    doAssert stopped == "Grid folders: <settings>/grids, " & bundled & ".",
      "stopped grid rows show their names without counts: " & stopped

    let beforeWork = fx.dir / "before-work"
    fault(beforeWork, fkHang, {foStat})
    var replies = initInbox()
    let work = gridFoldersWork(@[project], project, replies.poster)
    let waitingJob = jobs.submit(JobSpec(title: "Count grids after a wait"),
      proc (ctx: JobContext) =
      discard fs.dirExists(beforeWork)
      work(ctx))
    doAssert waitUntil(hung() == 1), "the job did not stop before its grid work"
    let writes = calls(foWrite, project)
    doAssert jobs.cancel(waitingJob)
    release(beforeWork)
    doAssert waitUntil(jobs.info(waitingJob).get.state == jsCancelled)
    doAssert calls(foWrite, project) == writes, "work cancelled before it starts skips mkdir"

    when not defined(windows):
      let replaced = fx.dir / "replaced"
      createDir(replaced)
      fault(replaced, fkHang, {foList})
      s.requestGrids(jobs, @[replaced])
      doAssert waitUntil(hung() == 1), "the folder was not inspected before listing"
      removeDir(replaced)
      writeFile(replaced, "x")
      release(replaced)
      doAssert s.take(jobs)
      doAssert s.counts[0].problem.len > 0, "report a directory-listing error after stat succeeds"
    doAssert uiCalls().len == 0, "called on the UI thread: " & $uiCalls()
  echo "tcrsjobs: ok"

when isMainModule:
  main()
