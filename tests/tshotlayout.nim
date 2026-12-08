## Where a Shot log grid's layout (column order, widths, hidden columns, sort) is kept.
## A log read again with the same headers gets the layout of the last one that had
## them from the settings, by column name; a project keeps no log (its shot table is
## the log's only home), so a close and an open bring back the table and no log. The
## project keeps the shot table grid's layout, by the table's column names: set on the
## table (`shot log layout` with no log index) or on a loaded log's grid, it comes back
## after a reopen and after a restart with other settings, and a log imported again
## takes it over its own columns. An agent below keep lays the table's grid out for
## this run only; a keep keeps it; with no project there is no table to lay out. The
## settings file writes and reads the settings' layouts back; a column the layout does
## not know is shown at the end, one that is gone is dropped. The layout never changes
## the log's rows.
##
## Seen to fail: with the settings' layout not taken by an import, "the log read again
## lost its layout" (`sessionOnly`, the first block to import a log again); with the settings not told, `sessionOnly` found the
## layout gone after the same log was imported again; with the settings writer
## leaving the layouts out, `sessionOnly` found none kept. With the widths stored as
## given, `badWidths` found a NaN width kept. With the settings' layout not used for a log
## imported into a project, `projectWithoutLayout` found the default layout.
## With the project document not writing `(shotTable ...)`, `tableLayout` found "the
## reopened project lost the table's layout"; with the table's layout not laid over a
## log imported again, "the log imported again did not take the table's layout"; with
## the run-only split removed (an agent below keep kept as a keep), "an agent below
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
  ShotLayout(columns: @[ShotColumnLayout(name: "shot point", width: 12.5),
    ShotColumnLayout(name: "sequence", hidden: true)],
    sort: @[(name: "shot point", descending: true)])

