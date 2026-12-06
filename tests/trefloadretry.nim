## A failed archive reply leaves the archive available to be read again.
## A failed job (not a failed listing) keeps the archive loaded; seen to fail with
## `loaded = n.act != raFailed`.
## Seen to fail when an raFailed reply went through the successful archive update:
## the archive was marked loaded before a successful read.

import std/[importutils, os, strutils]
import viewSEG/core/state
import utils/[fixtures, waiting]

proc main*() =
  privateAccess(AppState)
  withFixtures fx:
    var st = initAppState()
    defer: discard st.shutdown()
    let project = fx.dir / "project"
    let mainHome = referencesFolder(fx.dir / "config")
    st.mainRefsHome = mainHome
    st.apply Command(kind: ckNewProject, projectPath: project, projectName: "Project")
    doAssert st.settle(st.inProject and st.referencesLoaded)

    let projectHome = st.referencesHome
    st.refsLoaded = false
    for home in [mainHome, projectHome]:
      # Deliver the archive worker's exception reply through the normal inbox.
      st.inbox.poster.post Msg(kind: mkReferences, refNews: ReferenceNews(
        home: home, main: home == mainHome, act: raFailed, unread: true,
        failure: "archive read failed"))
    discard st.drainInbox()
    doAssert st.log[st.log.len - 1].text == "archive read failed."
    doAssert not (st.referencesLoaded or st.mainRefsLoaded),
      "a failed read marked a reference archive loaded"

    # A failed job whose index was read leaves the archive loaded.
    st.refsLoaded = true
    st.mainRefsLoaded = true
    st.inbox.poster.post Msg(kind: mkReferences, refNews: ReferenceNews(
      home: projectHome, act: raFailed, failure: "rename failed"))
    discard st.drainInbox()
    doAssert st.referencesLoaded, "a failed job marked the readable archive unread"

    st.refsLoaded = false
    st.mainRefsLoaded = false

    # An orphan is reported on a successful listing and does not invalidate it.
    createDir(projectHome)
    writeFile(indexPath(projectHome), "(.nif27)\n(references (version 1))\n")
    writeFile(projectHome / "orphan.sgy", "")
    st.apply Command(kind: ckListReferences)
    doAssert st.settle(st.referencesLoaded and st.mainRefsLoaded), "the retry did not load both"
    doAssert st.references.problems.join.contains("not in the index")

when isMainModule: main()
