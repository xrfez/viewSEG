## A survey file kept in the project is read back as the kind its bytes were told at the
## import, whatever its name: a SEG P1 file named `renamed.s` and an SPS file named
## `shots.p1`, each imported with the import window's guess by the name (SPS for `.s`,
## SEG P1 for `.p1`).
##
## - Imported with no seismic file open: its six sources are on the map, the project keeps
##   it as the kind its bytes are, and the project reopened (restored from survey.bin) shows
##   the six again. So does the store made again from the copy when survey.bin is missing,
##   an Update from a changed original, an import cut short and taken up at the next open,
##   an import with a seismic file open, and a new project that takes the file from the map.
## - An original that now holds the other kind is refused by Update, in words that name both
##   kinds, which leaves the store as it was; a copy whose bytes are now the other kind is
##   read as that kind when the store is made from it again.
##
## Not on Windows: placing land.p1's latitude and longitude needs nimProjStatic, built for
## Windows only with zig.
##
## Seen to fail: with `keepImport` keeping the window's guess (the kind not taken from the
## map's layer), "not kept: ... the copy survey/files/renamed.s holds SEG P1 records but the
## project keeps it as SPS"; with that and the kind check in `writeStore` both removed (the
## code before), "renamed.s was kept as SPS (imported)" (its store held no source); with
## the check alone removed, "the original of the other kind was not refused".
## All six orders of R, S and X keep every file, including an X imported first.
## A path put on the map with the other kind's bytes, then rewritten with its own and
## imported (with and without a seismic file open), is kept as the kind of its bytes at the
## import. Seen to fail with the keep taking the kind it is handed (the map layer's, as
## before): "the copy survey/files/renamed.s holds SEG P1 records but the project keeps it as
## SPS".
## A project made by an older build that kept the file as its name's kind (project.nif and
## survey.bin) while survey.bin recorded its bytes as the other is made again from the copy
## at the reopen, as the kind of its bytes; with the copy gone, the survey is not opened and
## an error names the file. Seen to fail with the restore's check of the two kinds removed
## (opened as loaded, nothing made again), and with the rebuild keeping a copy's recorded
## kind (the survey did not come back).
## An original of S and R records imported again with S records only replaces its older
## entry (no receivers stay); seen to fail with the entry matched by its copy's path alone:
## "the older entry was kept beside the new". A copy rewritten as the other kind and imported
## from the survey folder is kept as its bytes; seen to fail with the copy's recorded kind
## kept: "holds SPS records but the project keeps it as SEG P1". The original imported again
## into a project of an older build is kept as its bytes, in one entry.
## A SEG P1 file (named `renamed.s` or `land.p1`) imported after or before land's R file
## keeps the R copy and its 96 receivers, also after a reopen; of S and P1 the later one
## supplies the sources. Seen to fail with the SEG P1 arm of `surveyCopyKinds` removed (a P1
## file then supplied no kind, so the import replaced every copy): "land.r" was gone.
## Without the record check a fragment replaced the good copy and an empty copy
## rebuilt a survey with no points.
## A file already on the map, rewritten, then imported (no seismic file, and with one)
## shows the new records at once: an S file of 6 sources cut to 2, an R file, an X
## file, and an S file rewritten as SEG P1. Import replaces even an unchanged layer.
## An ordinary load and a rematch can keep the layer. The rematch still reads the
## point file to match the traces. Without restricting layer reuse to a rematch,
## importing before the list refreshed still showed 6 sources in both modes.
## Without excluding failed loads, a deleted land.s was reported as imported and sent
## for copying. Without failing an empty import in either mode, the report still
## said it succeeded. With a seismic file open, stopping at the first missing input
## also left land.r out of the project.
## An unread original leaves the map. The report and Messages describe the copy left
## after the keep, with the counts its restored layer shows. Before waiting for the keep,
## other.s replaced all six sources or left just receivers, yet the report claimed the
## old sources. Deleting land.r during copying left the map without the six saved sources.
## With the kept copies forgotten before checking for cancellation, the next rematch
## lost its source attribution. Without waiting for the project to finish, the load
## said the R points went with the old layer even though 96 receivers were restored.
## A two-kind both.s the project never kept, replaced by other.s, says its R points went
## with it (map and store lose them); seen to fail with that warning skipped for every
## project import: "cpNarrow rfMissing not kept beside 1: loaded". With the warning said
## of a kept both.s too: "loss said of a kept file".
## A keep that fails ends the import's report with its failure, as Messages does; a failed
## first keep leaves no survey (failed, nothing on the map) and says to import the survey
## again. Seen to fail without the report's word: "failed.len == 1"; without the words to
## import again: "("Import the survey again." in failed[0]) == firstKeep". Messages
## says the failure before the closing sentence it leads to; seen to fail with the failure
## logged after `recoverImport`: "closed before its cause".
## A restore after the keep that fails twice (survey.bin damaged, then the store made
## again from the copies damaged too, or its keep finding no copy of land.s) still closes
## land.s in one sentence, and opening another prepared project (its directory, survey
## loaded) adds none. Seen to fail without `reportUnread` on the failed restore's arm:
## "expected one closing sentence". Without it in `keepFailed` for a keep of no import:
## "expected one closing sentence".
## Reopening an interrupted first import after its original is gone says to import the
## survey again once. Seen to fail with the advice always appended in `keepFailed`:
## "import the survey again. Import the survey again."
## A selected source of the layer that leaves the map leaves the selection; seen to fail
## without `forgetGoneLayers` in `relink`: "the selection kept a point of the layer that
## went".
## With shots.sgy open and EPSG:2278 set, the mapped land.r deleted and imported before a
## SEG P1 file whose headers name no datum, land.r's failure is said and its layer goes
## (or its kept copy stays), though the placement stops the job before the join is planned.
## Seen to fail with the failures posted with the plan only: "shots.sgy is as it was, and
## so is the map", land.r's failure lost.
## Removing the empty-line check in headAnd raised IndexDefect on the sample's last line.

import std/[algorithm, assertions, os, sequtils, strutils, times]
when defined(linux):
  from std/posix import geteuid
import parseSEG
import viewSEG/core/[coords, filekinds, filelist, identity, inbox, project, spatial, surveystore]
import viewSEG/core/state {.all.}
import utils/[fixtures, steps, waiting]

const Land = "samples/land/land"

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); st.persist(); cond) and
    (discard st.drainInbox(); st.persist(); cond))

type Case = object
  name: string        ## the file's name, which suggests the other kind
  guess, told: JoinFileKind
  text, other: string ## its bytes, and bytes of the other kind with the same six sources

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; part: string): bool =
  st.log.anyIt(part in it.text)

proc story(st: AppState): string =
  result = $st.project.survey & " " & st.project.surveyNote & "\n layers:"
  for l in st.survey.layers: result.add " " & l.name
  for e in st.log: result.add "\n  " & e.text

proc mapPoints(st: AppState): int =
  for l in st.survey.layers:
    if l.origin == loSurveyFile: result += l.points[prSource].len + l.points[prReceiver].len

proc kept(st: AppState): bool =
  st.project.survey == srLoaded and st.project.doc.hasStore and
    not st.project.doc.hasImport and st.project.doc.survey.len == 1 and
    st.jobs.active.len == 0

proc newProject(config, job, field: string): AppState =
  result = start(config)
  result.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert result.settle(result.inProject and result.projectOpening.len == 0)

proc importIt(st: var AppState; path: string; c: Case; session = NoSession) =
  st.apply Command(kind: ckJoin, joinFile: session,
    joinFiles: @[JoinFile(path: path, kind: c.guess)])

