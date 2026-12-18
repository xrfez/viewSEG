## The Trace quality and Missing traces windows' options described for the windows and for
## the agent: every control of each window has a doc with an id, a label as the window shows
## it and an explanation that is the window's tooltip; ids are unique and begin with the
## window's name; the three settings of each window (folder, subfolders, untold) read their
## value from the settings and follow a change; what an option needs and lacks is said
## (a file open, a folder, relation records) with and without a relation file. A setting
## added to either window's view without an option fails to compile (`reportdocs`).
##
## Also guards the map's two fixes that go with them: two layers of one file name get
## different ids, and a first-break filter that is off says it needs a record shown.
##
## Seen to fail: with `valueOf` returning "" for the folder, "the folder follows the
## settings" failed; with `whyNot` ignoring `relationsLayer` for the Missing traces window,
## "without relation records" failed; with the layer id made from the name alone, "two
## files of one name" failed; with Run's `change` left empty, "run names its command" failed;
## with the old figures label, "figures row must describe its hover help" failed.
## The old unavailable-filter list failed when Low SNR began requiring a project minimum.

import std/[os, sets, strutils]
import viewSEG/core/[optiondocs, reportdocs, state]
import utils/[fixtures, waiting]

proc byId(docs: seq[OptionDoc]; id: string): OptionDoc =
  for d in docs:
    if d.id == id: return d
  doAssert false, "no option " & id

