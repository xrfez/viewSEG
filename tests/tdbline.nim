## The Project window's line `Database backup: <date and time>` or `none`
## (`databaseBackupLine`): one line from the disk thread's look at the folder copy.
##
## - no project: no line;
## - a project whose folder holds no copy: `none`, and opening adds no message;
## - after a Backup: the copy's date, without reopening;
## - a project opened over a folder that already holds a copy: its date, no message added;
## - none of these made a file-system call on the window's thread.
##
## Seen to fail first: before the look went through `diskIo`, a project opened with no
## disk thread running stayed at `Database backup: checking` for ever.
## A deliberate `fs.fileExists` after `markUiThread` passed without `install` and failed with it.

import std/[importutils, os, strutils]
import viewSEG/core/state {.all.}
from viewSEG/core/flows/project import askFolderCopy, takeFolderCopy
import viewSEG/core/records/travelnames
import utils/[faultyfs, fixtures, records, waiting]

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc openProject(st: var AppState; job: string) =
  st.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady),
    "the project did not open"

proc dated(line: string): bool =
  ## "Database backup: 2026-12-01 14:07".
  const head = "Database backup: "
  line.startsWith(head) and line.len == head.len + 16 and line[head.len + 4] == '-' and
    line[^3] == ':'

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    install()
    markUiThread()

    block noProject:
      var st = start(config)
      doAssert st.databaseBackupLine == ""
      st.shutdown()

    block noneThenBackup:
      var st = start(config)
      let serial = st.log.nextSerial
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady)
      doAssert st.settle(st.databaseBackupLine == "Database backup: none"),
        st.databaseBackupLine
      for e in st.log.since(serial):
        doAssert "backup" notin e.text.toLowerAscii, e.text
      st.apply Command(kind: ckBackupDatabase)
      doAssert st.settle(st.databaseBackupLine.dated and not st.backupRunning),
        st.databaseBackupLine
      st.shutdown()

    block alreadyThere:
      doAssert fileExists(job / FolderCopyName)
      var st = start(config)
      let serial = st.log.nextSerial
      st.openProject(job)
      doAssert st.settle(st.databaseBackupLine.dated), st.databaseBackupLine
      for e in st.log.since(serial):
        doAssert "backup" notin e.text.toLowerAscii, e.text
      st.shutdown()

    block lateAnswerAfterClose:
      # A look at job's copy is in flight when the project closes. Its answer arrives after
      # the close: it must be dropped, and the next project must not show job's date.
      let jobB = fx.dir / "JobB"
      block makeJobB:
        var other = start(config)
        other.apply Command(kind: ckNewProject, projectPath: jobB, dataFolders: @[field])
        doAssert other.settle(other.inProject and other.projectOpening.len == 0 and
          other.recordsReady)
        other.apply Command(kind: ckCloseProject)
        other.shutdown()
      var st = start(config)
      st.openProject(job)
      doAssert st.settle(st.databaseBackupLine.dated), st.databaseBackupLine
      st.askFolderCopy()
      privateAccess(AppState) # the serial is not exported
      let late = st.folderCopySerial
      doAssert late > 0, "the look's serial was not read"
      st.apply Command(kind: ckCloseProject)
      doAssert st.databaseBackupLine == "", st.databaseBackupLine
      st.takeFolderCopy($late & "\tyes\t10\t946684800\tno\t0\t0")
      doAssert st.databaseBackupLine == "", st.databaseBackupLine
      doAssert st.folderCopyWhy == "checking",
        "the closed project's answer was kept: " & st.folderCopyWhy
      st.apply Command(kind: ckOpenProject, projectPath: jobB)
      # B's look is asked as the project opens: its answer comes in a later drain.
      doAssert st.settle(st.inProject), "the project did not open"
      doAssert not st.databaseBackupLine.dated, st.databaseBackupLine
      doAssert st.settle(st.databaseBackupLine == "Database backup: none"),
        st.databaseBackupLine
      st.shutdown()

    doAssert uiCalls().len == 0, "the window's thread called the file system: " & $uiCalls()

  echo "tdbline: done"

when isMainModule:
  main()
