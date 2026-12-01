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

import std/[os, strutils]
import viewSEG/core/state {.all.}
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

    doAssert uiCalls().len == 0, "the window's thread called the file system: " & $uiCalls()

  echo "tdbline: done"

when isMainModule:
  main()
