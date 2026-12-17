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
## the other separator". With the found path left out of `isDataFolder`, the star misses the
## relocated folder. Keeping the last match in `locateFolder` moves the wrong row on the command.
## Using host separators alone for the old parent or moved suffix leaves the sibling behind.
## Dropping the selected-row, found-row or parent check counts or moves an extra row.
## Comparing exact strings at creation keeps both spellings of the first data folder.
## Skipping rollback of the files left project.nif behind after the vendor note failed.
import std/[assertions, json, os, strutils]
import viewSEG/core/[project, projectnif, state]
from viewSEG/core/vendormaps import VendorFolderName, VendorReadmeName
from viewSEG/remote/tools import Frontend, stateReport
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
      const (abs1, rel1, abs2) = (r"C:\Survey\Day1", r"Day1\raw", r"C:/Survey\Day2\RaW")
      let job = fx.dir / "Winmade"
      let moved = fx.dir / "new" / "Day1"
      let sibling = fx.dir / "new" / "Day2" / "RaW"
      let retained = fx.dir / "retained"
      for dir in [moved, sibling, retained]: createDir(dir)
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.shutdown()
      var problems: seq[string] = @[]
      var doc = readProject(readFile(documentOf(job)), "Winmade", problems)
      let stillFound = ProjectPath(absolute: r"C:\Survey\Kept", path: "../retained")
      let outside = ProjectPath(absolute: r"C:\SurveyOther\RaW")
      doc.data = @[ProjectPath(absolute: abs1, path: rel1), ProjectPath(absolute: abs2),
        ProjectPath(path: "Day1/raw"), stillFound, outside]
      writeFile(documentOf(job), projectDocument(doc))
      st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      template p: untyped = st.project
      doAssert st.settle(st.inProject and p.folders.len == 5 and p.folders[3].state == psFound)
      doAssert p.doc.isDataFolder(p.folders, retained), "the star missed the relocated folder"
      doAssert "already" in st.addFolderRefusal(retained), "Add allowed the relocated folder"
      doAssert p.doc.isDataFolder(p.folders, "C:/Survey/Day1"),
        "the star did not see the row by the other separator"
      doAssert p.doc.data[0].displayName == "Day1" and p.doc.data[0].path == rel1,
        "the name was not the last part, or the stored path was rewritten"
      doAssert p.doc.data[0].absolute == abs1, "a stored path was rewritten"
      let report = parseJson(st.stateReport(Frontend(), """{"parts":["project"]}"""))
      let rows = parseJson(report["content"][0]["text"].getStr)["project"]["dataFolders"]
      doAssert rows[0]["name"].getStr == "Day1" and rows[0]["path"].getStr == rel1 and
        rows[0]["absolute"].getStr == abs1 and rows[3]["foundAt"].getStr == retained,
        "the project report lost a folder's name or path"
      st.apply Command(kind: ckProjectFolder, folderAction: faRemove, folderPath: "C:/Survey/Day1")
      doAssert p.doc.data.len == 4 and p.doc.data[0].absolute == abs2,
        "Remove did not find the row " & abs1
      st.shutdown()
      writeFile(documentOf(job), projectDocument(doc))
      st = start(config)
      st.apply(Command(kind: ckOpenProject, projectPath: job))
      doAssert st.settle(st.inProject and p.folders.len == 5 and p.folders[3].state == psFound)
      # Both row 0 and row 2 match the request. Locate must update row 0 and its missing sibling.
      st.apply(Command(kind: ckProjectFolder, folderAction: faLocate, folderWas: "Day1/raw",
        folderPath: moved))
      doAssert p.doc.data[0].absolute == moved,
        "Locate did not move the first matching row"
      doAssert p.doc.data[2] == doc.data[2], "Locate rewrote the other matching row"
      doAssert p.doc.data[1].absolute == sibling, "Locate missed the sibling's moved suffix"
      doAssert p.doc.data[3] == stillFound, "Locate moved a folder that was already found"
      doAssert p.doc.data[4] == outside, "Locate moved a folder under a different parent"
      doAssert st.said("1 more data folder that was beside it"),
        "Locate counted the selected row among the moved siblings"
      doAssert st.settle(p.folders[1] == PlaceLook(state: psFound, path: sibling)),
        "Locate did not look for the sibling at its new place"
      st.shutdown()
    block duplicateAtCreation:
      let job = fx.dir / "Duplicates"
      let data = fx.dir / "Survey" / "Day1"
      let alias = when defined(windows): fx.dir / "survey" / "Day1"
                  else: fx.dir / r"Survey\Day1"
      createDir(data)
      var st = start(config)
      defer: st.shutdown()
      st.apply(Command(kind: ckNewProject, projectPath: job, dataFolders: @[data, alias]))
      doAssert st.settle(st.inProject)
      doAssert st.project.doc.data == @[placeOf(job, data)],
        "New project kept both spellings of one data folder"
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
      let vendorFolder = job / VendorFolderName
      let doc = job / ProjectFileName
      let note = vendorFolder / VendorReadmeName
      var st = start(config)
      defer: discard st.shutdown()
      fault(note, fkHang, {foOpen})
      defer: release(note)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(hung() == 1), "New did not reach its vendor note"
      doAssert dirExists(vendorFolder) and fileExists(doc), "New had no entries to roll back"
      fault(note, fkFail, {foOpen})
      doAssert st.settle(st.said("Cannot make the project")), "the failure is not said"
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert not st.inProject
      doAssert fileExists(job / "Thumbs.db") and readFile(job / "Thumbs.db") == "not a project's"
      doAssert not fileExists(doc), "the failed make left project.nif"
      doAssert not dirExists(vendorFolder), "the failed make left vendormaps"
      release(note)
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), "a retry in the same folder fails"
  echo "tprojectdatafolder: done"

when isMainModule:
  main()