proc main*() =

  block everyOptionHasADoc:
    let st = initAppState()
    for w in ReportWindow:
      let docs = if w == rwQuality: st.qualityDocs(overview = true)
        else: st.missingDocs(overview = true)
      let wanted = if w == rwQuality: ord(high(ReportOption)) + 1 else: ord(high(ReportOption))
      doAssert docs.len == wanted, $w & ": an option is missing from the docs"
      var ids: HashSet[string]
      for d in docs:
        doAssert d.id.startsWith($w & ".") and d.id == d.id.toLowerAscii and
          not ids.containsOrIncl(d.id), "id: " & d.id
        doAssert d.label.len > 0 and d.explain.len > 0, $d
      for o in ReportOption:
        if not (w == rwMissing and o == roSide):
          let d = docs.byId($w & "." & $o)
          doAssert d.label == w.optionLabel(o) and d.explain == w.optionTip(o), $d
          if o in SettingBacked:
            doAssert "report options" in d.change and d.refused.len == 0, $d
          elif o == roRun:
            # the run is a command of its own: named, not refused
            let named = if w == rwQuality: "run trace quality" else: "run missing traces"
            doAssert named in d.change and d.refused.len == 0, "run names its command: " & $d
          else:
            doAssert d.change.len == 0 and d.refused.len > 0, $d

  block settingsFollowChanges:
    var st = initAppState()
    for w in ReportWindow:
      let docs = if w == rwQuality: st.qualityDocs else: st.missingDocs
      doAssert docs.byId($w & ".folder").value == "none"
      doAssert docs.byId($w & ".subfolders").value == "off"
      doAssert docs.byId($w & ".untold").value == "not checked"
    var s = st.settings
    s.quality.folder = "/data/q"
    s.quality.subfolders = true
    s.quality.untold = ukShot
    s.missing.folder = "/data/m"
    s.missing.untold = ukReceiver
    st.apply Command(kind: ckSettings, settings: s)
    let q = st.qualityDocs
    doAssert q.byId("quality.folder").value == "/data/q", "the folder follows the settings"
    doAssert q.byId("quality.subfolders").value == "on"
    doAssert q.byId("quality.untold").value == "shot gathers"
    let m = st.missingDocs
    doAssert m.byId("missing.folder").value == "/data/m"
    doAssert m.byId("missing.subfolders").value == "off", "the other window's tick"
    doAssert m.byId("missing.untold").value == "receiver gathers"

  block withoutRelationRecords:
    var st = initAppState()
    let q = st.qualityDocs
    doAssert not q.byId("quality.tab.file").available and
      q.byId("quality.tab.file").whyNot == NeedFileWhy
    doAssert q.byId("quality.tab.folder").available, "the folder tab needs no relation file"
    doAssert not q.byId("quality.run").available and
      q.byId("quality.run").whyNot == NeedFolderWhy
    var s = st.settings
    s.quality.folder = "/data/q"
    s.missing.folder = "/data/m"
    st.apply Command(kind: ckSettings, settings: s)
    doAssert st.qualityDocs.byId("quality.run").available, "a folder chosen"
    let m = st.missingDocs
    for o in [roTabFile, roTabFolder, roRun, roExport, roStats, roFilter]:
      let d = m.byId("missing." & $o)
      doAssert not d.available and d.whyNot == NoRelationsWhy, "without relation records: " & $d
    for o in [roFolder, roSubfolders, roUntold]:
      doAssert m.byId("missing." & $o).available

  block runAndFiguresWords:
    let st = initAppState()
    let q = st.qualityDocs.byId("quality.run").change
    let m = st.missingDocs.byId("missing.run").change
    doAssert "quality.run" in q and "missing.run" notin q, "quality run reads quality.run: " & q
    doAssert "missing.run" in m and "quality" notin m and "this part" notin m,
      "missing run names its own read: " & m
    let f = st.missingDocs.byId("missing.figures")
    doAssert f.label == "Help for the statistic lines" and f.refused.startsWith("Informational."),
      "figures row must describe its hover help: " & $f

  block withRelationRecordsAndAFile:
    withFixtures fx:
      let sps = fx.mapSps()
      let shot = fx.mapShotSegy(0, 2)
      var st = initAppState()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r, fx.mapXps])
      doAssert st.settle(st.survey.layers.len == 3 and st.jobs.active.len == 0)
      doAssert st.missingDocs.byId("missing.tab.file").whyNot == NeedFileWhy, "no file shown"
      doAssert st.missingDocs.byId("missing.tab.folder").available
      doAssert not st.missingDocs.byId("missing.run").available and
        st.missingDocs.byId("missing.run").whyNot == NeedFolderWhy
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: shot)
      doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
      doAssert st.missingDocs.byId("missing.tab.file").available
      doAssert st.qualityDocs.byId("quality.tab.file").available

  block twoFilesOfOneName:
    withFixtures fx:
      let sps = fx.mapSps()
      let one = fx.mapShotSegy(0, 2, "same.sgy")
      let two = fx.dir / "other" / "same.sgy"
      createDir(two.parentDir)
      copyFile(one, two)
      var st = initAppState()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r])
      doAssert st.settle(st.survey.layers.len == 2 and st.jobs.active.len == 0)
      for p in [one, two]:
        st.apply Command(kind: ckOpen, paths: @[p])
        doAssert st.settle(st.jobs.active.len == 0)
      var names: seq[string]
      for l in st.survey.layers:
        if l.name == "same.sgy": names.add l.name
      doAssert names.len == 2, "two layers of the one name: " & $names.len
      var ids: HashSet[string]
      for d in st.layerDocs:
        doAssert not ids.containsOrIncl(d.id), "two files of one name: " & d.id

  block filtersSayWhatTheyNeed:
    var st = initAppState()
    var lacking: HashSet[string]
    for d in st.filterDocs:
      if not d.available:
        doAssert d.whyNot.len > 0, $d
        lacking.incl d.id
    doAssert lacking == ["map.filter.first-break-off-the-model",
      "map.filter.first-break-off-its-neighbours", "map.filter.missing-from-the-template",
      "map.filter.not-in-the-template", "map.filter.recorded-twice",
      "map.filter.low-snr"].toHashSet,
      "without a record, a relation file or a minimum SNR: " & $lacking
    for d in st.filterDocs:
      if "first-break" in d.id: doAssert "record" in d.whyNot, $d
      if d.id == "map.filter.recorded-twice": doAssert "relation file" in d.whyNot, $d
      if d.id == "map.filter.low-snr": doAssert "Minimum SNR (dB)" in d.whyNot, $d

  echo "treportdocs: ok"

when isMainModule:
  main()
