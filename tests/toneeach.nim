## One survey file of each kind is loaded at a time: R (receiver points), S (source points),
## X (shot to receivers) and O (receiver to shots). A file loaded takes the place of every
## loaded file that holds a kind it holds, whole (also what else that holds), and the log says
## which went; the same file loaded again replaces itself silently. Files loaded in one
## Open action load all when their kinds differ; of two of one kind the later in the list
## stays (whichever is read first). Import survey refuses two X files whether they are
## listed or unlisted. Retrying with one X keeps it in the project. A project document
## naming several files of one kind opens with the last. What a load replaced is put back
## as it was (`putBack`).
##
## Seen to fail: with `Survey.add` taking the place of the same file only (the old rule),
## `twoX` found two layers; with `clashes` comparing the kinds of a layer whole (not the
## overlap), `halfRemoved` found the S points of the file left beside the new R file; with a
## load that was asked earlier replacing one asked later, `oneAction` kept the first file
## listed in some runs (the reversed list found the other); with `putBack` placing only one
## layer, `putBack` found the second one lost.
## Expecting a refusal by record kind failed against the shared survey-work message.
## Expecting a two-X import to keep the later file failed at `not imported`. With
## `startJoin`'s two-X check removed, `assertTwoXRefused` fails at `the two-X import
## was not refused`.

import std/[atomics, os, sequtils, strutils, times]
import parseSEG
import viewSEG/core/[projectjobs, vibprofile, filekinds, jobs, project, projectnif, survey,
    surveystore, state]
import viewSEG/core/app/surveyrequest
import utils/[fixtures, steps, waiting]

proc header(): SpsHeader =
  SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")

proc point(kind: SpsPointKind; pt: float64): SpsPoint =
  SpsPoint(kind: kind, line: 10, point: pt, index: 1, code: "G1", easting: 100 + pt,
    northing: 200, elevation: 5, dayOfYear: -1, hour: -1, minute: -1, second: -1)

proc relation(kind: char; record: int; src: float64): SpsRelation =
  SpsRelation(recordType: kind, fieldRecord: record, recordIncrement: 1, instrumentCode: '1',
    srcLine: 1, srcPoint: src, srcIndex: 1, fromChannel: 1, toChannel: 3, channelIncrement: 1,
    rcvLine: 10, fromReceiver: 1, toReceiver: 3, rcvIndex: 1)

proc write(path: string; points: seq[SpsPoint] = @[]; relations: seq[SpsRelation] = @[]) =
  let f = SpsFile(headers: @[header()], points: points, relations: relations)
  doAssert writeSps(f, path).len == 0

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if part in e.text: return true

proc load(st: var AppState; paths: varargs[string]) =
  st.apply Command(kind: ckLoadSurvey, paths: @paths)

