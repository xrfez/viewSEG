## Where the Shot log grid's layout (column order, widths, hidden columns, sort) is kept.
## The grid is the shot table's, laid out by the table's column names. With no project the
## table and its layout are for this run only (nothing reaches the settings, and a project
## opened later does not take it); a project keeps the layout: it comes back after a reopen
## and after a restart with other settings, with no import, and an import leaves it as it
## is. An agent below keep lays the grid out for this run only; a keep keeps it; with no
## project and no table there is nothing to lay out. The settings file still writes and
## reads its layouts back; a column the layout does not know is shown at the end, one that
## is gone is dropped. The layout never changes the table's rows.
##
## Seen to fail: with the run's layout written as a keep, `sessionOnly` found it in the
## settings; with the widths stored as given, `badWidths` found a NaN width kept.
## With the project document not writing `(shotTable ...)`, `tableLayout` found "the
## reopened project lost the table's layout"; with the run-only split removed (an agent below keep kept as a keep), "an agent below
## keep wrote the project's layout"; with the no-project refusal removed, "a layout with
## no project was not refused". With a second `(layout)` in `(shotTable)` read over the
## first, `projectDocument` found "the second layout was read".

import std/[os, strutils]
import viewSEG/core/[filesystem, project, projectnif, settings, settingsnif, shotlayout, shotlog,
  state]
import viewSEG/core/app/shottable
import utils/[fixtures, waiting]

const Sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if part in e.text: return true

proc eligibleAll(n: int): seq[bool] =
  result = newSeq[bool](n)
  for i in 0 ..< n: result[i] = true

proc layoutOf(): ShotLayout =
  ## A layout by the shot table's column names: the shot point first and 12.5 wide, the
  ## sequence hidden, sorted by the shot point down.
  ShotLayout(columns: @[ShotColumnLayout(name: "SourcePoint", width: 12.5),
    ShotColumnLayout(name: "SEQ", hidden: true)],
    sort: @[(name: "SourcePoint", descending: true)])