proc reopen(config, job: string): AppState =
  result = start(config)
  result.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert result.settle(result.inProject and result.project.survey == srLoaded and
    result.jobs.active.len == 0), "the survey did not come back: " & result.story

proc expectSix(st: AppState; c: Case; stage: string) =
  doAssert st.project.doc.survey[0].kind == c.told, c.name & " was kept as " &
    $st.project.doc.survey[0].kind & " (" & stage & ")"
  doAssert st.project.doc.store.sources == 6, c.name & ": the store holds " &
    $st.project.doc.store.sources & " sources (" & stage & ")"
  doAssert st.mapPoints == 6, c.name & ": " & $st.mapPoints & " points on the map (" & stage &
    "): " & st.story

proc openShots(st: var AppState) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land.parentDir / "shots.sgy")
  doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)

proc refuseLoss(c: Case; seismic: bool) =
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let original = field / c.name
    writeFile(original, c.text)
    let job = fx.dir / "Job"
    let copy = job / "survey" / "files" / c.name
    let store = job / "survey" / "survey.bin"
    let warning = c.name & " no longer holds survey records: the project keeps what it had"
    block imported:
      var st = newProject(config, job, field)
      if seismic: st.openShots()
      st.importIt(original, c, if seismic: st.sessions[0].id else: NoSession)
      doAssert st.settle(st.kept), st.story
      st.shutdown()
    let before = readFile(store)
    for text in [c.text.substr(0, 9), "", "Some text without survey data\n"]:
      rewriteFile(original, text)
      var st = reopen(config, job)
      if seismic: st.openShots()
      doAssert st.settle(st.project.originals.len == 1 and
        st.project.originals[0].state == osChanged), st.story
      st.apply Command(kind: ckUpdateSurvey)
      doAssert st.settle(st.jobs.active.len == 0 and st.project.survey != srKeeping), st.story
      doAssert readFile(copy) == c.text, "Update replaced the good copy"
      doAssert readFile(store) == before, "Update replaced the good store"
      doAssert st.log.countIt(warning in it.text) == 1, st.story
      st.expectSix(c, "refused Update")
      st.shutdown()
    rewriteFile(copy, "")
    removeFile(store)
    var st = start(config)
    let phase = "keeping " & c.name
    if seismic: holdStep(phase)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    if seismic:
      try:
        doAssert st.settle(st.inProject and inStep(phase).len == 1), st.story
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land.parentDir / "shots.sgy")
        doAssert st.settle(st.sessions.len == 1), st.story
      finally:
        releaseStep(phase)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and
      st.project.survey in {srFailed, srLoaded}), st.story
    doAssert st.project.survey == srFailed, "empty copy opened as ready"
    doAssert st.log.countIt(warning in it.text) == 1, st.story
    doAssert not fileExists(store) and readFile(copy) == "", st.story
    st.shutdown()

proc keepSps(order: string; seismic: bool) =
  withFixtures fx:
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    var st = newProject(config, job, absolutePath(Land.parentDir))
    if seismic: st.openShots()
    let session = if seismic: st.sessions[0].id else: NoSession
    var supplied: set[char] = {}
    for kind in order:
      let path = absolutePath(Land & "." & kind)
      let serial = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: session,
        joinFiles: @[JoinFile(path: path, kind: jkSps)])
      doAssert st.settle(st.joinReport.serial > serial and not st.importing and
        not st.surveyBusy and st.jobs.active.len == 0), st.story
      supplied.incl kind
      let store = st.project.doc.store
      doAssert st.project.survey == srLoaded, order & ": " & st.story
      doAssert store.sources == (if 's' in supplied: 6 else: 0), order & ": " & st.story
      doAssert store.receivers == (if 'r' in supplied: 96 else: 0), order & ": " & st.story
      doAssert store.relations == (if 'x' in supplied: 12 else: 0), order & ": " & st.story
    st.shutdown()
    var again = reopen(config, job)
    doAssert again.mapPoints == 102 and again.project.doc.store.relations == 12, again.story
    again.shutdown()

proc mergeP1(c: Case; order: string; seismic: bool) =
  ## Imports, one at a time in `order`, land's R file (`r`), its S file (`s`) and the SEG P1
  ## file of `c` (`p`), which supplies sources: a kind an import does not supply keeps its
  ## copy and rows, and the later of S and P1 supplies the sources.
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    writeFile(field / c.name, c.text)
    for k in "rs": copyFile(Land & "." & k, field / "land." & k)
    let job = fx.dir / "Job"
    var want: seq[string] = @[]
    if 'r' in order: want.add "land.r"
    want.add(if order.rfind('s') > order.find('p'): "land.s" else: c.name)
    let receivers = if 'r' in order: 96 else: 0
    proc expectMerged(st: AppState; stage: string) =
      let what = c.name & " " & order & " (" & stage & "): " & st.story
      doAssert st.project.doc.survey.mapIt(it.copy.extractFilename).sorted == want.sorted, what
      doAssert st.project.doc.store.sources == 6, what
      doAssert st.project.doc.store.receivers == receivers, what
      doAssert st.mapPoints == 6 + receivers, what
    var st = newProject(config, job, field)
    if seismic: st.openShots()
    let session = if seismic: st.sessions[0].id else: NoSession
    for k in order:
      let (path, guess) =
        if k == 'p': (field / c.name, c.guess) else: (field / "land." & k, jkSps)
      let serial = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: session,
        joinFiles: @[JoinFile(path: path, kind: guess)])
      doAssert st.settle(st.joinReport.serial > serial and not st.importing and
        not st.surveyBusy and st.jobs.active.len == 0 and st.project.survey == srLoaded),
        st.story
    st.expectMerged("imported")
    st.shutdown()
    var again = reopen(config, job)
    again.expectMerged("reopened")
    again.shutdown()

proc staleLayer(c: Case; seismic: bool) =
  ## The path of `c` holds the other kind's bytes when it is put on the map, then its own
  ## bytes when it is imported: the project keeps it as the kind its bytes are at the import.
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let original = field / c.name
    writeFile(original, c.other)
    let job = fx.dir / "Job"
    var st = start(config)
    st.apply Command(kind: ckLoadSurvey, paths: @[original])
    doAssert st.settle(st.mapPoints == 6 and st.jobs.active.len == 0), st.story
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert st.settle(st.inProject and st.projectOpening.len == 0), st.story
    if seismic: st.openShots()
    rewriteFile(original, c.text)
    st.importIt(original, c, if seismic: st.sessions[0].id else: NoSession)
    doAssert st.settle(st.kept), "not kept after a stale layer: " & st.story
    st.expectSix(c, "imported over a stale layer")
    st.shutdown()
    var again = reopen(config, job)
    again.expectSix(c, "reopened after an import over a stale layer")
    again.shutdown()

proc keptAsBefore(job: string; c: Case) =
  ## Makes the project's record of `c` what a build before the kind fix wrote: kept as the
  ## kind its name suggests (`c.guess`) in project.nif and survey.bin, while survey.bin's
  ## kind told from the bytes stays `c.told` (the hash is made again: the store is intact).
  let store = job / "survey" / "survey.bin"
  var bytes = readFile(store)
  # the first block is the file's: kind (1), count (4), size (8), then its copy and name
  var at = StoreMagic.len + 4 + 13
  for field in 0 .. 1:
    var n = 0'u32
    copyMem(addr n, addr bytes[at], 4)
    at += 4 + int(n)
  doAssert bytes[at] == char(ord(c.told))
  bytes[at] = char(ord(c.guess))
  bytes.setLen bytes.len - 8
  var h = initHasher()
  h.update bytes.toOpenArrayByte(0, bytes.high)
  var digest = h.digest
  var tail = newString(8)
  copyMem(addr tail[0], addr digest, 8)
  writeFile(store, bytes & tail)
  let document = job / "project.nif"
  let names = [jkSps: "(kind sps)", jkP1: "(kind p1)", jkCsv: "(kind csv)"]
  let text = readFile(document)
  doAssert text.count(names[c.told]) == 1, text
  writeFile(document, text.replace(names[c.told], names[c.guess]))

