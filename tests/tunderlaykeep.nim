## A writable project keeps the underlays under the map (`ckUnderlay`, `project.nif`),
## without a window:
##
## - add, order, shown and opacity are written with the project and come back on open;
## - a file that is not found stays, with the looked-for sentence; Find writes the new path;
## - a file whose identity differs is shown as it is now, and the identity is updated;
## - remove is written, and undo does not bring the underlay back;
## - an agent at keep writes its add (`byAgent`); below keep, or with no writable project,
##   the add lasts the session and is not written;
## - the map's limits include an underlay larger than the survey;
## - closing or switching projects takes the previous underlays off the map.
##
## Seen to fail: write skipped, "the underlay was not written"; close left the rows, "closing
## left an underlay on the map"; open did not load, "the underlays did not come back"; a missing
## row deleted, "a missing underlay was dropped"; the looked-for words changed (the sentence);
## Find did not open, "Find did not open the file"; Find did not persist, "Find did not write
## the new path"; a changed file not marked, "a changed underlay was not noticed"; the changed
## words altered, "the changed sentence was not said"; the new quick hash not stored, "a changed
## underlay kept the old identity"; undo put the row back, "undo restored an underlay"; remove
## not written, "a removed underlay was written back"; reopen invented the removed row, "a
## removed underlay came back"; an agent's add left session-only, "an agent's underlay was not
## kept"; the kept sentence altered, "the row does not say an agent added it"; byAgent cleared
## on load, "added by an agent was not said after reopen"; the session sentence altered, "the
## session sentence was not said"; a session add written, "below keep an agent's underlay was
## written"; switch left the rows, "switching projects left the previous underlays"; a read-only
## open wrote, "a read-only project wrote an underlay"; no project wrote a project file, "no
## project wrote an underlay"; limits ignored the underlay, "a larger underlay is outside the
## map". In tguimapunderlay, Find disabled: "Find... chosen did not happen"; Find omitted from
## the missing row: `menu.len == 4`; Find offered for a file there: "Find... for a file there".

import std/[os, strutils]
import viewSEG/core/[project, projectnif, spatial, state, underlayplace]
import viewSEG/view/underlayrows
import utils/[fixtures, tiffwrite, waiting]

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc saveTiff(path: string; x, y, scale: float64; w = 16) =
  var p = picture(w, w, 8, 3, 2)
  p.rowsPerStrip = 4
  var row = 0
  while row < w:
    p.content.add newSeq[byte](min(4, w - row) * w * 3)
    row += 4
  p.extra.add doubleTag(33550, [scale, scale, 0.0], false)
  p.extra.add doubleTag(33922, [0.0, 0.0, 0.0, x, y, 0.0], false)
  var s = ""
  for b in build(TiffSpec(pictures: @[p])).data: s.add char(b)
  writeFile(path, s)

proc rowOf(st: AppState; file: string): UnderlayRow =
  let i = st.underlays.find(file)
  doAssert i >= 0, file & " is not under the map"
  st.underlays[i]

proc keptText(job: string): ProjectDoc =
  var problems: seq[string]
  result = readProject(readFile(job / ProjectFileName), ProjectFileName, problems)
  doAssert problems.len == 0, problems.join("; ")

