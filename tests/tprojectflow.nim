## A project in `core`, without a window (docs/project.md), on synthetic
## SEG-D records and an SPS survey (S, R, X; the project makes its O file, a fourth survey
## file):
##
## - New project with its data folder: a kill made, the survey imported into
##   it (its files copied in, `survey.bin` written), the plot's filters and a
##   display preset kept in it, the run ended;
## - opened again in a new run: the survey is on the map and the file opened
##   is matched to it **without the import and without a survey file read**
##   (the file system's calls counted: no copy opened, each original opened
##   once for its first and last 64 KiB, to see whether it changed), its kill back, its filters and
##   preset back; the data folder's names and times unchanged;
## - a second program opening it meanwhile has it read-only and writes
##   nothing into it;
## - an original that changed (an S file that grew) is said and offered, not
##   taken; "Update from the original" copies it again and the map has the
##   new source; an original gone is no problem: the copy stands for it;
## - Close project: the user's presets and filters are back, and what is
##   remembered without a project is the program's own again;
## - a folder that holds a project.nif, listed as a folder (the Files
##   window, a drop, the command line), opens the project; a data folder
##   never does;
## - two projects made by New project carry two different ids, each 32
##   lower-case hexadecimal digits, and project.nif reads back with it;
## - the open job fetches the project folder's records copy into the key folder of the
##   configuration folder (`fetchTests`), called directly with a temporary configuration
##   folder: fetched with its stamp and the same bytes; no copy is its own answer; no id
##   fetches and makes nothing; a copy that fails to read half way, that changes while it is
##   read, or that has a `-wal` beside it leaves no fetched file and the folder as it was;
##   its stale temporary copies are removed only when the lock is ours and only plain files
##   of that name; a project another program holds is read and left alone; the other keys of
##   the id are listed (at most `MaxOtherKeys`); without a link nothing is done.
##
## Seen to fail: with `followProject` not called after the drained inbox,
## "the file was not matched to the project's survey"; with the survey made
## again from the copies instead of `survey.bin` at open, "the survey is not
## on the map: 0" (the copies' new store, not their layers). In `fetchTests`: with the
## copy of the bytes skipped, "not fetched with the same bytes"; with the stamp taken
## once, not after the copy, "the changed copy was fetched"; with the fetched file left
## after a failure, "a failed fetch left"; with the removal also for a lock not ours,
## "removed with the lock another program's"; with every `.tmp` name removed, "a file that is
## not a temporary copy was removed"; with the other keys' listing unbounded, "listed 20".
## With the kill sent while the shown file is still being checked, it is ignored once ("its edits
## wait") and "the kill is not back".
import std/[algorithm, atomics, os, sequtils, strutils, times]
when not defined(windows):
  from std/posix import mkfifo
import parseSEG
import viewSEG/core/[diskio, filesystem, inbox, jobs, project, projectjobs, projectnif, state]
import viewSEG/core/records/[storeprotocol, storethread, travelnames]
import utils/[fixtures, waiting]

var surveyOpens, originalOpens: Atomic[int]
var watched: string ## the survey files' names opened are counted
var copies: string ## the project's copies of them