proc reopenBefore(c: Case) =
  ## A project made before the kind fix, its two recorded kinds disagreeing, reopened: the
  ## store is made again from the copy as the kind of its bytes; with no copy to make it
  ## from, Messages names the file.
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let original = field / c.name
    writeFile(original, c.text)
    let job = fx.dir / "Job"
    block imported:
      var st = newProject(config, job, field)
      st.importIt(original, c)
      doAssert st.settle(st.kept), st.story
      st.shutdown()
    keptAsBefore(job, c)
    block rebuilt:
      var st = reopen(config, job)
      doAssert st.said("made again from the copies"), st.story
      st.expectSix(c, "a store of two kinds reopened")
      st.shutdown()
    keptAsBefore(job, c)
    removeFile(job / "survey" / "files" / c.name)
    var st = start(config)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.jobs.active.len == 0 and
      st.project.survey in {srFailed, srLoaded}), st.story
    doAssert st.project.survey == srFailed, "a store of two kinds opened: " & st.story
    doAssert st.log.anyIt(it.severity == sevError and c.name in it.text), st.story
    st.shutdown()

proc importAgain(st: var AppState; path: string; guess: JoinFileKind; seismic: bool) =
  let serial = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: if seismic: st.sessions[0].id else: NoSession,
    joinFiles: @[JoinFile(path: path, kind: guess)])
  doAssert st.settle(st.joinReport.serial > serial and not st.importing and
    not st.surveyBusy and st.jobs.active.len == 0), st.story

proc replaceEntry(seismic: bool) =
  ## An SPS original of S and R records, imported, then rewritten with its S records only and
  ## imported again: the new copy replaces the older entry for that original, which keeps
  ## nothing for its R records.
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let original = field / "both.s"
    writeFile(original, readFile(Land & ".s") & readFile(Land & ".r"))
    let job = fx.dir / "Job"
    var st = newProject(config, job, field)
    if seismic: st.openShots()
    st.importAgain(original, jkSps, seismic)
    doAssert st.project.doc.store.receivers == 96, st.story
    rewriteFile(original, readFile(Land & ".s"))
    st.importAgain(original, jkSps, seismic)
    doAssert st.kept, "the older entry was kept beside the new: " & st.story
    doAssert st.project.doc.store.sources == 6 and st.project.doc.store.receivers == 0,
      st.story
    st.shutdown()

proc importFromInside(c: Case) =
  ## The project's copy of `c` rewritten with the other kind's bytes while the project is
  ## open, then imported itself from the project's survey folder: it is kept as the kind
  ## of its bytes now.
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    writeFile(field / c.name, c.text)
    let job = fx.dir / "Job"
    var st = newProject(config, job, field)
    st.importIt(field / c.name, c)
    doAssert st.settle(st.kept), st.story
    let copy = job / "survey" / "files" / c.name
    rewriteFile(copy, c.other)
    st.importAgain(copy, c.told, seismic = false)
    doAssert st.kept, "the copy was not kept as its bytes: " & st.story
    st.expectSix(Case(name: c.name, told: c.guess), "imported from the survey folder")
    st.shutdown()

proc reimportBefore(c: Case) =
  # A project of an older build that kept `c` as its name's kind: its original imported
  # again is kept as the kind of its bytes, in one entry.
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let original = field / c.name
    writeFile(original, c.text)
    let job = fx.dir / "Job"
    var st = newProject(config, job, field)
    st.importIt(original, c)
    doAssert st.settle(st.kept), st.story
    st.shutdown()
    keptAsBefore(job, c)
    var again = reopen(config, job)
    again.importAgain(original, c.guess, seismic = false)
    doAssert again.kept, again.story
    again.expectSix(c, "the original imported again over an older entry")
    again.shutdown()

proc headAnd(text: string; n: int): string =
  # Header lines of `text`, then its first `n` data records.
  var heads, data: seq[string] = @[]
  for line in text.splitLines:
    if line.len > 0:
      if line[0] == 'H': heads.add line
      else: data.add line
  if heads.len > 0: result = heads.join("\n") & "\n"
  for i in 0 ..< min(n, data.len): result.add data[i] & "\n"

proc nudgeEasting(text: string): string =
  # The same bytes, one easting digit changed, so the size stays and the time does not.
  let at = text.find("2002585.0")
  doAssert at >= 0, "the easting to change was not in the file"
  result = text
  result[at + 6] = '6'

type OnMap = object
  id: int
  sources, receivers, relations: int
  bytes: int64
  kind: string
  xs: seq[float64]

proc onMap(st: AppState; path: string): OnMap =
  for l in st.survey.layers:
    if l.origin == loSurveyFile and l.path == path:
      result = OnMap(id: int(l.id), sources: l.points[prSource].len,
        receivers: l.points[prReceiver].len, relations: l.relationRuns, bytes: l.size,
        kind: $l.kind)
      for i in 0 ..< l.points[prSource].index.len:
        result.xs.add l.points[prSource].index.x(i)
      return

type Listing = object
  listed, sizeDiff, timeDiff: bool

proc listAgainst(st: AppState; path: string): Listing =
  let e = st.fileList.find(path)
  if e < 0: return
  result.listed = true
  for l in st.survey.layers:
    if l.origin == loSurveyFile and l.path == path:
      result.sizeDiff = st.fileList.entries[e].size != l.size
      result.timeDiff = st.fileList.entries[e].modified != l.modified
      return

proc loadedAgain(st: AppState; name: string): bool =
  st.log.anyIt("Loaded " & name in it.text and " again" in it.text)

proc listField(st: var AppState; field, path: string) =
  st.apply Command(kind: ckBrowse, paths: @[field])
  doAssert st.settle(not st.fileList.scanning and st.fileList.find(path) >= 0),
    "not listed (" & path & "): " & st.story

proc loadMapped(st: var AppState; path: string; sources, receivers, relations: int) =
  st.apply Command(kind: ckLoadSurvey, paths: @[path])
  doAssert st.settle(st.jobs.active.len == 0 and st.onMap(path).sources == sources and
    st.onMap(path).receivers == receivers and st.onMap(path).relations == relations and
    st.listAgainst(path).listed and not st.listAgainst(path).sizeDiff and
    not st.listAgainst(path).timeDiff), "not on the map as the file list has it: " & st.story

proc importMapped(st: var AppState; path: string; guess: JoinFileKind; seismic: bool) =
  let serial = st.joinReport.serial
  st.apply Command(kind: ckJoin,
    joinFile: if seismic: st.sessions[0].id else: NoSession,
    joinFiles: @[JoinFile(path: path, kind: guess)], joinOptions: st.settings.join)
  doAssert st.settle(st.joinReport.serial > serial and not st.importing and
    not st.surveyBusy and st.jobs.active.len == 0 and st.project.survey == srLoaded),
    "the import did not finish: " & st.story