proc main*() =
  withFixtures fx:
    let job = fx.dir / "Job"
    let other = fx.dir / "Other"
    var st = start(fx.dir / "config")
    st.apply Command(kind: ckNewProject, projectPath: job)
    doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"

    let a = job / "maps" / "ortho.tif"
    let b = job / "maps" / "second.tif"
    createDir(job / "maps")
    saveTiff(a, 1000, 2000, 1.0)
    saveTiff(b, 1100, 2100, 1.0)
    st.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: a)
    st.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: b)
    doAssert st.settle(st.rowOf(a).status == usShown and st.rowOf(b).status == usShown),
      "never opened: " & st.rowOf(a).sentence
    st.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: a,
      underlayOpacity: 0.4)
    st.apply Command(kind: ckUnderlay, underlayDo: uaShow, underlayFile: b, underlayShown: false)
    st.apply Command(kind: ckUnderlay, underlayDo: uaMoveDown, underlayFile: a)
    doAssert st.underlays[0].entry.key == b and st.underlays[1].entry.key == a
    st.flushFiles()
    let written = keptText(job)
    doAssert written.underlays.len == 2, "the underlay was not written"
    doAssert written.underlays[0].key == b and not written.underlays[0].shown
    doAssert written.underlays[1].key == a and written.underlays[1].opacity == 0.4
    st.apply Command(kind: ckCloseProject)
    doAssert st.settle(not st.inProject and st.underlays.len == 0),
      "closing left an underlay on the map"
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.underlays.len == 2 and
      st.rowOf(a).status == usShown and st.rowOf(b).status == usShown),
      "the underlays did not come back"
    doAssert st.underlays[0].entry.key == b and not st.underlays[0].entry.shown
    doAssert st.underlays[1].entry.opacity == 0.4 and st.underlays[1].entry.shown

    block missing_and_find:
      let gone = job / "maps" / "gone.tif"
      let found = job / "maps" / "found.tif"
      saveTiff(found, 1200, 2200, 1.0)
      st.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: gone)
      doAssert st.settle(st.underlays.find(gone) >= 0 and st.rowOf(gone).status == usMissing),
        "a missing underlay was dropped"
      let sentence = st.rowOf(gone).sentence
      doAssert sentence.startsWith("gone.tif is not found (looked in ") and
        sentence.endsWith(").") and " and " in sentence and gone in sentence, sentence
      st.apply Command(kind: ckUnderlay, underlayDo: uaFind, underlayFile: gone,
        underlayFound: found)
      doAssert st.settle(st.rowOf(found).status == usShown), "Find did not open the file"
      st.flushFiles()
      doAssert keptText(job).underlays.find(found) >= 0, "Find did not write the new path"
      doAssert keptText(job).underlays.find(gone) < 0, "Find left the old path"

    block changed:
      let c = job / "maps" / "changed.tif"
      saveTiff(c, 1300, 2300, 1.0)
      st.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: c)
      doAssert st.settle(st.rowOf(c).status == usShown and st.rowOf(c).entry.identified)
      let oldQuick = st.rowOf(c).entry.quick
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      saveTiff(c, 1300, 2300, 2.0, 32)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.rowOf(c).status == usChanged),
        "a changed underlay was not noticed: " & $st.rowOf(c).status & " " & st.rowOf(c).sentence
      let view = underlayRows(st.underlays)
      var saidChanged = false
      for v in view:
        if v.key == c and "has changed since it was added to the project: shown as it is now." in
            v.status: saidChanged = true
      doAssert saidChanged, "the changed sentence was not said"
      doAssert st.rowOf(c).sentence ==
        "changed.tif has changed since it was added to the project: shown as it is now.",
        st.rowOf(c).sentence
      doAssert st.rowOf(c).entry.quick != oldQuick, "a changed underlay kept the old identity"
      st.flushFiles()
      doAssert keptText(job).underlays.find(c) >= 0 and
        keptText(job).underlays[keptText(job).underlays.find(c)].quick != oldQuick

    block remove_and_undo:
      let n = st.underlays.len
      st.apply Command(kind: ckUnderlay, underlayDo: uaRemove, underlayFile: a)
      doAssert st.underlays.find(a) < 0 and st.underlays.len == n - 1
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      doAssert st.underlays.find(a) < 0, "undo restored an underlay"
      st.flushFiles()
      doAssert keptText(job).underlays.find(a) < 0, "a removed underlay was written back"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.underlays.find(a) < 0),
        "a removed underlay came back"

    let g = job / "maps" / "agent.tif"
    block agent_keep:
      saveTiff(g, 1400, 2400, 1.0)
      st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaAdd, underlayFile: g)
      doAssert st.rowOf(g).entry.byAgent and not st.rowOf(g).sessionOnly,
        "an agent's underlay was not kept"
      doAssert st.settle(st.rowOf(g).status == usShown)
      var agentLine = false
      for v in underlayRows(st.underlays):
        if v.key == g:
          doAssert v.byAgent
          for line in v.lines:
            if line.text.endsWith("was added by an agent."): agentLine = true
      doAssert agentLine, "the row does not say an agent added it"
      st.flushFiles()
      doAssert keptText(job).underlays.find(g) >= 0 and
        keptText(job).underlays[keptText(job).underlays.find(g)].byAgent
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.underlays.find(g) >= 0 and
        st.rowOf(g).status == usShown), "an agent's underlay did not come back"
      var still = false
      for v in underlayRows(st.underlays):
        if v.key == g:
          for line in v.lines:
            if line.text == "agent.tif was added by an agent.": still = true
      doAssert still, "added by an agent was not said after reopen"
      doAssert st.rowOf(g).entry.byAgent, "who added it was not kept"

    block agent_below_keep:
      st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      let s = job / "maps" / "session.tif"
      saveTiff(s, 1500, 2500, 1.0)
      st.apply Command(kind: ckUnderlay, origin: coAgent, underlayDo: uaAdd, underlayFile: s)
      doAssert st.rowOf(s).sessionOnly, "below keep an agent's underlay was kept"
      var sessionLine = false
      for v in underlayRows(st.underlays):
        if v.key == s:
          for line in v.lines:
            if line.text == "session.tif was added by an agent for this session: " &
                "a project does not keep it.": sessionLine = true
      doAssert sessionLine, "the session sentence was not said"
      doAssert st.keptUnderlays.find(s) < 0
      st.flushFiles()
      doAssert keptText(job).underlays.find(s) < 0, "below keep an agent's underlay was written"
      st.apply Command(kind: ckUnderlay, underlayDo: uaOpacity, underlayFile: s,
        underlayOpacity: 0.3)
      doAssert st.rowOf(s).sessionOnly and st.keptUnderlays.find(s) < 0,
        "a user's edit of a session underlay kept it"
      st.apply Command(kind: ckAgentLevel, agentLevel: alKeep)

    block switch_clears:
      st.apply Command(kind: ckNewProject, projectPath: other)
      doAssert st.settle(st.inProject and st.project.dir == other and st.underlays.len == 0),
        "switching projects left the previous underlays"
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.underlays.find(g) >= 0),
        "the first project's underlay did not come back"

    block read_only:
      st.flushFiles()
      var ro = start(fx.dir / "config-ro")
      ro.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert ro.settle(ro.inProject and ro.project.readOnly), ro.project.whyReadOnly
      let extra = job / "maps" / "readonly.tif"
      saveTiff(extra, 1600, 2600, 1.0)
      let before = ro.project.doc.underlays.len
      ro.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: extra)
      doAssert ro.underlays.find(extra) >= 0 and ro.project.doc.underlays.len == before,
        "a read-only project wrote an underlay"
      ro.flushFiles()
      doAssert keptText(job).underlays.find(extra) < 0, "a read-only project wrote an underlay"
      discard ro.shutdown()

    block no_project:
      var bare = start(fx.dir / "config-bare")
      let loose = fx.dir / "loose.tif"
      saveTiff(loose, 1700, 2700, 1.0)
      bare.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: loose)
      doAssert bare.underlays.len == 1 and not bare.inProject
      bare.flushFiles()
      doAssert not fileExists(fx.dir / "config-bare" / ProjectFileName),
        "no project wrote an underlay"
      discard bare.shutdown()

    block map_limits:
      let sps = fx.mapSps()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r])
      doAssert st.settle(st.survey.layers.len >= 2), "the survey was not loaded"
      let surveyBox = st.survey.bounds
      doAssert not surveyBox.contains(400_000.0, 6_100_000.0), "the survey already holds the far point"
      let wide = job / "maps" / "wide.tif"
      saveTiff(wide, 400_000.0, 6_100_000.0, 1.0)
      st.apply Command(kind: ckUnderlay, underlayDo: uaAdd, underlayFile: wide)
      doAssert st.settle(st.rowOf(wide).status == usShown and
        st.rowOf(wide).placement.kind == pkDirect),
        "the large underlay was not placed: " & st.rowOf(wide).sentence
      doAssert st.map.limits.bounds.contains(400_000.0, 6_100_000.0),
        "a larger underlay is outside the map"

    discard st.shutdown()
    echo "tunderlaykeep: a project keeps its underlays"

when isMainModule:
  main()