proc countOpens(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foOpen and watched.len > 0 and path.extractFilename in watched.split(';'):
      if path.startsWith(copies): surveyOpens.atomicInc
      else: originalOpens.atomicInc

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc showFile(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path
  doAssert st.settle(not st.editsChecking(path)), "stayed being checked: " & path

proc surveyLayers(st: AppState): int =
  for l in st.survey.layers:
    if l.origin == loSurveyFile: inc result

proc listing(dir: string): seq[(string, Time)] =
  for kind, p in walkDir(dir): result.add (p, getLastModificationTime(p))

const IgnoredHere = [OwnerName, LockName, "vendormaps"] ## what any writable open makes or tends

proc tree(dir: string): seq[string] =
  ## Every name under `dir` with its size and time, but what a writable open makes itself.
  for p in walkDirRec(dir, yieldFilter = {pcFile, pcDir, pcLinkToFile, pcLinkToDir}):
    let rel = p.relativePath(dir)
    if rel.split(DirSep)[0] notin IgnoredHere:
      let info = getFileInfo(p, followSymlink = false) # (a pipe is never opened)
      result.add rel & ":" & $info.kind & ":" & $info.size & ":" &
        $info.lastWriteTime.toUnixFloat
  result.sort

proc filesIn(dir: string): seq[string] =
  ## The files under `dir` (none when it is not there), without the empty folders.
  for p in walkDirRec(dir): result.add p

proc makeProjectFolder(dir, id: string) =
  createDir(dir)
  writeFile(dir / "project.nif", projectDocument(ProjectDoc(id: id, name: "fetch test")))

var disk: DiskIo ## the disk thread the open jobs of `fetchTests` flush

proc opened(dir: string; link: StoreLink; config: string; writes = true): ProjectNews =
  ## The open job, run on the job system and its news; its lock let go again.
  var box = initInbox()
  var jobs = initJobs()
  try:
    let id = jobs.submit(JobSpec(title: "Open", lane: jlInteractive),
      openProjectWork(dir, box.poster, false, NewProject(), (if writes: addr disk else: nil), link,
        config))
    doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsFailed}), "the open did not end"
    var msgs: seq[Msg]
    box.drainInto(msgs)
    doAssert msgs.len == 1 and msgs[0].kind == mkProject, "the open posted " & $msgs.len
    result = msgs[0].news
  finally:
    jobs.stop()
  if result.lock.locked: fs.unlock(result.lock)

var firstRead: Atomic[int]
var failAt: Atomic[int] ## the read (counted from 1) of the folder copy that fails; 0 for none
var touchOn: Atomic[bool]

proc fetchHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foRead and path.extractFilename == "records.vsdb" and
        "incoming" notin path:
      let n = firstRead.fetchAdd(1) + 1
      if failAt.load == n: raise newException(OSError, "the drive dropped")
      if touchOn.load and n == 1:
        setLastModificationTime(path, getTime() + initDuration(seconds = 5))

var vanish: string ## the folder `vanishHook` moves away when it is listed