proc putBackTime(st: var AppState; path: string; stamp: Time; size: int64) =
  # The file list shows `size` and the layer's time. A rewrite cannot put that time
  # back on disk (the clock loses a nanosecond), so the watch's report is posted as
  # the list would have it: only the size differs. Drained before the import looks.
  discard st.drainInbox()
  st.mailbox.post Msg(kind: mkWatched, watchGen: st.fileList.gen, watched: @[WatchedFile(
    path: path, exists: true, kind: fkSpsSource, size: size, modified: stamp, listed: true)])
  discard st.drainInbox()
  let e = st.fileList.find(path)
  if e < 0 or st.fileList.entries[e].size != size or st.fileList.entries[e].modified != stamp:
    st.mailbox.post Msg(kind: mkWatched, watchGen: st.fileList.gen, watched: @[WatchedFile(
      path: path, exists: true, kind: fkSpsSource, size: size, modified: stamp, listed: true)])
    discard st.drainInbox()

proc expectNow(st: AppState; path, name, stage: string; sources, receivers, relations: int;
    kind: string) =
  let now = st.onMap(path)
  let what = name & " " & stage & ": map " & $now.sources & "/" & $now.receivers & "/" &
    $now.relations & " " & now.kind & " " & st.story
  doAssert now.sources == sources and now.receivers == receivers and now.relations == relations,
    what
  doAssert now.kind == kind, what
  doAssert st.project.doc.store.sources == sources and
    st.project.doc.store.receivers == receivers and st.project.doc.store.relations == relations,
    name & " " & stage & ": store " & $st.project.doc.store.sources & "/" &
    $st.project.doc.store.receivers & "/" & $st.project.doc.store.relations

proc rewrittenMap(name, full, short: string; guess: JoinFileKind;
    wasS, wasR, wasX, nowS, nowR, nowX: int; kind: string; seismic: bool; immediate = false) =
  # On the map, then the same path rewritten, then Import: the map shows the rewrite.
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let path = canonical(field / name)
    writeFile(path, full)
    var st = newProject(field.parentDir / "config", field.parentDir / "Job", field)
    st.listField(field, path)
    st.loadMapped(path, wasS, wasR, wasX)
    if seismic: st.openShots()
    rewriteFile(path, short)
    if immediate:
      # The UI has not drained a watcher message since the rewrite.
      let listed = st.listAgainst(path)
      doAssert listed.listed and not listed.sizeDiff and not listed.timeDiff
    else:
      doAssert st.settle(st.listAgainst(path).listed and
        (st.listAgainst(path).sizeDiff or st.listAgainst(path).timeDiff)),
        "the file list did not see the rewrite: " & st.story
    st.importMapped(path, guess, seismic)
    let stage = if seismic: "with a seismic file" else: "with no seismic file"
    st.expectNow(path, name, stage, nowS, nowR, nowX, kind)
    doAssert st.loadedAgain(name), name & " was not read again (" & stage & "): " & st.story
    st.shutdown()

proc unchangedMap(seismic: bool) =
  # An ordinary load keeps the current layer. An import replaces it.
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let name = "land.s"
    let path = canonical(field / name)
    writeFile(path, readFile(Land & ".s"))
    var st = newProject(field.parentDir / "config", field.parentDir / "Job", field)
    st.listField(field, path)
    st.loadMapped(path, 6, 0, 0)
    if seismic: st.openShots()
    let id = st.onMap(path).id
    st.loadMapped(path, 6, 0, 0)
    doAssert st.onMap(path).id == id and st.said("land.s is loaded already")
    st.importMapped(path, jkSps, seismic)
    let fresh = st.onMap(path).id
    doAssert fresh != id and st.loadedAgain(name), "Import reused the unchanged layer"
    if seismic:
      st.apply Command(kind: ckReopen, reopenPath: st.sessions[0].diskPath)
      doAssert st.settle(st.said("matching the survey again") and not st.importing and
        st.jobs.active.len == 0), st.story
      doAssert st.onMap(path).id == fresh, "the rematch replaced the current layer"
    st.shutdown()

proc sizeOnly() =
  # Only the file size has changed in the folder list.
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let name = "land.s"
    let path = canonical(field / name)
    let full = readFile(Land & ".s")
    writeFile(path, full)
    var st = newProject(field.parentDir / "config", field.parentDir / "Job", field)
    st.listField(field, path)
    st.loadMapped(path, 6, 0, 0)
    let e = st.fileList.find(path)
    let stamp = st.fileList.entries[e].modified
    rewriteFile(path, headAnd(full, 2))
    let size = getFileSize(path)
    st.putBackTime(path, stamp, size)
    let e2 = st.fileList.find(path)
    doAssert e2 >= 0 and st.fileList.entries[e2].size == size and
      st.fileList.entries[e2].modified == stamp and size != st.onMap(path).bytes,
      "the file list does not differ in size only"
    st.importMapped(path, jkSps, false)
    doAssert st.onMap(path).sources == 2,
      "map still shows " & $st.onMap(path).sources & " sources of a file whose time was put back"
    st.shutdown()

proc sameSize(seismic, edit: bool) =
  # Make the time change independent of the file system's clock resolution.
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let name = "land.s"
    let path = canonical(field / name)
    let full = readFile(Land & ".s")
    writeFile(path, full)
    var st = newProject(field.parentDir / "config", field.parentDir / "Job", field)
    st.listField(field, path)
    st.loadMapped(path, 6, 0, 0)
    if seismic: st.openShots()
    let before = st.onMap(path)
    if edit: rewriteFile(path, nudgeEasting(full))
    setLastModificationTime(path, getLastModificationTime(path) + initDuration(seconds = 5))
    doAssert getFileSize(path) == getFileSize(Land & ".s") or
      getFileSize(path) == st.fileList.entries[st.fileList.find(path)].size
    doAssert st.settle(st.listAgainst(path).listed and not st.listAgainst(path).sizeDiff and
      st.listAgainst(path).timeDiff), "the file list did not see a later time: " & st.story
    st.importMapped(path, jkSps, seismic)
    let now = st.onMap(path)
    doAssert now.id != before.id, "the map kept the previous layer"
    doAssert (now.xs != before.xs) == edit, "unexpected coordinates after a same-size rewrite"
    st.shutdown()

proc unlistedMap() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let name = "land.s"
    let path = canonical(field / name)
    writeFile(path, readFile(Land & ".s"))
    var st = newProject(field.parentDir / "config", field.parentDir / "Job", field)
    st.apply Command(kind: ckLoadSurvey, paths: @[path])
    doAssert st.settle(st.onMap(path).sources == 6 and st.jobs.active.len == 0 and
      st.fileList.find(path) < 0), "the file was listed, or not loaded: " & st.story
    let id = st.onMap(path).id
    st.importMapped(path, jkSps, false)
    doAssert st.onMap(path).id != id, "an unlisted file was not read again: " & st.story
    st.shutdown()

type ReadFail = enum rfMissing, rfUnread, rfOther

