## A file open that lists another folder takes precedence over an older project drop.
## Without cancelling the drop when the listing starts, "a superseded drop asked to
## restart" fails.

import std/os
import viewSEG/core/[project, projectnif, state]
import utils/[fixtures, waiting]

proc main*() =
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    st.keepDefaultProjectIn(fx.dir / "config")
    st.openDefaultProject()
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.relaunchOnProjectChange(true)
    let current = st.project.dir
    let record = canonical(fx.stationsSegd())
    let destination = fx.dir / "Destination"
    createDir(destination)
    writeFile(destination / ProjectFileName, projectDocument(ProjectDoc(name: "Destination")))
    st.apply Command(kind: ckBrowse, paths: @[destination], projectDrop: true)
    # Leave the completed classification in the inbox until the new listing starts.
    doAssert waitUntil(st.jobs.active.len == 0)
    st.apply Command(kind: ckShowFile, panel: MainPanel, path: record, listFolder: true)
    doAssert st.settle(st.jobs.active.len == 0 and not st.fileList.scanning)
    doAssert not st.relaunchWanted, "a superseded drop asked to restart"
    doAssert st.project.dir == current and st.fileList.folder == record.parentDir

when isMainModule:
  main()
