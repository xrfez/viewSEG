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
## - An original that now holds the other kind is refused by Update, which leaves the store
##   as it was; a copy whose bytes are the other kind is refused when the store is made from
##   it again, in words that name both kinds, and never shown as an empty layer.
##
## Not on Windows: placing land.p1's latitude and longitude needs nimProjStatic, built for
## Windows only with zig.
##
## Seen to fail: with `keepImport` keeping the window's guess (the kind not taken from the
## map's layer), "not kept: ... the copy survey/files/renamed.s holds SEG P1 records but the
## project keeps it as SPS"; with that and the kind check in `writeStore` both removed (the
## code before), "renamed.s was kept as SPS (imported)" (its store held no source); with
## the check alone removed, "the original of the other kind was not refused".

import std/[os, sequtils, strutils]
import parseSEG
import viewSEG/core/[coords, project, state]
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

proc main*() =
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
  for c in cases:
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
          doAssert st.settle(st.inProject and st.jobs.active.len == 0 and
            st.said("but the project keeps it as " & $c.told)),
            "the copy of the other kind was not refused: " & st.story
          doAssert st.said("holds " & $c.guess & " records"), st.story
          doAssert st.mapPoints == 0 and
            not st.survey.layers.toSeq.anyIt(it.origin == loSurveyFile),
            "the refused copy is a layer: " & st.story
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
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: Land.parentDir / "shots.sgy")
        doAssert st.settle(st.sessions.len == 1 and st.jobs.active.len == 0)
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
