## A project never writes into a data folder (docs/project.md), checked
## without a window:
##
## - a project is made only in an empty folder: one holding a file is
##   refused, the file left as it was and no project document written;
## - a project folder reached through a link from a data folder is refused
##   inside the job, which compares the folders' resolved paths (the UI
##   thread compares them as given);
## - a data folder located at a place inside the project is refused as a
##   data folder is added at one (the same check).
##
## And removing a data folder finds its row by the path the project stores, as it stands: a
## row written on another system (`D:\survey\day1` read here) or by hand (a relative path
## only) goes with the string its Remove button sends, the first row that matches when two
## do; a path that only names the folder once made canonical finds it too; a command
## without a path removes nothing.
##
## Seen to fail: with `isEmptyFolder` not checked, "a folder holding a file
## is refused" (a project was made there); with `realPath` left out of the
## job's check, "a link to the project is refused" (the project was made
## inside its own data folder); with the check left out of `faLocate`, "a
## data folder located inside the project is refused" (the folder moved in).
## With `findDataFolder` comparing only the canonical path, "Remove did not find the row
## D:\survey\day1"; with the stored relative path left out of its keys, "Remove did not
## find the row ../../gone/day1"; with its empty-path check taken out, "a command without
## a path removed a data folder"; with the last match kept, "the later row went, not the
## first"; with the canonical path left out, "the folder named by a path not canonical
## stayed". With `folderKey` not reading both separators, "the star did not see the row by
## the other separator"; with `locateFolder` keeping the last match, "the first match, not the last".
import std/[os, strutils]
import viewSEG/core/[project, projectnif, state]
import utils/[faultyfs, fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc main*() =

  withFixtures fx:
    let config = fx.dir / "config"
    block notEmpty:
      let job = fx.dir / "Holding"
      createDir job
      writeFile(job / "keep.txt", "not a project's")
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.said("is not empty")), "the refusal is not said"
      discard st.settle(st.jobs.active.len == 0)
      doAssert not st.inProject and not fileExists(job / ProjectFileName), "a project was made"
      doAssert readFile(job / "keep.txt") == "not a project's", "the folder's file changed"
      st.shutdown()
    block linkToProject:
      let job = fx.dir / "Linked"
      createDir job
      let link = fx.dir / "link"
      createSymlink(job, link)
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[link])
      doAssert st.settle(st.said("inside its data folder")), "the link is not refused"
      discard st.settle(st.jobs.active.len == 0)
      doAssert not fileExists(job / ProjectFileName), "a project was made in its data folder"
      st.shutdown()
    block locateInside:
      let job = fx.dir / "Located"
      let field = fx.dir / "field"
      createDir field
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      let was = st.project.doc.data[0].absolute
      st.apply Command(kind: ckProjectFolder, folderAction: faLocate, folderWas: was,
        folderPath: job / "moved")
      doAssert st.settle(st.said("cannot hold")), "the refusal is not said"
      doAssert st.project.doc.data[0].absolute == was, "the data folder was moved inside"
      st.shutdown()
    block removeByStoredPath:
      const (foreign, relative) = ("D:\\survey\\day1", "../../gone/day1")
      let job = fx.dir / "Handed"
      let kept = fx.dir / "kept"
      createDir kept
      writeFile(kept / "keep.txt", "not touched")
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[kept])
      doAssert st.settle(st.inProject)
      st.shutdown()
      # the rows as another system and a hand left them, and one more that the first's
      # string names too
      var problems: seq[string] = @[]
      var doc = readProject(readFile(documentOf(job)), "Handed", problems)
      doAssert problems.len == 0, $problems
      doc.data = @[ProjectPath(absolute: foreign), ProjectPath(path: relative),
        ProjectPath(path: foreign)] & doc.data
      writeFile(documentOf(job), projectDocument(doc))
      st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      template p: untyped = st.project
      doAssert st.settle(st.inProject and p.folders.len == 4 and
        p.folders[0].state == psMissing and p.folders[3].state == psFound),
        "the handed project's folders were not looked at"
      doAssert p.doc.data[0].absolute == foreign and p.doc.data[1].path == relative,
        "the stored paths were not read as they stand"
      st.apply Command(kind: ckProjectFolder, folderAction: faRemove)
      doAssert p.doc.data.len == 4, "a command without a path removed a data folder"
      doAssert st.said("no folder was named"), "the refusal of an empty path is not said"
      # what the row's Remove button sends
      doAssert p.doc.dataFolderPlace(p.folders, 0) == foreign
      st.apply Command(kind: ckProjectFolder, folderAction: faRemove, folderPath: foreign)
      doAssert p.doc.data.len == 3, "Remove did not find the row " & foreign
      doAssert p.doc.data[0].path == relative and p.doc.data[1].path == foreign,
        "the later row went, not the first"
      doAssert p.doc.dataFolderPlace(p.folders, 0) == relative
      st.apply Command(kind: ckProjectFolder, folderAction: faRemove, folderPath: relative)
      doAssert p.doc.data.len == 2 and p.doc.data[0].path == foreign,
        "Remove did not find the row " & relative
      st.apply Command(kind: ckProjectFolder, folderAction: faRemove,
        folderPath: kept & DirSep & "sub" & DirSep & "..")
      doAssert p.doc.data.len == 1 and p.doc.data[0].path == foreign,
        "the folder named by a path not canonical stayed"
      doAssert st.settle(p.folders.len == 1 and "kept" notin readFile(documentOf(job))),
        "the removals were not written to the project"
      doAssert readFile(kept / "keep.txt") == "not touched", "the folder's file changed"
      st.shutdown()
    block windowsRowsOnAnySystem:
      # a document made on Windows, opened here: its rows are one identity whichever
      # separator names them, and nothing stored is rewritten
      const (abs1, rel1, abs2) = ("C:\\Survey\\Day1", "Day1\\raw", "C:\\Survey\\Day2")
      let job = fx.dir / "Winmade"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.shutdown()
      var problems: seq[string] = @[]
      var doc = readProject(readFile(documentOf(job)), "Winmade", problems)
      doc.data = @[ProjectPath(absolute: abs1, path: rel1), ProjectPath(absolute: abs2),
        ProjectPath(path: "Day1/raw")]
      writeFile(documentOf(job), projectDocument(doc))
      st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      template p: untyped = st.project
      doAssert st.settle(st.inProject and p.folders.len == 3)
      doAssert p.doc.isDataFolder(p.folders, "C:/Survey/Day1"),
        "the star did not see the row by the other separator"
      doAssert p.doc.data[0].displayName == "Day1" and p.doc.data[0].path == rel1,
        "the name was not the last part, or the stored path was rewritten"
      doAssert p.doc.data[0].absolute == abs1, "a stored path was rewritten"
      # Locate: the first row that answers, by either separator
      doAssert p.doc.locateFolder("Day1/raw") == 0 and p.doc.locateFolder("C:/Survey/Day2") == 1
      doAssert p.doc.locateFolder("Day1\\raw") == 0, "the first match, not the last"
      st.apply Command(kind: ckProjectFolder, folderAction: faRemove, folderPath: "C:/Survey/Day1")
      doAssert p.doc.data.len == 2 and p.doc.data[0].absolute == abs2,
        "Remove did not find the row " & abs1
      st.shutdown()
    block fileManagerFiles:
      # a folder holding only what a file manager leaves (.DS_Store, desktop.ini,
      # Thumbs.db) is empty: a project is made there, and those files stay
      let job = fx.dir / "Managed"
      createDir job
      for name in [".DS_Store", "desktop.ini", "Thumbs.db"]: writeFile(job / name, "x")
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), "a folder with only those files is refused"
      doAssert fileExists(job / "Thumbs.db") and fileExists(job / ProjectFileName)
      st.shutdown()
    block failedMakeTakesBack:
      # a make that fails part-way removes what it made (folders and the
      # document) and nothing it did not: the folder as it was, and a retry
      # in it works
      install()
      let job = fx.dir / "Retried"
      createDir job
      writeFile(job / "Thumbs.db", "not a project's")
      fault(job / CacheFolder, fkFail)
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.said("Cannot make the project")), "the failure is not said"
      discard st.settle(st.jobs.active.len == 0)
      doAssert not st.inProject
      doAssert fileExists(job / "Thumbs.db") and readFile(job / "Thumbs.db") == "not a project's"
      doAssert not dirExists(job / "survey") and
        not fileExists(job / ProjectFileName), "what the failed make made is still there"
      fault(job / CacheFolder, fkNone)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), "a retry in the same folder fails"
      st.shutdown()
  echo "tprojectdatafolder: done"

when isMainModule:
  main()