when defined(linux) and defined(amd64):
  type
    CapHeader = object
      version: uint32
      pid: cint
    CapBits = object
      effective, permitted, inheritable: uint32
  proc syscall(n: clong): clong {.importc, varargs, header: "<unistd.h>".}
  proc holdDacRead(saved: var array[2, CapBits]): bool =
    # Root reads a mode-000 file. Drop that bypass on this thread before the
    # job threads start, so an unreadable file fails the import here too.
    if geteuid() != 0: return false
    var hdr = CapHeader(version: 0x20080522'u32, pid: 0)
    if syscall(125, addr hdr, addr saved[0]) != 0: return false
    var data = saved
    data[0].effective = data[0].effective and not (1'u32 shl 1) and not (1'u32 shl 2)
    result = syscall(126, addr hdr, addr data[0]) == 0
  proc releaseDacRead(saved: array[2, CapBits]) =
    var hdr = CapHeader(version: 0x20080522'u32, pid: 0)
    var data = saved
    discard syscall(126, addr hdr, addr data[0])
else:
  type CapBits = object
  proc holdDacRead(saved: var array[2, CapBits]): bool = false
  proc releaseDacRead(saved: array[2, CapBits]) = discard

proc spoilFile(path: string; how: ReadFail) =
  case how
  of rfMissing: removeFile(path)
  of rfUnread: setFilePermissions(path, {})
  of rfOther: writeFile(path, "this is not a survey file\n")

proc counts(st: AppState): tuple[s, r, x, o: int] =
  for l in st.survey.layers:
    if l.origin == loSurveyFile:
      result.s += l.points[prSource].len
      result.r += l.points[prReceiver].len
      if scORecords in l.contents: result.o += l.relationRuns
      else: result.x += l.relationRuns

proc reopenIdle(config, job: string): AppState =
  result = start(config)
  result.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert result.settle(result.inProject and result.projectOpening.len == 0 and
    result.jobs.active.len == 0 and not result.surveyBusy), result.story

proc saidSince(st: AppState; first: int; part: string): bool =
  for k in first ..< st.log.len:
    if part in st.log[k].text: return true

proc storeCounts(st: AppState): tuple[s, r, x, o: int] =
  let store = st.project.doc.store
  (store.sources, store.receivers, store.relations, store.receiverRelations)

proc checkUnread(st: AppState; path: string; logged: int; stage: string) =
  let name = path.extractFilename
  let original = placeOf(st.project.dir, path)
  let stored = st.project.doc.survey.filterIt(it.original.absolute == path or
    (original.path.len > 0 and it.original.path == original.path))
  let copy = canonical(st.project.dir / "survey" / "files" / name)
  let layer = st.onMap(copy)
  doAssert st.onMap(path).id == 0, stage & ": original still shown"
  doAssert (stored.len == 1) == (layer.id != 0), stage & ": copy and layer disagree"
  var sentence = "Nothing from " & name & " is shown."
  var use, counts = ""
  if stored.len == 1:
    doAssert st.project.dir.partOf(stored[0].copy) == copy
    counts = if layer.sources > 0: $layer.sources & " source points"
                 else: $layer.receivers & " receiver points"
    sentence = "The project's kept copy of " & name & " is shown with " & counts & "."
    use = "It uses the " & counts & " of the project's kept copy of " & name
  let report = st.surveyImportReport.words
  var messages: seq[string] = @[]
  for i in logged ..< st.log.len: messages.add st.log[i].text
  for lines in [report, messages]:
    let named = lines.filterIt(name in it)
    let why = stage & ": expected " & sentence & " in " & $named
    doAssert named.countIt(it == sentence) == 1, why
    doAssert named.anyIt("Cannot load " & path & ": " in it), why
    for line in named:
      if "went with it" in line:
        doAssert stored.len == 0, stage & ": loss said of a kept file: " & line
      if "kept copy" in line or "shown" in line:
        doAssert line == sentence or (use.len > 0 and use in line), why
      if "No longer in the survey" in line:
        doAssert stored.len == 0, why
      elif "the project uses its copy" in line or line.startsWith(name & "'s headers name"):
        doAssert stored.len == 1, why
      elif "Loaded " & name in line:
        doAssert layer.id != 0 and counts in line, why
      elif "to the project's survey" in line:
        doAssert use.len > 0 and use in line, why
      else:
        doAssert line == sentence or "Cannot load " & path in line or
          line.startsWith("Importing the survey") or "It replaces " & name in line, why

func closes(line, name: string): bool =
  ## Whether `line` is the sentence that ends what is said of the unread file `name`.
  line == "Nothing from " & name & " is shown." or
    line.startsWith("The project's kept copy of " & name & " is shown with ")

type Companion = enum
  cpReceiver, cpSource, cpNarrow, cpFail

proc leftOut(seismic, imported: bool; beside: int; how: ReadFail; badLast = false;
    companion = cpReceiver) =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let sources = companion in {cpSource, cpNarrow}
    let path = canonical(field / (if companion == cpNarrow: "both.s" else: "land.s"))
    let other = canonical(field / (if sources: "other.s" else: "land.r"))
    let third = canonical(field / "land.x")
    let s = readFile(Land & ".s")
    writeFile(path, if companion == cpNarrow: s & readFile(Land & ".r") else: s)
    if sources: writeFile(other, headAnd(s, 2))
    else: copyFile(Land & ".r", other)
    copyFile(Land & ".x", third)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let stage = $companion & " " & $how & (if imported: " kept" else: " not kept") & " beside " &
        $beside &
      (if seismic: " with shots.sgy" else: "")
    var saved: array[2, CapBits]
    let dropped = how == rfUnread and holdDacRead(saved)
    try:
      var st = newProject(config, job, field)
      st.listField(field, path)
      if imported: st.importMapped(path, jkSps, seismic = false)
      else: st.loadMapped(path, 6, (if companion == cpNarrow: 96 else: 0), 0)
      if seismic: st.openShots()
      let id = st.onMap(path).id
      doAssert id != 0, stage & ": not on the map: " & st.story
      spoilFile(path, how)
      if how == rfMissing:
        doAssert st.settle(st.fileList.find(path) < 0), st.story
      else:
        doAssert st.settle(st.jobs.active.len == 0), st.story
      doAssert st.onMap(path).id == id, "the layer was gone before the import: " & st.story
      st.apply Command(kind: ckSelectPoints, pointMode: smReplace,
        points: @[PointRef(layer: SurveyLayerId(id), role: prSource, point: 0)])
      doAssert st.selection.points.len == 1 and st.selection.pointAnchor.layer.int == id,
        stage & ": the source was not selected"
      var files = @[JoinFile(path: path, kind: jkSps)]
      if beside >= 1: files.add JoinFile(path: other, kind: jkSps)
      if beside >= 2: files.add JoinFile(path: third, kind: jkSps)
      if badLast: files.reverse()
      let serial = st.joinReport.serial
      let logged = st.log.len
      const Copying = "copying land.r into the project"
      if companion == cpFail: holdStep(Copying)
      try:
        st.apply Command(kind: ckJoin, joinFile: if seismic: st.sessions[0].id else: NoSession,
          joinFiles: files)
        if companion == cpFail:
          doAssert st.settle(inStep(Copying).len == 1), st.story
          doAssert "shown" notin st.surveyImportReport.words.join(" "), "copy claimed before keep"
          removeFile(other)
      finally:
        if companion == cpFail: releaseStep(Copying)
      doAssert st.settle(st.joinReport.serial > serial and not st.importing and
        not st.surveyBusy and st.jobs.active.len == 0), st.story
      template imports: untyped = st.surveyImportReport # (not the rematch's)
      let report = imports.words.join(" ")
      let why = case how
        of rfMissing: "there is no"
        of rfUnread: "cannot be read"
        of rfOther: "not an SPS or SEG P1 file"
      st.checkUnread(path, logged, stage)
      doAssert why in report and st.saidSince(logged, why), stage & ": " & report
      doAssert st.selection.points.len == 0 and st.selection.pointKeys.len == 0 and
        st.selection.pointAnchor.layer == NoSurveyLayer,
        stage & ": the selection kept a point of the layer that went"
      doAssert not st.saidSince(logged, "Survey imported (land.s") and
        not st.saidSince(logged, "The survey (land.s"),
        "the unread file was imported or copied: " & st.story
      let firstKeep = companion == cpFail and not imported # (no store to go back to)
      if (imported or beside > 0) and not firstKeep:
        doAssert st.project.survey == srLoaded, stage & ": survey not loaded"
      if seismic and imported and beside > 0 and companion == cpReceiver:
        doAssert st.saidSince(logged, "6 source points of the project's kept copy of land.s"),
          stage & ": the rematch does not say the kept copy"
      doAssert not st.project.doc.hasImport, st.story
      if beside == 0:
        doAssert imports.outcome == joFailed, "the unread file did not fail: " & st.story
        doAssert st.project.doc.hasStore == imported, st.story
      elif companion == cpFail:
        # The import's report ends with the keep's failure, as Messages does.
        let failed = imports.words.filterIt("could not be kept" in it)
        doAssert failed.len == 1 and st.saidSince(logged, failed[0]), stage & ": " & report
        doAssert ("Import the survey again." in failed[0]) == firstKeep, stage & ": " & report
        doAssert st.counts.s == (if firstKeep: 0 else: 6), stage & ": " & st.story
        if firstKeep:
          doAssert st.project.survey == srFailed and st.counts.r == 0, stage & ": " & st.story
        var failedAt, closedAt = -1
        for k in logged ..< st.log.len:
          if st.log[k].text == failed[0]: failedAt = k
          elif st.log[k].text.closes("land.s"): closedAt = k
        doAssert failedAt in 0 ..< closedAt, stage & ": closed before its cause: " & st.story
      elif sources:
        let kept = companion == cpNarrow and imported
        doAssert st.counts.s == 2 and st.counts.r == (if kept: 96 else: 0)
        # A kind of a file the project never kept leaves map and store: that is said.
        doAssert st.saidSince(logged, "went with it") == (companion == cpNarrow and not kept),
          stage & ": " & st.story
      else:
        doAssert st.counts.r == 96 and "96 receiver points" in report and "land.r" in report,
          stage & ": " & report
        if beside >= 2: doAssert st.counts.x == 12, stage & ": " & st.story
      let shown = st.counts
      let stored = st.project.doc.hasStore
      doAssert shown == st.storeCounts, stage & ": map " & $shown & " != store " &
        $st.storeCounts & ": " & st.story
      st.shutdown()
      var again = if not stored: reopenIdle(config, job) else: reopen(config, job)
      doAssert again.counts == shown, stage & ": reopen map " & $again.counts & " != " & $shown
      doAssert again.onMap(path).id == 0, "reopen showed the unread file"
      again.shutdown()
    finally:
      if how == rfUnread and fileExists(path):
        setFilePermissions(path, {fpUserRead, fpUserWrite})
      if dropped: releaseDacRead(saved)

proc unreadAgain(seismic, moved: bool) =
  # With no project the import itself settles the display. A moved project still
  # identifies its original by the path relative to the project.
  withFixtures fx:
    let config = fx.dir / "config"
    var root = fx.dir / "before"
    createDir(root / "field")
    let file = "field" / "land.s"
    copyFile(Land & ".s", root / file)
    var st = start(config)
    if moved:
      st.apply Command(kind: ckNewProject, projectPath: root / "Job", dataFolders: @[root / "field"])
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      st.importMapped(root / file, jkSps, false)
      st.shutdown()
      moveDir(root, fx.dir / "after")
      root = fx.dir / "after"
      st = reopen(config, root / "Job")
    let path = canonical(root / file)
    if seismic: st.openShots()
    if not moved: st.importAgain(path, jkSps, seismic)
    removeFile(path)
    let logged = st.log.len
    st.importAgain(path, jkSps, seismic)
    st.checkUnread(path, logged, "second import")
    doAssert st.counts.s == (if moved: 6 else: 0)
    copyFile(Land & ".s", path)
    st.importAgain(path, jkSps, seismic)
    doAssert st.counts.s == 6 and "shown" notin st.surveyImportReport.words.join(" ")
    let id = st.onMap(path).id
    doAssert id != 0, "ordinary import reloaded the copy"
    removeFile(path)
    if seismic:
      st.apply Command(kind: ckReopen, reopenPath: st.sessions[0].diskPath)
      doAssert st.settle(st.said("matching the survey again") and not st.importing and
        st.jobs.active.len == 0), st.story
    if moved and seismic:
      # The automatic match used the project's copy. The reopen matches it again.
      let copy = st.project.dir.partOf(st.project.doc.survey[0].copy)
      doAssert st.onMap(copy).sources == 6, st.story
    else:
      doAssert st.onMap(path).id == id, "a non-import removed the original"
    st.shutdown()

proc cancelledRead(after: bool) =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let path = canonical(field / "land.s")
    let other = canonical(field / "land.r")
    copyFile(Land & ".s", path)
    copyFile(Land & ".r", other)
    var st = newProject(fx.dir / "config", fx.dir / "Job", field)
    st.importMapped(path, jkSps, false)
    removeFile(path)
    st.importAgain(path, jkSps, false)
    st.openShots()
    let copy = st.project.dir.partOf(st.project.doc.survey[0].copy)
    let id = st.onMap(copy).id
    doAssert id != 0 and st.counts.s == 6
    writeFile(path, "no survey records\n")
    let before = st.log.len
    let phase = if after: "reading land.r (2 of 2)" else: "reading land.s (1 of 2)"
    holdStep(phase)
    try:
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: path, kind: jkSps), JoinFile(path: other, kind: jkSps)])
      doAssert st.settle(inStep(phase).len == 1 and
        st.saidSince(before, "Cannot load " & path) == after), st.story
      # Project jobs are protected in Jobs. Force the same stop that closing uses.
      doAssert st.jobs.cancel(st.joinUnderWay.job, force = true)
    finally:
      releaseStep(phase)
    doAssert st.settle(not st.importing and st.jobs.active.len == 0), st.story
    doAssert st.surveyImportReport.outcome == joCancelled
    doAssert st.onMap(copy).id == id and st.counts == st.storeCounts
    let logged = st.log.len
    st.startAutoJoin(0)
    doAssert st.settle(not st.importing and st.jobs.active.len == 0), st.story
    doAssert st.saidSince(logged, "6 source points of the project's kept copy of land.s"),
      "cancel lost the kept copy in the rematch"
    st.shutdown()