template keepSettled(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc surveyFiles(st: AppState): seq[string] =
  for l in st.survey.layers:
    if l.origin == loSurveyFile: result.add l.name

proc idle(st: var AppState): bool = st.settle(st.jobs.active.len == 0)

proc assertTwoXRefused(st: AppState; before: int) =
  doAssert st.log.len == before + 1 and
    st.log[before].text == "Name one relation file: a.x and b.x both hold relations",
    "the two-X import was not refused"
  doAssert not st.importing and st.jobs.active.len == 0, "the two-X import started work"
  doAssert st.surveyFiles.len == 0 and st.project.doc.survey.len == 0 and
    not (st.project.doc.hasStore or st.project.doc.hasImport),
    "the refused import changed the survey"

const SurveyBusy = "Survey work is running: try again when it ends"

proc layerOf(path: string; kinds: set[PointRole]): SurveyLayer =
  var b = initSurveyFileBuilder(path, fkSps, 1, fromUnix(0))
  for r in kinds: b.addPoint(r, 10, 1, 1, 100, 200, 5)
  b.finish()

proc main*() =
  let dir = getTempDir() / ("viewseg-oneeach-" & $getCurrentProcessId())
  createDir(dir)
  let (ax, bx, rf, sf, of1, both) = (dir / "a.x", dir / "b.x", dir / "c.r", dir / "d.s",
    dir / "e.o", dir / "both.sps")
  write(ax, relations = @[relation('X', 1, 5)])
  write(bx, relations = @[relation('X', 2, 6), relation('X', 3, 7)])
  write(rf, points = @[point(pkReceiver, 1), point(pkReceiver, 2)])
  write(sf, points = @[point(pkSource, 5), point(pkSource, 6)])
  write(of1, relations = @[relation('O', 1, 1)])
  write(both, points = @[point(pkReceiver, 1), point(pkSource, 5)])

  block twoX:
    var st = initAppState()
    st.load ax
    doAssert st.idle
    st.load bx
    doAssert st.settle(st.said("Loaded b.x") and st.jobs.active.len == 0)
    doAssert st.surveyFiles == @["b.x"], $st.surveyFiles
    doAssert st.said("It replaces a.x: one X file is loaded at a time."), $st.log.len
    doAssert st.relationLayer >= 0 and st.survey.layers[st.relationLayer].name == "b.x"
    # the same file again: replaced, said as before, nothing more
    st.load ax
    doAssert st.settle(st.said("Loaded a.x") and st.jobs.active.len == 0)
    st.load ax
    doAssert st.idle
    st.shutdown()

  block fourKinds:
    var st = initAppState()
    for p in [rf, sf, ax, of1]:
      st.load p
      doAssert st.idle
    doAssert st.surveyFiles.len == 4, $st.surveyFiles
    for l in st.survey.layers:
      if l.origin == loSurveyFile: doAssert not st.said("It replaces"), l.name
    st.shutdown()

  block sameFile:
    var st = initAppState()
    st.load rf
    doAssert st.idle
    sleep 20
    write(rf, points = @[point(pkReceiver, 1), point(pkReceiver, 2), point(pkReceiver, 3)])
    st.load rf
    doAssert st.settle(st.said("Loaded c.r (SPS R) again") and st.jobs.active.len == 0)
    doAssert st.surveyFiles == @["c.r"] and not st.said("It replaces")
    write(rf, points = @[point(pkReceiver, 1), point(pkReceiver, 2)])
    st.shutdown()

  block halfRemoved:
    # a file with R and S points, then an R file: the first goes whole, and the log says so
    var st = initAppState()
    st.load both
    doAssert st.idle
    st.load sf
    doAssert st.idle
    doAssert st.surveyFiles == @["d.s"], $st.surveyFiles # S alone replaced it as well
    doAssert st.said("It replaces both.sps: one S file"), "no S"
    doAssert st.said("both.sps held R and S: its R points went with it, and no R file is " &
      "loaded now."), "no word of the lost R points"
    st.load both
    doAssert st.idle
    doAssert st.surveyFiles == @["both.sps"], $st.surveyFiles
    st.load rf
    doAssert st.idle
    doAssert st.surveyFiles == @["c.r"], $st.surveyFiles
    doAssert st.said("It replaces both.sps: one R file"), "no R"
    doAssert st.said("its S points went with it, and no S file is loaded now."), "no S word"
    st.shutdown()

  block oneAction:
    # two X files and an R file in one action: the R file and the later X file stay
    for (first, second) in [(ax, bx), (bx, ax)]:
      var st = initAppState()
      st.load(first, rf, second)
      doAssert st.settle(st.surveyFiles.len == 2 and st.jobs.active.len == 0), $st.surveyFiles
      doAssert second.extractFilename in st.surveyFiles and first.extractFilename notin
        st.surveyFiles, $st.surveyFiles
      doAssert st.said(first.extractFilename & " is not kept") or
        st.said("It replaces " & first.extractFilename), "nothing said of " & first
      st.shutdown()

  block putBack:
    # what a layer replaced is put back as it was, in its place
    var s: Survey
    var a = layerOf("a", {prReceiver, prSource})
    let ida = s.add(a)
    a.id = ida
    let idc = s.add(layerOf("c", {}))
    var replaced: seq[SurveyLayer] = @[]
    var b = layerOf("b", {prReceiver})
    b.order = 2
    let idb = s.add(b, replaced)
    doAssert replaced.len == 1 and replaced[0].path == "a", $replaced.len
    doAssert s.find(ida) < 0 and s.find(idb) == 0 and s.find(idc) == 1
    let late = layerOf("a", {prSource})
    doAssert s.supersededBy(late) < 0 # asked at the same time (0): none is later
    var early = layerOf("z", {prReceiver})
    early.order = 1
    doAssert s.supersededBy(early) == s.find(idb)
    doAssert s.putBack(idb, move replaced).len == 0
    doAssert s.find(ida) == 0 and s.find(idb) < 0 and s.layers.len == 2

  block unlistedImport:
    # Refuse two unlisted X files alongside an R file, then retry with one X.
    let config = dir / "config"
    let job = dir & "-project" / "Old project"
    createDir(config)
    var st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[dir])
    doAssert st.keepSettled(st.inProject and st.projectOpening.len == 0)
    doAssert not st.fileList.entries.anyIt(it.path == ax or it.path == bx)
    let files = @[JoinFile(path: rf, kind: jkSps), JoinFile(path: bx, kind: jkSps)]
    let before = st.log.len
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
      JoinFile(path: ax, kind: jkSps)] & files)
    st.assertTwoXRefused(before)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: files)
    doAssert st.keepSettled(st.project.survey == srLoaded and st.project.doc.hasStore and
      not st.project.doc.hasImport), "not imported: " & st.project.surveyNote
    # (the O file made from the X records is the third file)
    doAssert st.keepSettled(st.surveyFiles.len == 3 and "b.ops" in st.surveyFiles and
      "b.x" in st.surveyFiles and "c.r" in st.surveyFiles), $st.surveyFiles
    st.flushFiles()
    doAssert "a.x" notin readFile(job / "project.nif"), "the project names the refused X file"
    st.shutdown()
    var again = initAppState()
    again.rememberFilesIn(config)
    again.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert again.keepSettled(again.inProject and again.project.survey == srLoaded and
      again.surveyFiles.len == 3), $again.surveyFiles
    doAssert again.project.doc.survey.len == 3, "the project names " &
      $again.project.doc.survey.len & " files"
    doAssert "b.x" in again.surveyFiles and "c.r" in again.surveyFiles and
      "a.x" notin again.surveyFiles, $again.surveyFiles
    again.shutdown()

  block refusedDuringImport:
    # An import blocks other survey loads. Both kinds can load after it ends.
    withFixtures fx:
      let sv = fx.surveySps()
      let seg = fx.stationsSegd()
      let big = fx.dir / "e.x"
      write(big, relations = @[relation('X', 1, 5), relation('X', 2, 6)])
      let extra = fx.dir / "extra.ops"
      write(extra, relations = @[relation('O', 1, 1)])
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: seg)
      st.apply Command(kind: ckBrowse, paths: @[fx.dir])
      doAssert st.settle(st.sessions.len == 1 and not st.fileList.scanning and
        st.survey.findTraces(st.sessions[0].id) >= 0)
      let files = @[JoinFile(path: sv.s, kind: jkSps), JoinFile(path: sv.r, kind: jkSps),
        JoinFile(path: sv.x, kind: jkSps)]
      for cancel in [false, true]:
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files)
        for path in [big, extra]:
          let before = st.log.len
          st.load path
          doAssert not st.surveyLoading(path), path & " was taken up during the import"
          doAssert st.log.len > before and st.log[st.log.len - 1].text == SurveyBusy,
            "no survey-work refusal for " & path
        if cancel:
          doAssert st.jobs.cancel(st.joinUnderWay.job) # Import survey's Cancel button
        doAssert st.settle(not st.importing and st.jobs.active.len == 0)
        st.load(big, extra)
        doAssert st.settle("e.x" in st.surveyFiles and "extra.ops" in st.surveyFiles and
          st.jobs.active.len == 0), "the X and O files did not load after the import"
        doAssert "survey.x" notin st.surveyFiles
        st.apply Command(kind: ckClearSurvey)
        discard st.settle(st.surveyFiles.len == 0)
      st.shutdown()

  block loadRefusesImport:
    # A survey file already being read blocks an import until that read ends.
    withFixtures fx:
      let sv = fx.surveySps()
      let seg = fx.stationsSegd()
      let extra = fx.dir / "e.x"
      write(extra, relations = @[relation('X', 1, 5)])
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: seg)
      doAssert st.settle(st.sessions.len == 1 and st.survey.findTraces(st.sessions[0].id) >= 0)
      let request = Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
        JoinFile(path: sv.s, kind: jkSps), JoinFile(path: sv.r, kind: jkSps),
        JoinFile(path: sv.x, kind: jkSps)])
      st.load extra
      st.apply request
      doAssert st.said(SurveyBusy) and not st.importing, "the running load did not refuse import"
      doAssert st.idle
      doAssert "e.x" in st.surveyFiles and "survey.x" notin st.surveyFiles, $st.surveyFiles
      st.apply request
      doAssert st.settle("survey.x" in st.surveyFiles and not st.importing and
        st.jobs.active.len == 0)
      doAssert "e.x" notin st.surveyFiles
      st.shutdown()

  block listedImport:
    # Refuse two X files even when both appear in the file list.
    let config = dir / "config2"
    createDir(config)
    let job = dir & "-project" / "Import two"
    var st = initAppState()
    st.rememberFilesIn(config)
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[dir])
    doAssert st.keepSettled(st.inProject and st.projectOpening.len == 0)
    st.apply Command(kind: ckBrowse, paths: @[dir])
    doAssert st.keepSettled(not st.fileList.scanning and
      st.fileList.entries.anyIt(it.path == ax) and st.fileList.entries.anyIt(it.path == bx))
    let xFile = JoinFile(path: bx, kind: jkSps)
    let before = st.log.len
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
      JoinFile(path: ax, kind: jkSps), xFile])
    st.assertTwoXRefused(before)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[xFile])
    doAssert st.keepSettled(st.project.survey == srLoaded and st.project.doc.hasStore and
      not st.project.doc.hasImport), "not imported: " & st.project.surveyNote
    # (and the O file made from it)
    doAssert st.keepSettled(st.surveyFiles == @["b.x", "b.ops"]), $st.surveyFiles
    doAssert st.keepSettled(st.project.doc.survey.len == 2), "the project keeps " &
      $st.project.doc.survey.len & " files"
    st.shutdown()

  block autoMatchRefusesLoad:
    # The project's own match also holds the survey operation until it ends.
    withFixtures fx:
      let sv = fx.surveySps()
      let seg = fx.stationsSegd()
      let config = fx.dir / "config"
      createDir(config)
      let job = dir & "-project" / "Auto"
      installSteps()
      var st = initAppState()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[fx.dir])
      doAssert st.keepSettled(st.inProject and st.projectOpening.len == 0)
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: sv.s, kind: jkSps), JoinFile(path: sv.r, kind: jkSps),
        JoinFile(path: sv.x, kind: jkSps)])
      doAssert st.keepSettled(st.project.survey == srLoaded and st.project.doc.hasStore and
        not st.project.doc.hasImport)
      st.flushFiles()
      st.shutdown()
      var again = initAppState()
      again.rememberFilesIn(config)
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.keepSettled(again.inProject and again.project.survey == srLoaded)
      holdStep("matching the traces")
      again.apply Command(kind: ckShowFile, panel: MainPanel, path: seg)
      doAssert again.keepSettled(again.importing), "the automatic match did not start"
      let extra = fx.dir / "extra.x"
      write(extra, relations = @[relation('X', 1, 5)])
      again.load extra
      doAssert not again.surveyLoading(extra) and again.said(SurveyBusy)
      releaseStep("matching the traces")
      doAssert again.keepSettled(not again.importing and again.jobs.active.len == 0)
      again.load extra
      doAssert again.settle("extra.x" in again.surveyFiles and again.jobs.active.len == 0)
      again.shutdown()

  block oldProjectStore:
    # a project whose store holds two X files (as an earlier build allowed): it opens with
    # the last, the first is neither on the map nor in the geometry the matching uses, one
    # message says so, and the next save writes the store without it
    for planted in [false, true]:
      let config = dir / ("config3" & $planted)
      createDir(config)
      let job = dir & "-project" / ("Old store" & $planted)
      var st = initAppState()
      st.rememberFilesIn(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[dir])
      doAssert st.keepSettled(st.inProject and st.projectOpening.len == 0)
      st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
        JoinFile(path: ax, kind: jkSps)])
      doAssert st.keepSettled(st.project.survey == srLoaded and st.project.doc.hasStore and
        not st.project.doc.hasImport), "not imported: " & st.project.surveyNote
      st.flushFiles()
      st.shutdown()
      # the second X file, written into the store as the earlier build wrote it
      var problems: seq[string] = @[]
      var doc = readProject(readFile(job / "project.nif"), "project.nif", problems)
      doc.survey.keepItIf(not it.copy.endsWith(".ops")) # (the O file made from the X records)
      doAssert doc.survey.len == 1, $doc.survey.len
      var second = doc.survey[0]
      let outside = dir / ("outside" & $planted)
      if planted:
        # the unused entry is named through a planted link to a file outside the project
        createDir(outside / "sub")
        copyFile(ax, outside / "x")
        copyFile(ax, job / "survey" / "files" / "x") # (where a path made plain finds it)
        createSymlink(outside / "sub", job / "survey" / "files" / "a")
        doc.survey[0].copy = "survey/files/a/../x"
      second.copy = "survey/files/b.x"
      copyFile(bx, job / "survey" / "files" / "b.x")
      doc.survey.add second
      var info = StoreInfo()
      let copies = doc.survey
      let at = addr info
      block:
        let jobs = initJobs()
        let id = jobs.submit(JobSpec(title: "store", lane: jlBackground),
          proc (ctx: JobContext) {.gcsafe.} =
          {.cast(gcsafe).}: at[] = writeStore(job, copies,
            copies.mapIt(initSurveyFileSpec(job / it.copy)), ctx))
        doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed, jsCancelled})
        doAssert jobs.info(id).get.state == jsDone, $jobs.info(id)
      doc.store = info
      writeFile(job / "project.nif", projectDocument(doc))
      var again = initAppState()
      again.rememberFilesIn(config)
      let reads0 = storeReads.load
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.keepSettled(again.inProject and again.project.survey == srLoaded and
        again.surveyFiles.filterIt(not it.endsWith(".ops")).len == 1), $again.surveyFiles
      doAssert "b.x" in again.surveyFiles and "a.x" notin again.surveyFiles,
        $again.surveyFiles # (and the O file the project makes of its X file)
      doAssert again.said("is no longer used and will not be kept when the project is " &
        "next saved"), "not said"
      doAssert not again.said("It replaces a.x"), "the unused file was loaded"
      doAssert storeReads.load - reads0 == 1, "the store was read " & $(storeReads.load - reads0) &
        " times by the open"
      doAssert again.said(", 2 X records, "), "the geometry holds more than b.x's two X records"
      doAssert (if planted: "a/../x" else: "survey/files/a.x") in readFile(job / "project.nif"),
        "the open rewrote the project"
      let before = toSeq(walkFiles(job / "survey" / "files" / "*"))
      # an ordinary change: the document and the store lose the unused file
      again.apply Command(kind: ckVibProfile, origin: coWindow,
        vibProfile: VibQcProfile(harmonics: 7))
      doAssert again.keepSettled(again.project.survey == srLoaded and
        again.project.doc.survey.filterIt(not it.copy.endsWith(".ops")).len == 1),
        "the unused file stays: " &
            $again.project.doc.survey.len
      doAssert again.project.doc.store.relations == 2, "the store still holds a.x: " &
        $again.project.doc.store
      again.flushFiles()
      doAssert "survey/files/a.x" notin readFile(job / "project.nif")
      if planted:
        doAssert fileExists(outside / "x"), "a file outside the project was removed"
        # (the document reader already drops such a name; the removal refuses it as well)
        doAssert ownCopy(job, "survey/files/a/../x").path.len == 0
        doAssert ownCopy(job, "survey/files/a/../x").why.len > 0
        doAssert ownCopy(job, "survey/files/x").path == job / "survey" / "files" / "x"
        doAssert ownCopy(job, "survey/files/a").path.len > 0, "the link itself may go"
      else:
        doAssert not fileExists(job / "survey" / "files" / "a.x"), "the unused copy stays"
        var gone: seq[string] = @[]
        for f in before:
          if not fileExists(f): gone.add f.extractFilename
        doAssert gone == @["a.x"], "removed: " & $gone
      doAssert fileExists(job / "survey" / "files" / "b.x")
      again.shutdown()

  when defined(windows):
    removeDirLinks(dir & "-project") # (Windows' removeDir refuses a link to a folder)
  removeDir(dir)
  removeDir(dir & "-project")
  echo "toneeach: ok"

when isMainModule:
  main()
