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

import std/[algorithm, assertions, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[coords, identity, project, state, surveystore]
from viewSEG/core/flows/files import surveyBusy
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
  ## A project of an older build that kept `c` as its name's kind: its original imported
  ## again is kept as the kind of its bytes, in one entry.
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

proc main*() =
  ## Exercises import, Update and recovery with both survey formats.
  when not HaveCoords:
    echo "tsurveykeptkind: no coordinate library; not run"
    return
  installSteps()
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