proc refusedAfterUnread(imported: bool) =
  # shots.sgy open, EPSG:2278 set, the mapped land.r deleted, then imported before a SEG P1
  # file that names no datum: the placement refuses the P1 file before the join is planned.
  # land.r's failure is still said, and its layer goes (or its kept copy stays shown).
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let path = canonical(field / "land.r")
    copyFile(Land & ".r", path)
    let bare = canonical(field / "bare.p1")
    var lf = PLogicalFile(format: pfP1, header: @["H0100 angles and no datum"])
    var r = initP1Record()
    (r.lineName, r.pointName, r.point) = ("1", "1", 1.0)
    (r.longitude, r.latitude) = (-97.5, 28.0)
    lf.records.add r
    doAssert writeP1(P1File(files: @[lf]), bare).len == 0
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let stage = if imported: "kept" else: "not kept"
    var st = newProject(config, job, field)
    st.apply Command(kind: ckProjectCrs, crsCode: "EPSG:2278")
    doAssert st.settle(st.said("is now NAD83")), st.story
    st.listField(field, path)
    if imported: st.importMapped(path, jkSps, seismic = false)
    else: st.loadMapped(path, 0, 96, 0)
    st.openShots()
    removeFile(path)
    doAssert st.settle(st.fileList.find(path) < 0), st.story
    let logged = st.log.len
    let serial = st.joinReport.serial
    st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
      joinFiles: @[JoinFile(path: path, kind: jkSps), JoinFile(path: bare, kind: jkP1)])
    doAssert st.settle(st.joinReport.serial > serial and not st.importing and
      not st.surveyBusy and st.jobs.active.len == 0), st.story
    doAssert st.surveyImportReport.outcome == joFailed, stage & ": " & st.story
    st.checkUnread(path, logged, stage)
    doAssert st.saidSince(logged, "name no datum"), stage & ": " & st.story
    doAssert st.onMap(path).id == 0, stage & ": the failed read left the previous display: " &
      st.story
    doAssert st.counts.r == (if imported: 96 else: 0), stage & ": " & st.story
    let shown = st.counts
    let stored = st.project.doc.hasStore
    doAssert shown == st.storeCounts, stage & ": map " & $shown & " != store " &
      $st.storeCounts & ": " & st.story
    st.shutdown()
    var again = if stored: reopen(config, job) else: reopenIdle(config, job)
    doAssert again.counts == shown, stage & ": reopen map " & $again.counts & " != " & $shown
    again.shutdown()