proc main*() =
  withFixtures fx:
    let root = fx.dir

    block sessionOnly:
      var st = start(root / "config-a")
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      doAssert st.shotLayout(0).isDefault
      st.apply Command(kind: ckShotLayout, slogIndex: 0, slogLayout: layoutOf())
      doAssert st.shotLayout(0) == layoutOf()
      doAssert st.settings.shotLayouts.len == 1
      let rows = st.shotView(0).rows.len
      st.apply Command(kind: ckRemoveShotLog, logIndex: 0)
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      doAssert st.shotLayout(0) == layoutOf(), "the log read again lost its layout"
      doAssert st.shotView(0).rows.len == rows
      let keys = st.shotLogKeys(0)
      let p = st.shotLayout(0).places(keys, eligibleAll(keys.len))
      doAssert p[0].col == 3 and p[0].width == 12.5'f32 and p[1].hidden
      doAssert p.len == keys.len and p[2].col == 1, "the others follow in the file's order"
      st.apply Command(kind: ckShotLayout, slogIndex: 7, slogLayout: layoutOf())
      doAssert st.shotLayout(7).isDefault
      discard st.shutdown()

    block projectReopen:
      let job = root / "JobLayout"
      var st = start(root / "config-b")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      st.apply Command(kind: ckShotLayout, slogIndex: 0, slogLayout: layoutOf())
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      # opened again: the shot table, no log; the log imported again takes the settings'
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.shotTableView != nil and
        st.jobs.active.len == 0), "the project did not come back with its shot table"
      doAssert st.shotLogCount == 0, "reopening loaded a shot log"
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      doAssert st.shotLayout(0) == layoutOf(), $st.shotLayout(0)
      st.flushFiles()
      discard st.shutdown()
      # another settings folder: the project keeps the layout, laid over the table's
      var other = start(root / "config-c")
      other.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert other.settle(other.inProject and other.shotTableView != nil and
        other.jobs.active.len == 0)
      doAssert other.shotLogCount == 0, "reopening loaded a shot log"
      other.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert other.settle(other.shotLogCount == 1 and other.jobs.active.len == 0)
      doAssert other.shotLayout(0) == layoutOf(), "the project lost the layout: " &
        $other.shotLayout(0)
      doAssert other.settings.shotLayouts.len == 0
      discard other.shutdown()

    block projectWithoutLayout:
      # a log imported into a project takes the settings' layout for its headers
      let job = root / "JobNoLayout"
      var st = start(root / "config-e")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      doAssert st.shotLayout(0).isDefault
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      # the settings come to hold a layout for these headers, from a log outside a project
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      st.apply Command(kind: ckShotLayout, slogIndex: 0, slogLayout: layoutOf())
      doAssert st.settings.shotLayouts.len == 1
      st.apply Command(kind: ckRemoveShotLog, logIndex: 0)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.shotTableView != nil and st.jobs.active.len == 0)
      doAssert st.shotLogCount == 0, "reopening loaded a shot log"
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      doAssert st.shotLayout(0) == layoutOf(), $st.shotLayout(0)
      discard st.shutdown()

    block tableLayout:
      let job = root / "JobTable"
      var st = start(root / "config-f")
      st.apply Command(kind: ckShotLayout, slogLayout: layoutOf())
      doAssert st.said(NoShotTable), "a layout with no project was not refused"
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.jobs.active.len == 0)
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.shotTableView != nil and
        st.shotTableView.columns.len > 4 and st.jobs.active.len == 0)
      let keys = st.shotTableView[].catalogueKeys
      doAssert "SourcePoint" in keys and "SEQ" in keys and "X" in keys, $keys
      # the shot point first and 12.5 wide, the sequence hidden, sorted by X down
      let table = ShotLayout(columns: @[ShotColumnLayout(name: "SourcePoint", width: 12.5),
        ShotColumnLayout(name: "SEQ", hidden: true)], sort: @[(name: "X", descending: true)])
      st.apply Command(kind: ckRemoveShotLog, logIndex: 0)
      doAssert st.shotLogCount == 0
      st.apply Command(kind: ckShotLayout, slogLayout: table) # no log index: the table
      doAssert st.shotLayout(-1) == table and st.project.doc.shotLayout == table
      st.flushFiles()
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0)
      doAssert st.shotLayout(-1).isDefault, "a closed project's layout is in effect"
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.shotTableView != nil and st.jobs.active.len == 0)
      doAssert st.shotLayout(-1) == table, "the reopened project lost the table's layout: " &
        $st.shotLayout(-1)
      # a log imported again takes it over its own columns, by the table's names
      st.apply Command(kind: ckImportShotLog, logPath: Sample)
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      let onLog = st.shotLayout(0)
      doAssert onLog.columns.len == 2 and onLog.columns[0].name == "shot point" and
        onLog.columns[0].width == 12.5'f32 and onLog.columns[1].name == "sequence" and
        onLog.columns[1].hidden and onLog.sort == @[(name: "X", descending: true)],
        "the log imported again did not take the table's layout: " & $onLog
      st.flushFiles()
      discard st.shutdown()
      # a restart, with settings of its own: the project brings it back
      var again = start(root / "config-g")
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject and again.shotTableView != nil and
        again.jobs.active.len == 0)
      doAssert again.shotLayout(-1) == table, "the restart lost the table's layout"
      # an agent below keep: for this run; a keep: kept
      let agents = ShotLayout(sort: @[(name: "SourcePoint", descending: false)])
      again.agentLevel = alChange
      again.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: agents)
      doAssert again.shotLayout(-1) == agents, "the agent's layout is not in effect"
      doAssert again.project.doc.shotLayout == table,
        "an agent below keep wrote the project's layout"
      doAssert again.takeNotKept and again.said("for this run only")
      again.apply Command(kind: ckAgentLevel, agentLevel: alLook)
      doAssert again.shotLayout(-1) == table, "dropping the level left the agent's layout"
      again.agentLevel = alKeep
      again.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: agents)
      doAssert again.shotLayout(-1) == agents and again.project.doc.shotLayout == agents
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
      doAssert st.settle(st.shotLogCount == 1 and st.jobs.active.len == 0)
      let bad = ShotLayout(columns: @[ShotColumnLayout(name: "c0", width: NaN),
        ShotColumnLayout(name: "c1", width: Inf), ShotColumnLayout(name: "c2", width: -1),
        ShotColumnLayout(name: "c3", width: 5000), ShotColumnLayout(name: "c4", width: 12.5)])
      st.apply Command(kind: ckShotLayout, slogIndex: 0, slogLayout: bad)
      let kept = st.shotLayout(0)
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
