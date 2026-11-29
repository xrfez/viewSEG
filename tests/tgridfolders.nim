## The folders coordinate transformation grid files are looked for in (`gridFolders`),
## without a window:
##
## - with no project open, the folders the frontend gave, in its order;
## - with a project open, the project's `grids` is first, then those folders, whether the
##   project's folder exists or not (nothing creates it);
## - closing the project takes the project's folder out again.
##
## Seen to fail: with the project's folder left out of `gridFolders`, "the project's grids
## folder is first" failed; with it kept after a close, "closing the project removes its
## grids folder" failed.
import std/[os, times]
import viewSEG/core/[project, projectnif, state]
import utils/[fixtures, waiting]

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc main*() =
  withFixtures fx:
    let job = fx.dir / "Job"
    createDir(job)
    writeFile(job / ProjectFileName,
      projectDocument(ProjectDoc(name: "Job", created: getTime())))
    var st = initAppState()
    st.rememberFilesIn(fx.dir / "config")
    st.setGridFolders(@["/u/grids", "/p/grids"])
    doAssert st.gridFolders == @["/u/grids", "/p/grids"], "the frontend's folders, in order"
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject)
    doAssert st.gridFolders == @[st.project.dir.partOf(GridsFolder), "/u/grids", "/p/grids"],
      "the project's grids folder is first: " & $st.gridFolders
    doAssert not dirExists(job / GridsFolder), "opening the project made the grids folder"
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    doAssert st.gridFolders == @["/u/grids", "/p/grids"],
      "closing the project removes its grids folder: " & $st.gridFolders
    st.shutdown()
  echo "tgridfolders: done"

when isMainModule:
  main()