proc restoreFails(seismic, keepFails: bool) =
  # land.s kept, deleted, then imported again beside land.r. The restore after the keep
  # finds survey.bin damaged and makes it again from the copies, which fails too: its
  # restore finds the new survey.bin damaged, or (keepFails) the keep finds no copy of
  # land.s. land.s still gets one closing sentence. Opening another prepared project,
  # whose survey loads, adds none.
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let path = canonical(field / "land.s")
    let other = canonical(field / "land.r")
    copyFile(Land & ".s", path)
    copyFile(Land & ".r", other)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let otherJob = canonical(fx.dir / "Other")
    let store = job / "survey" / "survey.bin"
    block prepared:
      var prep = newProject(fx.dir / "other-config", otherJob, field)
      prep.importMapped(other, jkSps, seismic = false)
      prep.shutdown()
    let stage = (if keepFails: "the rebuild's keep fails" else: "the rebuild's restore fails") &
      (if seismic: " with shots.sgy" else: "")
    var st = newProject(config, job, field)
    st.importMapped(path, jkSps, seismic = false)
    if seismic: st.openShots()
    let copy = canonical(st.project.dir / "survey" / "files" / "land.s")
    doAssert fileExists(copy), stage & ": " & st.story
    removeFile(path)
    const Making = "making the survey kept in the project"
    let logged = st.log.len
    let serial = st.joinReport.serial
    holdStep(Making)
    try:
      st.apply Command(kind: ckJoin, joinFile: if seismic: st.sessions[0].id else: NoSession,
        joinFiles: @[JoinFile(path: path, kind: jkSps), JoinFile(path: other, kind: jkSps)])
      doAssert st.settle(inStep(Making).len == 1), stage & ": " & st.story
      writeFile(store, "not a survey store")
      if keepFails:
        removeFile(copy)
      else:
        releaseStep(Making)
        while inStep(Making).len > 0: sleep 1
        holdStep(Making)
        doAssert st.settle(inStep(Making).len == 1), stage & ": " & st.story
        writeFile(store, "not a survey store")
    finally:
      releaseStep(Making)
    doAssert st.settle(st.joinReport.serial > serial and not st.importing and
      not st.surveyBusy and st.jobs.active.len == 0), stage & ": " & st.story
    doAssert st.project.survey == srFailed, stage & ": " & st.story
    var messages: seq[string] = @[]
    for i in logged ..< st.log.len: messages.add st.log[i].text
    let report = st.surveyImportReport.words
    for lines in [report, messages]:
      let closing = lines.filterIt(it.closes("land.s"))
      doAssert closing.len == 1, stage & ": expected one closing sentence in " & $lines
      doAssert closing[0].startsWith("Nothing from") == (st.onMap(copy).id == 0),
        stage & ": " & closing[0] & " is not what the map shows: " & st.story
    let later = st.log.len
    let words = st.surveyImportReport.words.len
    st.apply Command(kind: ckOpenProject, projectPath: otherJob)
    doAssert st.settle(st.inProject and st.project.dir == otherJob and
      st.project.survey == srLoaded and st.projectOpening.len == 0 and
      st.jobs.active.len == 0 and not st.surveyBusy), stage & ": " & st.story
    var added = 0
    for k in later ..< st.log.len:
      if st.log[k].text.closes("land.s"): inc added
    if st.surveyImportReport.words.len > words:
      for w in st.surveyImportReport.words[words ..< st.surveyImportReport.words.len]:
        if w.closes("land.s"): inc added
    doAssert added == 0, stage & ": a later restore spoke of land.s again: " & st.story
    st.shutdown()

proc resumeVanished() =
  # A first import cut short, reopened after its original is gone, says to import the
  # survey again once. The resume error already ends with that advice.
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let original = canonical(field / "land.s")
    copyFile(Land & ".s", original)
    let job = fx.dir / "Job"
    let document = job / "project.nif"
    let copying = "copying land.s into the project"
    var interrupted = ""
    block cutShort:
      holdStep(copying)
      var st = newProject(config, job, field)
      st.apply Command(kind: ckJoin, joinFile: NoSession,
        joinFiles: @[JoinFile(path: original, kind: jkSps)])
      doAssert st.settle(inStep(copying).len == 1 and
        st.project.doc.importing.allIt(it.known) and not st.project.doc.hasStore),
        "the first copy did not begin: " & st.story
      st.flushFiles()
      interrupted = readFile(document)
      st.shutdown(tick = proc () {.raises: [].} = releaseStep(copying))
    removeDir(job / "survey")
    writeFile(document, interrupted)
    removeFile(original)
    var st = start(config)
    st.apply Command(kind: ckOpenProject, projectPath: job)
    doAssert st.settle(st.inProject and st.project.survey == srFailed and
      st.jobs.active.len == 0 and not st.surveyBusy),
      "the vanished original was not refused: " & st.story
    var failed = ""
    for e in st.log:
      if "could not be kept" in e.text: failed = e.text
    doAssert failed.len > 0, "the keep's failure was not said: " & st.story
    doAssert failed.toLowerAscii.count("import the survey again") == 1,
      "the retry advice was said twice: " & failed
    st.shutdown()

proc mapShowsTheRewrite() =
  let sps = readFile(Land & ".s")
  let rec = readFile(Land & ".r")
  let rel = readFile(Land & ".x")
  let p1 = readFile(Land & ".p1")
  for seismic in [false, true]:
    rewrittenMap("land.s", sps, headAnd(sps, 2), jkSps, 6, 0, 0, 2, 0, 0, "SPS S", seismic,
      immediate = true)
    unchangedMap(seismic)
    sameSize(seismic, edit = true)
    sameSize(seismic, edit = false)
    rewrittenMap("land.s", sps, headAnd(sps, 2), jkSps, 6, 0, 0, 2, 0, 0, "SPS S", seismic)
    rewrittenMap("land.r", rec, headAnd(rec, 2), jkSps, 0, 96, 0, 0, 2, 0, "SPS R", seismic)
    rewrittenMap("land.x", rel, headAnd(rel, 2), jkSps, 0, 0, 12, 0, 0, 2, "SPS X", seismic)
    rewrittenMap("land.s", sps, headAnd(p1, 2), jkSps, 6, 0, 0, 2, 0, 0, "P1", seismic)
  sizeOnly()
  unlistedMap()

