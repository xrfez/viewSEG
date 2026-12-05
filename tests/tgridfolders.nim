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
## Appending all frontend paths directly repeated a folder shared with the project.
## Labelling by position called the first program folder the settings folder when both
## project and settings used the same path. Indexing empty frontend paths failed before setup.
import std/[json, os, times]
import viewSEG/core/[project, projectnif, state]
import viewSEG/remote/tools
import viewSEG/view/gridwords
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
    doAssert st.settingsGridFolder.len == 0, "there is no settings grid path before setup"
    st.rememberFilesIn(fx.dir / "config")
    st.setGridFolders(@["/u/grids", "/p/grids"])
    doAssert st.gridFolders == @["/u/grids", "/p/grids"], "the frontend's folders, in order"
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject)
    doAssert st.gridFolders == @[st.project.dir.partOf(GridsFolder), "/u/grids", "/p/grids"],
      "the project's grids folder is first: " & $st.gridFolders
    doAssert not dirExists(job / GridsFolder), "opening the project made the grids folder"
    let projectGrids = st.project.dir.partOf(GridsFolder)
    let expected = @[projectGrids, "/u/grids", "/p/grids"]
    st.setGridFolders(@["/u/grids", "/p/grids", projectGrids, projectGrids & DirSep & "."])
    doAssert st.gridFolders == expected, "the shared project and program grids must appear once"
    let reply = st.stateReport(Frontend(), """{"parts":["project"]}""")
    let report = parseJson(parseJson(reply)["content"][0]["text"].getStr)
    doAssert report["project"]["gridFolders"] == %expected,
      "agent control uses the same deduplicated grid paths"
    st.setGridFolders(@[projectGrids, "/p/grids"])
    let rows = gridRowsFor(st.gridFolders, st.inProject, st.settingsGridFolder)
    doAssert rows.len == 2 and rows[0].label == "<project>/grids" and rows[1].label == "/p/grids",
      "the project keeps its label and the program folder keeps its full path"
    st.setGridFolders(@["/u/grids", "/p/grids"])
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
    doAssert st.gridFolders == @["/u/grids", "/p/grids"],
      "closing the project removes its grids folder: " & $st.gridFolders
    st.shutdown()
  echo "tgridfolders: done"

when isMainModule:
  main()
