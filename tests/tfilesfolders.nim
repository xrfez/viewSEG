## The folders inside a folder listed are named apart from its files: in natural order, the
## hidden ones left out, a link to a folder among them, a folder with a seismic file's name
## too. Nothing that takes the files takes them: the entries, the table's rows and steps, the
## files actual fold counts, and the footer's note. A folder with only subfolders names them;
## one that cannot be read says so when listed; chosen files name none. The listing makes no
## file call on the calling thread. `addFolderRefusal` gives the words `ckProjectFolder`
## refuses with, and an agent below keep is refused as before.
##
## Seen to fail: with the scan not naming the folders, "the folders: @[]"; with hidden ones
## named, "the folders: @[\".hidden\", ...]"; with them unsorted, "the folders: ..." in the
## disk's order; with `dataRefusal` not looking at the project's folder, the "holds the
## project" refusal read "".

import std/[options, os, sequtils, strutils]
import viewSEG/core/[filelist, foldactual, project, state]
import viewSEG/view/filetable
import utils/[faultyfs, fixtures, vibfiles, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc list(st: var AppState; paths: varargs[string]) =
  let gen = st.fileList.gen
  st.apply Command(kind: ckBrowse, paths: @paths)
  doAssert st.settle(st.fileList.gen > gen and not st.fileList.scanning), "no listing"

proc main*() =
  install()
  withFixtures fx:
    let top = fx.dir / "top"
    for d in ["day10", "day2", ".hidden", "old.sgy"]: createDir(top / d)
    createDir(fx.dir / "elsewhere")
    createSymlink(fx.dir / "elsewhere", top / "linked")
    copyFile(fx.vibPlainSegy(), top / "a.sgy")
    copyFile(fx.vibPlainSegy(), top / "day2" / "b.sgy")
    writeFile(top / "note.txt", "not seismic")
    var st = initAppState()

    block named_apart_from_the_files:
      resetCounts()
      st.list(top)
      doAssert uiCalls().len == 0, "file calls on the calling thread: " & $uiCalls()
      template f: untyped = st.fileList
      doAssert f.subfolders == @["day2", "day10", "linked", "old.sgy"],
        "the folders: " & $f.subfolders
      doAssert f.entries.mapIt(it.name) == @["a.sgy"], $f.entries.mapIt(it.name)
      doAssert f.others == 1
      let counted = st.actualInputs.files.mapIt(it.path)
      doAssert counted == @[top / "a.sgy"], "actual fold counts " & $counted
      var table: FileTable
      table.update(f, "", FileOrder())
      doAssert table.rows.len == 1
      doAssert table.stepped(f, top / "a.sgy", 1) == top / "a.sgy"
      doAssert table.stepped(f, top / "a.sgy", -1) == top / "a.sgy"

    block only_subfolders:
      let only = fx.dir / "only"
      createDir(only / "line1")
      st.list(only)
      doAssert st.fileList.subfolders == @["line1"] and st.fileList.entries.len == 0
      doAssert st.fileList.subfoldersNote == "No seismic files here; 1 subfolder"

    block a_folder_that_cannot_be_read:
      fault(top / "day10", fkFail, {foList})
      st.list(top)
      doAssert "day10" in st.fileList.subfolders, "its row is still there"
      st.list(top / "day10")
      doAssert st.fileList.error.len > 0, "nothing said it cannot be read"
      doAssert st.fileList.folder == top / "day10" # so the up button leads back
      doAssert st.fileList.subfolders.len == 0 and st.fileList.entries.len == 0
      releaseAll()

    block chosen_files_name_none:
      st.list(top / "a.sgy", top / "day2" / "b.sgy")
      doAssert st.fileList.folder == "" and st.fileList.subfolders.len == 0

    block the_stars_refusals:
      let job = fx.dir / "projects" / "Job"
      createDir(fx.dir / "projects")
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[top])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      const holds = "a project's data folder cannot hold the project, nor be inside it"
      doAssert st.addFolderRefusal(job) == holds
      doAssert st.addFolderRefusal(job / "inside") == holds
      doAssert st.addFolderRefusal(fx.dir / "projects") == holds,
        "the folder that holds the project: " & st.addFolderRefusal(fx.dir / "projects")
      doAssert st.addFolderRefusal(top) == top & " is a data folder of the project already"
      doAssert st.project.doc.isDataFolder(st.project.folders, top)
      let other = fx.dir / "elsewhere"
      doAssert st.addFolderRefusal(other) == ""
      st.agentLevel = alChange
      st.apply Command(kind: ckProjectFolder, folderAction: faAdd, folderPath: other,
        origin: coAgent)
      doAssert not st.project.doc.isDataFolder(st.project.folders, other),
        "an agent below keep added a data folder"
      st.apply Command(kind: ckProjectFolder, folderAction: faAdd, folderPath: other)
      doAssert st.project.doc.isDataFolder(st.project.folders, other)
    discard st.shutdown()
  echo "tfilesfolders: ok"

when isMainModule: main()