proc main*() =
  ## Exercises import, Update and recovery with both survey formats.
  when not HaveCoords:
    echo "tsurveykeptkind: no coordinate library; not run"
    return
  installSteps()
  resumeVanished()
  for after in [false, true]: cancelledRead(after)
  for seismic in [false, true]:
    for moved in [false, true]: unreadAgain(seismic, moved)
    for companion in [cpSource, cpNarrow, cpFail]:
      leftOut(seismic, true, 1, rfMissing, companion = companion)
    for companion in [cpNarrow, cpFail]:
      leftOut(seismic, false, 1, rfMissing, companion = companion)
    for imported in [true, false]:
      for how in ReadFail:
        leftOut(seismic, imported, beside = 0, how)
        leftOut(seismic, imported, beside = 1, how)
        leftOut(seismic, imported, beside = 2, how)
      leftOut(seismic, imported, beside = 1, rfMissing, badLast = true)
  for imported in [true, false]: refusedAfterUnread(imported)
  for seismic in [false, true]:
    for keepFails in [false, true]: restoreFails(seismic, keepFails)
  mapShowsTheRewrite()
  doAssert readSps(Land & ".s").points.len == 6 and readP1(Land & ".p1").files.len == 1
  let sps = readFile(Land & ".s")
  let p1 = readFile(Land & ".p1")
  let cases = [
    Case(name: "renamed.s", guess: jkSps, told: jkP1, text: p1, other: sps),
    Case(name: "shots.p1", guess: jkP1, told: jkSps, text: sps, other: p1)]
  for order in ["rsx", "rxs", "srx", "sxr", "xrs", "xsr"]:
    for seismic in [false, true]:
      keepSps(order, seismic)
  for c in cases:
    for seismic in [false, true]:
      staleLayer(c, seismic)
  for c in cases:
    reopenBefore(c)
  for seismic in [false, true]:
    replaceEntry(seismic)
  for c in cases:
    importFromInside(c)
    reimportBefore(c)
  for c in [cases[0], Case(name: "land.p1", guess: jkP1, told: jkP1, text: p1, other: sps)]:
    for order in ["rp", "pr", "rsp", "rps"]:
      for seismic in [false, true]:
        mergeP1(c, order, seismic)
  for c in cases:
    for seismic in [false, true]:
      refuseLoss(c, seismic)
    block kept:
      withFixtures fx:
        let config = fx.dir / "config"
        let field = fx.dir / "field"
        createDir(field)
        let original = field / c.name
        writeFile(original, c.text)
        let job = fx.dir / "Job"
        let copy = job / "survey" / "files" / c.name
        let store = job / "survey" / "survey.bin"
        block imported:
          var st = newProject(config, job, field)
          st.importIt(original, c)
          doAssert st.settle(st.kept), "not kept: " & st.story
          st.expectSix(c, "imported")
          st.shutdown()
        block reopened:
          var st = reopen(config, job)
          doAssert not st.said("made again from the copies"), st.story
          st.expectSix(c, "reopened")
          st.shutdown()
        block storeMissing:
          removeFile(store)
          var st = reopen(config, job)
          doAssert st.settle(st.project.doc.hasStore and fileExists(store) and
            st.jobs.active.len == 0), "the store was not made again: " & st.story
          st.expectSix(c, "store made again")
          st.shutdown()
        block updated:
          sleep 20 # a later modification time
          rewriteFile(original, c.text & c.text.splitLines()[0] & "\n")
          var st = reopen(config, job)
          doAssert st.settle(st.project.originals.len == 1 and
            st.project.originals[0].state == osChanged), "the change was not seen: " & st.story
          st.apply Command(kind: ckUpdateSurvey)
          doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0 and
            st.project.originals[0].state == osAsCopied), "not updated: " & st.story
          doAssert readFile(copy) == readFile(original)
          st.expectSix(c, "updated")
          st.shutdown()
        block updatedToTheOtherKind:
          sleep 20
          rewriteFile(original, c.other)
          let before = readFile(copy)
          var st = reopen(config, job)
          doAssert st.settle(st.project.originals.len == 1 and
            st.project.originals[0].state == osChanged), "the change was not seen: " & st.story
          st.apply Command(kind: ckUpdateSurvey)
          doAssert st.settle(st.jobs.active.len == 0 and
            st.said("but the project keeps it as " & $c.told)),
            "the original of the other kind was not refused: " & st.story
          doAssert readFile(copy) == before, "a refused update replaced the copy"
          doAssert st.project.doc.survey[0].kind == c.told
          doAssert st.project.doc.store.sources == 6, "a refused update changed the store"
          st.shutdown()
        block copyOfTheOtherKind:
          rewriteFile(copy, c.other)
          removeFile(store)
          var st = start(config)
          st.apply Command(kind: ckOpenProject, projectPath: job)
          doAssert st.settle(st.inProject and st.kept),
            "the copy of the other kind was not made again: " & st.story
          let other = Case(name: c.name, guess: c.told, told: c.guess)
          st.expectSix(other, "made again from a copy of the other kind")
          st.shutdown()
    block resumedImport:
      withFixtures fx:
        # an import cut short while it copies, taken up again at the next open
        let config = fx.dir / "config"
        let field = fx.dir / "field"
        createDir(field)
        let original = field / c.name
        writeFile(original, c.text)
        let job = fx.dir / "Job"
        let document = job / "project.nif"
        let copying = "copying " & c.name & " into the project"
        var interrupted = ""
        block cutShort:
          holdStep(copying)
          var st = newProject(config, job, field)
          st.importIt(original, c)
          doAssert st.settle(inStep(copying).len == 1 and
            st.project.doc.importing.allIt(it.known)), "the copy did not begin: " & st.story
          doAssert st.project.doc.importing[0].kind == c.told,
            "the import was recorded as " & $st.project.doc.importing[0].kind
          st.flushFiles()
          interrupted = readFile(document)
          st.shutdown(tick = proc () {.raises: [].} = releaseStep(copying))
        block resumed:
          removeDir(job / "survey")
          writeFile(document, interrupted)
          var st = start(config)
          st.apply Command(kind: ckOpenProject, projectPath: job)
          doAssert st.settle(st.inProject and st.kept and st.mapPoints == 6),
            "the import was not taken up: " & st.story
          st.expectSix(c, "resumed")
          st.shutdown()
    block withSeismic:
      withFixtures fx:
        # imported with a seismic file open: the join reads it
        let config = fx.dir / "config"
        let field = fx.dir / "field"
        createDir(field)
        let original = field / c.name
        writeFile(original, c.text)
        let job = fx.dir / "Job"
        var st = newProject(config, job, field)
        st.openShots()
        st.importIt(original, c, st.sessions[0].id)
        doAssert st.settle(st.kept), "not kept with a seismic file open: " & st.story
        st.expectSix(c, "imported with a seismic file open")
        st.shutdown()
        var again = reopen(config, job)
        again.expectSix(c, "reopened after an import with a seismic file open")
        again.shutdown()
    block fromTheMap:
      withFixtures fx:
        # on the map with no project (File > Open reads it by its bytes), then a new project
        # that takes the map's survey
        let config = fx.dir / "config"
        let field = fx.dir / "field"
        createDir(field)
        let original = field / c.name
        writeFile(original, c.text)
        let job = fx.dir / "Job"
        var st = start(config)
        st.apply Command(kind: ckLoadSurvey, paths: @[original])
        doAssert st.settle(st.mapPoints == 6 and st.jobs.active.len == 0),
          "not on the map: " & st.story
        st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field],
          useSurvey: true)
        doAssert st.settle(st.inProject and st.kept), "the map's survey was not kept: " & st.story
        st.expectSix(c, "a project made from the map")
        st.shutdown()
        var again = reopen(config, job)
        again.expectSix(c, "reopened after a project made from the map")
        again.shutdown()
  echo "tsurveykeptkind: ok"

when isMainModule: main()