proc vanishHook(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  {.cast(gcsafe).}:
    if op == foList and vanish.len > 0 and path == vanish:
      try: moveDir(vanish, vanish & ".away")
      except IOError as e: raise newException(OSError, e.msg)
      vanish = ""

proc fetchTests(root: string) =
  createDir(root)
  var box = initInbox()
  var th = newStoreThread(box.poster)
  disk = newDiskIo(box.poster)
  let link = th.link
  let me = getCurrentProcessId()
  let bytes = "folder copy\n".repeat(20_000) # more than one read of the copy
  var n = 0
  template fresh(name: string; id: string) =
    inc n
    let dir {.inject.} = root / name
    let config {.inject.} = root / ("config" & $n)
    makeProjectFolder(dir, id)
  try:
    block fetched:
      let id = "0123456789abcdef0123456789abcdef"
      fresh("p1", id)
      writeFile(dir / "records.vsdb", bytes)
      let before = tree(dir)
      let key = projectKey(id, canonicalFolder(fs.expandFilename(dir)))
      let keyDir = localDir(config, key)
      createDir(keyDir)
      writeFile(keyDir / incomingName(me), "an earlier fetch of this process")
      writeFile(keyDir / incomingName(me + 1), "another running program's")
      let news = opened(dir, link, config)
      doAssert news.failure.len == 0, news.failure
      doAssert news.fetch == ftFetched, $news.fetch & ": " & news.fetchWhy
      doAssert news.key == key and news.fetchPath == keyDir / incomingName(me), news.fetchPath
      doAssert readFile(news.fetchPath) == bytes, "not fetched with the same bytes"
      doAssert news.fetchStamp == copyStamp(dir / "records.vsdb") and news.fetchStamp.len > 0
      doAssert readFile(keyDir / incomingName(me + 1)) == "another running program's",
        "another process's fetch was touched"
      doAssert tree(dir) == before, "the project folder changed"
      doAssert news.tempsRemoved.len == 0

    block noCopy:
      fresh("p2", "11111111111111111111111111111111")
      let before = tree(dir)
      let news = opened(dir, link, config)
      doAssert news.fetch == ftNoCopy and news.fetchWhy.len == 0, $news.fetch
      doAssert news.key.len > 0 and not dirExists(config), "a folder was made for no copy"
      doAssert tree(dir) == before

    block noId:
      fresh("p3", "")
      writeFile(dir / "records.vsdb", bytes)
      let before = tree(dir)
      let news = opened(dir, link, config)
      doAssert news.fetch == ftNoId and "no id" in news.fetchWhy, $news.fetch
      doAssert news.key == "" and not dirExists(config), "something was made without an id"
      doAssert tree(dir) == before

    block failedHalfWay:
      fresh("p4", "22222222222222222222222222222222")
      writeFile(dir / "records.vsdb", bytes)
      let before = tree(dir)
      firstRead.store(0)
      failAt.store(2)
      setFsHook(fetchHook)
      let news = opened(dir, link, config)
      setFsHook(nil)
      failAt.store(0)
      doAssert news.fetch == ftFailed and "dropped" in news.fetchWhy, $news.fetch
      doAssert filesIn(config).len == 0 and news.fetchPath == "", "a failed fetch left " & $filesIn(config)
      doAssert tree(dir) == before

    block changedWhileRead:
      fresh("p5", "33333333333333333333333333333333")
      writeFile(dir / "records.vsdb", bytes)
      let before = tree(dir).filterIt(not it.startsWith("records.vsdb"))
      firstRead.store(0)
      touchOn.store(true)
      setFsHook(fetchHook)
      let news = opened(dir, link, config)
      setFsHook(nil)
      touchOn.store(false)
      doAssert news.fetch == ftFailed and "changed" in news.fetchWhy,
        $news.fetch & news.fetchWhy
      doAssert filesIn(config).len == 0, "the changed copy was fetched: " & $filesIn(config)
      doAssert readFile(dir / "records.vsdb") == bytes
      doAssert tree(dir).filterIt(not it.startsWith("records.vsdb")) == before

    block walBeside:
      fresh("p6", "44444444444444444444444444444444")
      writeFile(dir / "records.vsdb", bytes)
      writeFile(dir / "records.vsdb-wal", "frames")
      let before = tree(dir)
      let news = opened(dir, link, config)
      doAssert news.fetch == ftFailed and news.fetchWhy.len > 0, $news.fetch
      doAssert filesIn(config).len == 0, "a fetch was made beside a journal: " & $filesIn(config)
      doAssert tree(dir) == before, "the folder was touched"

    when not defined(windows): # (a folder holding an open lock is not renamed there)
      block missingFolder:
        # the folder goes once the open holds its lock (the hook moves it when the open lists it)
        fresh("p10", "55555555555555555555555555555555")
        writeFile(dir / "records.vsdb", bytes)
        vanish = dir
        setFsHook(vanishHook)
        let news = opened(dir, link, config)
        setFsHook(nil)
        vanish = ""
        doAssert dirExists(dir & ".away"), "the hook did not move the folder"
        doAssert news.fetch == ftFailed and "not there" in news.fetchWhy,
          $news.fetch & news.fetchWhy
        doAssert not dirExists(config), "a folder was made for a project folder that is gone"

    block temporaries:
      let id = "66666666666666666666666666666666"
      fresh("p7", id)
      writeFile(dir / "records.vsdb", bytes)
      let stale = @["records.vsdb.123.tmp", "records.vsdb.456.2.tmp"]
      let keep = @["records.vsdb.tmp", "records.vsdb.abc.tmp", "records.vsdb.123.tmp.bak",
        "records.vsdb.1.2.3.tmp", "records.vsdb.12.10.tmp", "records.vsdb.12.0.tmp", "notes.tmp", "project.nif.9.tmp"]
      for f in stale & keep: writeFile(dir / f, "x")
      createDir(dir / "records.vsdb.77.tmp")
      writeFile(dir / "records.vsdb.77.tmp" / "inner.tmp", "x")
      writeFile(dir / "target.dat", "x")
      var posixKeep: seq[string] = @[]
      when not defined(windows):
        createSymlink(dir / "target.dat", dir / "records.vsdb.88.tmp")
        doAssert mkfifo(cstring(dir / "records.vsdb.55.tmp"), 0o600) == 0, "no pipe made"
        writeFile(dir / "field.sgy", "seismic")
        createHardlink(dir / "field.sgy", dir / "records.vsdb.66.tmp")
        posixKeep = @["records.vsdb.88.tmp", "records.vsdb.55.tmp", "records.vsdb.66.tmp",
          "field.sgy"]
      let before = tree(dir)
      # a project another program holds: read and left alone, the copy still fetched
      var other = fs.lockFile(dir / LockName, initDuration())
      doAssert other.locked
      let held = opened(dir, link, config)
      fs.unlock(other)
      doAssert held.fetch == ftFetched, $held.fetch & held.fetchWhy
      doAssert held.tempsRemoved.len == 0 and tree(dir) == before,
        "removed with the lock another program's"
      # no disk thread given: its flush is what orders the removal, so nothing is removed
      let bare = opened(dir, link, config, writes = false)
      doAssert bare.tempsRemoved.len == 0 and tree(dir) == before,
        "removed with no disk thread given"
      # ours
      let mine = opened(dir, link, config)
      doAssert mine.tempsRemoved.sorted == stale, $mine.tempsRemoved
      let left = tree(dir).mapIt(it.split(':')[0].replace(DirSep, '/')) # names as written below
      for f in stale: doAssert f notin left, f
      for f in keep & posixKeep & @["records.vsdb.77.tmp", "target.dat", "records.vsdb",
          "records.vsdb.77.tmp/inner.tmp"]:
        doAssert f in left, "a file that is not a temporary copy was removed: " & f
      doAssert readFile(dir / "records.vsdb") == bytes
      # a project of a later version is read only: nothing removed even with the lock
      writeFile(dir / "records.vsdb.999.tmp", "x")
      let current = "(version " & $ProjectVersion & ")"
      let text = readFile(dir / "project.nif")
      doAssert current in text, "the document's version is not written as expected"
      writeFile(dir / "project.nif", text.replace(current, "(version " & $(ProjectVersion + 1) & ")"))
      let later = opened(dir, link, config)
      doAssert later.failure.len == 0 and later.doc.version > ProjectVersion, later.failure
      doAssert later.tempsRemoved.len == 0 and fileExists(dir / "records.vsdb.999.tmp"),
        "a later version's folder was cleaned"

    block otherKeys:
      let id = "77777777777777777777777777777777"
      fresh("p8", id)
      writeFile(dir / "records.vsdb", bytes)
      let key = projectKey(id, canonicalFolder(fs.expandFilename(dir)))
      let projects = config / "records" / "projects"
      createDir(projects / key)
      for k in ["a", "b"]: createDir(projects / (id & "-" & k.repeat(16)))
      createDir(projects / ("88888888888888888888888888888888-" & "c".repeat(16)))
      writeFile(projects / (id & "-" & "d".repeat(16)), "a file, not a key folder")
      let news = opened(dir, link, config)
      doAssert news.otherKeys.sorted == @[id & "-" & "a".repeat(16), id & "-" & "b".repeat(16)],
        $news.otherKeys
      for k in 0 ..< 20: createDir(projects / (id & "-" & intToStr(k, 16)))
      let many = opened(dir, link, config)
      doAssert many.otherKeys.len == MaxOtherKeys, "listed " & $many.otherKeys.len
      doAssert key notin many.otherKeys

    block fenceNotAnswered:
      # the records thread has stopped: it cannot confirm that what was handed it is done
      var gone = newStoreThread(box.poster)
      let dead = gone.link
      gone.stop()
      fresh("p11", "abababababababababababababababab")
      writeFile(dir / "records.vsdb", bytes)
      let before = tree(dir)
      let news = opened(dir, dead, config)
      doAssert news.fetch == ftFailed and "records thread" in news.fetchWhy,
        $news.fetch & news.fetchWhy
      doAssert news.fetchPath == "" and not dirExists(config), "something was made unfenced"
      doAssert tree(dir) == before

    block withoutLink:
      fresh("p9", "99999999999999999999999999999999")
      writeFile(dir / "records.vsdb", bytes)
      writeFile(dir / "records.vsdb.5.tmp", "x")
      let before = tree(dir)
      for news in [opened(dir, StoreLink(), config), opened(dir, link, "")]:
        doAssert news.failure.len == 0 and news.fetch == ftNotAsked, $news.fetch
        doAssert news.key == "" and news.tempsRemoved.len == 0 and news.otherKeys.len == 0
      doAssert not dirExists(config) and tree(dir) == before
  finally:
    setFsHook(nil)
    th.stop()
    disk.stop()
    removeDir(root)

proc main*() =

  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let record = field / "stations-only.sgd"
    moveFile(fx.stationsSegd(), record)
    let survey = fx.surveySps()
    let job = fx.dir / "Job 7"
    let config = fx.dir / "config"
    let before = listing(field)
    var joined: TraceKeys
    block made:
      var st = start(config)
      st.showFile(record)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field],
        takePresets: true)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
      doAssert fileExists(job / "project.nif") and st.project.doc.data.len == 1
      doAssert st.project.doc.data[0].path == "../field", $st.project.doc.data
      doAssert not st.project.readOnly, st.project.whyReadOnly
      doAssert st.sessions.len == 1, "New project keeps the files open"
      doAssert st.settle(not st.editsChecking(record)), "the file stayed being checked"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 3], on: true)
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: @[
        JoinFile(path: survey.s, kind: jkSps), JoinFile(path: survey.r, kind: jkSps),
        JoinFile(path: survey.x, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > before and not st.importing)
      doAssert st.joinReport.outcome == joJoined, $st.joinReport.words
      doAssert st.settle(st.project.survey == srLoaded and st.project.doc.hasStore and
        st.project.doc.survey.len == 4 and not st.oFileRunning),
        "the survey and its O file were not kept: " & $st.project.survey & " " &
        st.project.surveyNote
      for p in [survey.s, survey.r, survey.x]:
        doAssert fileExists(job / "survey" / "files" / p.extractFilename), p
      doAssert st.project.doc.survey[0].original.absolute == survey.s
      joined = st.sessions[0].file.index.keys[5]
      # the project's filters and a preset of its own
      var pr = st.panel(MainPanel).layers[0].processing
      pr.band = pbBandPass
      pr.f3 = 44
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: pr)
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Job look")
      doAssert st.keptSettings.displayPresets.allIt(it.name != "Job look"),
        "the project's preset went into the user's settings"
      doAssert st.keptSettings.plot.processing.f3 != 44, "the project's filters went into the user's"
      st.flushFiles()
      st.shutdown()
    let text = readFile(job / "project.nif")
    doAssert "(f3 44.0)" in text and "\"Job look\"" in text and "survey.s" in text, text

    block reopened:
      watched = "survey.s;survey.r;survey.x"
      copies = job / "survey"
      surveyOpens.store(0)
      originalOpens.store(0)
      setFsHook(countOpens)
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job / "project.nif")
      doAssert st.settle(st.inProject and st.project.survey == srLoaded), "the project's survey " &
        "did not come: " & $st.project.survey & " " & st.project.surveyNote
      doAssert st.surveyLayers == 4, "the survey and its O file are not on the map: " &
        $st.surveyLayers
      doAssert st.settings.plot.processing.f3 == 44, "the project's filters are not back"
      doAssert st.settings.displayPresets.anyIt(it.name == "Job look"), "its preset is not back"
      st.showFile(record)
      doAssert st.settle(st.joinedOf(st.sessions[0].id) >= 0 and not st.importing),
        "the file was not matched to the project's survey"
      let k = st.sessions[0].file.index.keys[5]
      doAssert k.rcvX == joined.rcvX and k.srcX == joined.srcX and
        k.rcvX != 0, "the keys are not joined as before: " & $k.rcvX
      doAssert st.settle(st.editsOf(0).has(teKilled, 3)), "the kill is not back"
      doAssert surveyOpens.load == 0, "a survey file was opened: " & $surveyOpens.load
      # each original looked at once, for its first and last 64 KiB (has it changed?)
      doAssert originalOpens.load == 3, "the originals were opened " & $originalOpens.load &
        " times"
      echo "tprojectflow: restored in ", st.project.restoreMs, " ms; ", st.joinReport.words[0]
      # a second program meanwhile: read-only
      var other = start(config)
      other.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert other.settle(other.inProject), "the second program did not open it"
      doAssert other.project.readOnly and "has it open" in other.project.whyReadOnly,
        other.project.whyReadOnly
      let doc = readFile(job / "project.nif")
      other.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paDelete,
        presetName: "Job look")
      other.flushFiles()
      doAssert readFile(job / "project.nif") == doc, "the read-only program wrote the project"
      other.shutdown()
      setFsHook(nil)
      st.shutdown()
    doAssert listing(field) == before, "the data folder changed"

    block changedOriginal:
      var sf = readSps(survey.s)
      var p = sf.points[^1]
      p.point += 1
      p.pointName = ""
      p.easting += 50
      sf.points.add p
      sf.order.setLen 0
      sleep 20 # a later modification time
      doAssert writeSps(sf, survey.s).len == 0
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject and st.project.survey == srLoaded)
      doAssert st.project.originals[0].state == osChanged and st.project.offer,
        $st.project.originals
      let sources = st.project.doc.store.sources
      doAssert sources == Shots, "the change was taken without asking"
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.project.survey == srLoaded and st.project.doc.store.sources == Shots + 1),
        "the update did not come: " & $st.project.doc.store.sources
      doAssert st.settle(st.project.originals[0].state == osAsCopied and not st.project.offer)
      # an original gone: the copy stands for it, nothing to update
      removeFile(survey.r)
      st.shutdown()
      var again = start(config)
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject and again.project.survey == srLoaded)
      doAssert again.project.originals[1].state == osNotFound and not again.project.offer
      doAssert again.settle(again.surveyLayers == 4 and not again.oFileRunning)
      # Close project: back to the user's own
      again.apply Command(kind: ckCloseProject)
      doAssert not again.inProject
      doAssert again.settings.displayPresets.allIt(it.name != "Job look")
      doAssert again.settings.plot.processing.f3 != 44 and again.sessions.len == 0
      again.shutdown()

    block listedAsFolder:
      var st = start(config)
      st.apply Command(kind: ckBrowse, paths: @[job])
      doAssert st.settle(st.inProject), "the project's folder listed did not open the project"
      st.shutdown()
      var data = start(config)
      data.apply Command(kind: ckBrowse, paths: @[field])
      doAssert data.settle(not data.fileList.scanning and data.fileList.entries.len == 1)
      doAssert not data.inProject and data.projectOpening.len == 0, "a data folder opened a project"
      data.shutdown()

    block madeIds:
      # Two projects made by New project: each id is 32 lower-case hex digits, and the two differ.
      var ids: array[2, string]
      for k, name in ["Job 8", "Job 9"]:
        var st = start(config)
        st.apply Command(kind: ckNewProject, projectPath: fx.dir / name, dataFolders: @[field],
          takePresets: true)
        doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project was not made"
        st.flushFiles()
        st.shutdown()
        var problems: seq[string]
        let back = readProject(readFile(fx.dir / name / "project.nif"), "project.nif", problems)
        doAssert problems.len == 0, $problems
        doAssert back.id.len == 32 and back.id.allCharsInSet({'0' .. '9', 'a' .. 'f'}), back.id
        ids[k] = back.id
      doAssert ids[0] != ids[1], "two made projects have the same id: " & ids[0]
  fetchTests(getTempDir() / ("tprojectflow-fetch-" & $getCurrentProcessId()))
  echo "tprojectflow: done"

when isMainModule:
  main()