proc main*() =
  withFixtures fx:
    let root = fx.dir

    block sessionOnly:
      # with no project the table is for this run, and so is its layout: nothing is written
      var st = start(root / "config-a")
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      doAssert st.shotLayout.isDefault
      st.apply Command(kind: ckShotLayout, slogLayout: layoutOf())
      doAssert st.shotLayout == layoutOf()
      doAssert st.settings.shotLayouts.len == 0, "a run's layout reached the settings"
      doAssert st.takeNotKept
      let keys = st.shotTableView[].catalogueKeys
      let p = st.shotLayout.places(keys, eligibleAll(keys.len))
      doAssert keys[p[0].col] == "SourcePoint" and p[0].width == 12.5'f32 and p[1].hidden
      doAssert p.len == keys.len, "the other columns are not placed"
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      doAssert st.shotLayout == layoutOf(), "the import again lost the run's layout"
      discard st.shutdown()

    block projectReopen:
      let job = root / "JobLayout"
      var st = start(root / "config-b")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      st.apply Command(kind: ckShotLayout, slogLayout: layoutOf())
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      doAssert st.shotLayout.isDefault, "a closed project's layout is in effect"
      # opened again: the shot table and its layout, with no import
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.shotTableListed and st.jobs.active.len == 0),
        "the project did not come back with its shot table"
      doAssert st.shotLayout == layoutOf(), $st.shotLayout
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      doAssert st.shotLayout == layoutOf(), "an import changed the layout: " & $st.shotLayout
      st.flushFiles()
      discard st.shutdown()
      # another settings folder: the project keeps the layout
      var other = start(root / "config-c")
      other.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert other.settle(other.inProject and other.shotTableListed and
        other.jobs.active.len == 0)
      doAssert other.shotLayout == layoutOf(), "the project lost the layout: " &
        $other.shotLayout
      doAssert other.settings.shotLayouts.len == 0
      discard other.shutdown()

    block runLayoutStaysOut:
      # a layout set outside a project is not carried into a project's table
      let job = root / "JobNoLayout"
      var st = start(root / "config-e")
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      st.apply Command(kind: ckShotLayout, slogLayout: layoutOf())
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      doAssert st.shotLayout.isDefault, "a run's layout reached the project: " &
        $st.shotLayout
      doAssert st.project.doc.shotLayout.isDefault
      discard st.shutdown()

    block tableLayout:
      let job = root / "JobTable"
      var st = start(root / "config-f")
      st.apply Command(kind: ckShotLayout, slogLayout: layoutOf())
      doAssert st.said(NoShotTable), "a layout with no project was not refused"
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.shotTableView != nil and
        st.shotTableView.columns.len > 4 and st.jobs.active.len == 0)
      let keys = st.shotTableView[].catalogueKeys
      doAssert "SourcePoint" in keys and "SEQ" in keys and "X" in keys, $keys
      # the shot point first and 12.5 wide, the sequence hidden, sorted by X down
      let table = ShotLayout(columns: @[ShotColumnLayout(name: "SourcePoint", width: 12.5),
        ShotColumnLayout(name: "SEQ", hidden: true)], sort: @[(name: "X", descending: true)])
      st.apply Command(kind: ckShotLayout, slogLayout: table)
      doAssert st.shotLayout == table and st.project.doc.shotLayout == table
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      doAssert st.shotLayout.isDefault, "a closed project's layout is in effect"
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.shotTableView != nil and st.jobs.active.len == 0)
      doAssert st.shotLayout == table, "the reopened project lost the table's layout: " &
        $st.shotLayout
      # a log imported again leaves it as it is
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      doAssert st.shotLayout == table, "the import again changed the layout: " &
        $st.shotLayout
      st.flushFiles()
      discard st.shutdown()
      # a restart, with settings of its own: the project brings it back
      var again = start(root / "config-g")
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject and again.shotTableView != nil and
        again.jobs.active.len == 0)
      doAssert again.shotLayout == table, "the restart lost the table's layout"
      # an agent below keep: for this run; a keep: kept
      let agents = ShotLayout(sort: @[(name: "SourcePoint", descending: false)])
      again.agentLevel = alChange
      again.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: agents)
      doAssert again.shotLayout == agents, "the agent's layout is not in effect"
      doAssert again.project.doc.shotLayout == table,
        "an agent below keep wrote the project's layout"
      doAssert again.takeNotKept and again.said("for this run only")
      again.apply Command(kind: ckAgentLevel, agentLevel: alLook)
      doAssert again.shotLayout == table, "dropping the level left the agent's layout"
      again.agentLevel = alKeep
      again.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: agents)
      doAssert again.shotLayout == agents and again.project.doc.shotLayout == agents
      doAssert not again.takeNotKept
      discard again.shutdown()

    block projectDocument:
      # the document writes the table's layout and reads it back; a child it does not
      # know is kept; a second layout is said and the first counts
      let table = ShotLayout(columns: @[ShotColumnLayout(name: "SourcePoint", width: 12.5),
        ShotColumnLayout(name: "SEQ", hidden: true)], sort: @[(name: "X", descending: true)])
      var problems: seq[string]
      let none = projectDocument(ProjectDoc(name: "p"))
      doAssert "shotTable" notin none, none
      doAssert readProject(none, "project.nif", problems).shotLayout.isDefault
      let text = projectDocument(ProjectDoc(name: "p", shotLayout: table))
      let back = readProject(text, "project.nif", problems)
      doAssert problems.len == 0, $problems
      doAssert back.shotLayout == table, $back.shotLayout
      let twice = text.replace("(shotTable", "(shotTable (layout (sort \"Y\" asc)) (later 1)")
      let two = readProject(twice, "project.nif", problems)
      doAssert two.shotLayout.sort == @[(name: "Y", descending: false)] and
        two.shotLayout.columns.len == 0, "the first layout does not count: " & $two.shotLayout
      doAssert problems.len == 1 and "given twice" in problems[0], $problems
      doAssert two.shotTableLater.len == 1 and "(later 1)" in projectDocument(two),
        "the unknown child was not written back"
      problems.setLen 0
      let swapped = text.replace("(shotTable", "(shotTable (layout)")
      doAssert readProject(swapped, "project.nif", problems).shotLayout.isDefault,
        "the second layout was read"

    block settingsFile:
      var s = Settings()
      s.shotLayouts.remember("a\x1fb", layoutOf())
      s.shotLayouts.remember("c", ShotLayout(sort: @[(name: "c", descending: false)]))
      var problems: seq[string]
      let back = readSettings(settingsDocument(s), "settings.nif", Settings(), problems)
      doAssert problems.len == 0, $problems
      doAssert back.shotLayouts.len == 2 and back.shotLayouts == s.shotLayouts
      doAssert back.shotLayouts.layoutFor("a\x1fb") == layoutOf()

    block badWidths:
      # a width that is NaN, infinite, negative or 1000 or more is stored as 0, in the
      # layout, its NIF form and the settings file; a good width is kept
      var st = start(root / "config-d")
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0)
      let bad = ShotLayout(columns: @[ShotColumnLayout(name: "c0", width: NaN),
        ShotColumnLayout(name: "c1", width: Inf), ShotColumnLayout(name: "c2", width: -1),
        ShotColumnLayout(name: "c3", width: 5000), ShotColumnLayout(name: "c4", width: 12.5)])
      st.apply Command(kind: ckShotLayout, slogLayout: bad)
      let kept = st.shotLayout
      doAssert kept.columns.len == 5
      for i in 0 .. 3:
        doAssert kept.columns[i].width == 0, $kept.columns[i]
      doAssert kept.columns[4].width == 12.5'f32
      # this only checks that the clamped widths survive the file: `kept` is already clamped
      var w = initNifWriter()
      w.writeLayout kept
      var back = ShotLayout()
      for n in parseNif(w.text, "t"):
        if n.kind == nkTree and n.tag == "layout": back = readLayout(n)
      doAssert back == kept, $back
      var problems: seq[string]
      var s = Settings()
      s.shotLayouts.remember("c0\x1fc1", kept)
      let saved = readSettings(settingsDocument(s), "settings.nif", Settings(), problems)
      doAssert problems.len == 0, $problems
      doAssert saved.shotLayouts.layoutFor("c0\x1fc1") == kept
      discard st.shutdown()

  echo "tshotlayout: ok"

when isMainModule:
  main()
