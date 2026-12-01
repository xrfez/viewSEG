## A file output again under the same name, in a project (the user: "It is
## common for files to be output then an issue discovered and re-output. we
## wouldnt want to save anything for files like that. the discriminator for
## a file needs to be more than just its name."). What is remembered for a
## file, in the project's own records database
## (`<config>/records/projects/<id>-<folder hash>/records.vsdb`, never in the
## project's folder), is keyed by the file's content, never its name:
##
## - the edits made with a project open are in the records database, and the project's folder
##   has no folder of them;
## - the same size, the same first and last 64 KiB and the same modification time, one trace in
##   the middle re-processed: the stamp confirms it, the edits come back at once, no hash of
##   every byte is taken (what the stamp says is trusted);
## - the same size and ends, another modification time: the edits wait (refused, said "being
##   checked", none shown) for the hash of every byte; it tells another content, the file is
##   new, said ("holds other content": the edits stay that content's), and nothing is offered;
##   its own edits, once made, are not said about again when its time moves;
## - another size or other first bytes (the earlier output no hash needs to tell): its edits
##   are said once ("is not the file your edits were made on ... are not applied"), kept, and
##   listed with the file (`earlierOf`);
## - "Apply them to this file" (the offer's key as `listPath`) puts them on as one step, and
##   Undo takes them off; once applied they are not said or listed again at a later run;
## - a re-output with another number of traces: listed, its trace count kept so that applying
##   it is not offered;
## - a survey original touched (a new time, the same content) is as copied; one whose content
##   changed, the same size and ends, is changed.
##
## Seen to fail: with `lookOriginal` judging by the modification time, "a touched original is
## offered as changed".

import std/[os, strutils, times]
import viewSEG/core/[filesystem, identity, project, projectjobs, state]
import utils/[fixtures, records, steps, waiting]

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if part in e.text: return true
  false

proc showFile(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut), "not shown: " & path

proc killed(st: AppState; trace: int): bool = st.editsOf(0).has(teKilled, trace)

proc written(st: var AppState): bool =
  ## Every edit handed to the records database and answered, and no hash under way.
  st.settle(st.allWritten and st.jobs.active.len == 0)

proc settled(st: var AppState; path: string): bool =
  ## What is remembered of the open file at `path` is decided and nothing works on it.
  st.settle(st.decided(path) and not st.remembering(path).looking)

const Traces = 2000

proc main*() =

  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let a = field / "line7.sgy"
    copyFile(fx.manyTracesSegy(Traces, 40), a)
    let original = readFile(a)
    doAssert original.len > 4 * QuickSpan
    let job = fx.dir / "Job"
    let config = fx.dir / "config"
    # the re-output: one sample of a trace in the middle changed
    var b = original
    let at = 3600 + 1000 * (240 + 40 * 4) + 240 + 8
    b[at] = char(ord(b[at]) xor 0x40)
    doAssert b.len == original.len and b[0 ..< QuickSpan] == original[0 ..< QuickSpan] and
      b[^QuickSpan .. ^1] == original[^QuickSpan .. ^1]
    # a time the file system keeps exactly (a write of times keeps microseconds)
    let t0 = initTime(getTime().toUnix - 3600, 0)
    setLastModificationTime(a, t0)
    block made:
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.showFile(a)
      doAssert st.settled(a)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 5, st.sessions[0].base + 6], on: true)
      doAssert st.written
      doAssert st.recordState(a) == rsConfirmed, $st.recordState(a)
      doAssert st.settle(st.recordsReady)
      doAssert editsIn(st.recordsFile, a).lists[teKilled] == @[5, 6], dumpOf(st.recordsFile)
      doAssert editsAt(config, a).isEmpty, "the project's edits are in the user's database"
      doAssert not fileExists(job / "records.vsdb")
      doAssert not dirExists(job / "files"), "the project holds a folder of what is remembered"
      st.shutdown()

    block sameTime: # the same size, ends and time: the stamp confirms, no hash is taken
      writeFile(a, b)
      setLastModificationTime(a, t0)
      installSteps()
      holdStep("reading every byte")
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.showFile(a)
      doAssert st.settled(a)
      doAssert st.recordState(a) == rsConfirmed and st.killed(5) and st.killed(6),
        "the edits did not come back at once"
      doAssert not st.editsChecking(a)
      doAssert inStep("reading every byte").len == 0, "a hash was taken"
      releaseStep("reading every byte")
      doAssert st.earlierOf(a).len == 0
      st.shutdown()

    block otherTime: # the same size and ends, a new time: never applied
      writeFile(a, b)
      holdStep("reading every byte")
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: a)
      doAssert st.settle(st.sessions.len >= 1 and st.sessions[^1].path == a and
        st.recordState(a) == rsChecking and inStep("reading every byte").len == 1),
        "not checked: " & $st.recordState(a)
      doAssert st.editsChecking(a) and "being checked" in st.checkingWords(a)
      doAssert not st.killed(5), "applied before the hash"
      releaseStep("reading every byte")
      doAssert st.settle(st.recordState(a) == rsNew), $st.recordState(a)
      doAssert not st.killed(5) and not st.editsChecking(a)
      doAssert st.said("holds other content"), "not said"
      doAssert st.earlierOf(a).len == 0, "an earlier output the hash told apart was offered"
      st.shutdown()

    block appliedThenReopened:
      # Output again with other ends (another quick identity): the earlier
      # output is listed and said; after "Apply them to this file" it is not
      # said or listed again at the next run.
      var d = original
      d[10] = char(ord(d[10]) xor 0x01)
      writeFile(a, d)
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.showFile(a)
      doAssert st.settle(st.earlierOf(a).len >= 1 and st.said("not applied")),
        "not listed and said the first time"
      var doc = ""
      for c in st.earlierOf(a):
        if c.edits.lists[teKilled].len == 2: doc = c.doc
      doAssert doc.len > 0, "the earlier output with the two kills is not listed"
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: doc)
      doAssert st.settle(st.killed(5) and st.killed(6)), "Apply did not apply them"
      # one step, which Undo takes back
      st.apply Command(kind: ckUndoEdit, panel: MainPanel)
      doAssert st.settle(not st.killed(5) and not st.killed(6)), "Undo did not take them back"
      st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: doc)
      doAssert st.settle(st.killed(5) and st.killed(6)), "Apply again did not apply them"
      doAssert st.written
      st.shutdown()
      var again = start(config)
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject)
      again.showFile(a)
      doAssert again.settled(a)
      doAssert again.killed(5) and again.recordState(a) == rsConfirmed
      doAssert not again.said("not applied"), "the applied earlier output is said again"
      for c in again.earlierOf(a):
        doAssert c.edits.lists[teKilled].len != 2, "the applied earlier output is listed again"
      again.shutdown()

    block movedTime:
      # The same size and ends, another content, the time moved: new, said once; its own edit
      # is remembered by its content, so when the time moves again the hash tells it and
      # nothing is said.
      let t1 = initTime(t0.toUnix + 100, 0)
      let t2 = initTime(t0.toUnix + 200, 0)
      writeFile(a, b)
      setLastModificationTime(a, t1)
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.showFile(a)
      doAssert st.settle(st.recordState(a) == rsNew), $st.recordState(a)
      doAssert st.said("holds other content")
      doAssert not st.killed(5)
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 9], on: true)
      doAssert st.written
      st.shutdown()
      setLastModificationTime(a, t2)
      var again = start(config)
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject)
      again.showFile(a)
      doAssert again.settle(again.recordState(a) == rsConfirmed and again.killed(9) and
        again.jobs.active.len == 0)
      doAssert not again.killed(5)
      doAssert not again.said("holds other content"), "its own content was said to be another"
      again.shutdown()

    block otherTraces: # output again with fewer traces: listed, not offered
      copyFile(fx.manyTracesSegy(Traces - 1, 40), a)
      var st = start(config)
      st.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.showFile(a)
      doAssert st.settled(a)
      doAssert st.settle(st.earlierOf(a).len >= 1), "the earlier output is not listed"
      for c in st.earlierOf(a):
        doAssert c.traces == Traces and st.sessions[0].len == Traces - 1
        doAssert not sameData(c.identity, st.remembering(a).identity),
          "the file's own document listed as an earlier output"
      doAssert not st.killed(5)
      # edits of its own: theirs, and never listed as an earlier output's
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 9], on: true)
      doAssert st.written
      doAssert st.recordState(a) == rsConfirmed
      st.shutdown()
      var again = start(config)
      again.apply Command(kind: ckOpenProject, projectPath: job)
      doAssert again.settle(again.inProject)
      again.showFile(a)
      doAssert again.settle(again.killed(9) and again.recordState(a) == rsConfirmed and
        again.jobs.active.len == 0)
      for c in again.earlierOf(a):
        doAssert not sameData(c.identity, again.remembering(a).identity),
          "the file's own document listed as an earlier output"
      again.shutdown()

    block surveyOriginals: # by content, not by time
      let src = fx.dir / "s.sps"
      writeFile(src, original)
      var t: Time
      let id = quickIdentity(src, t)
      let copy = SurveyCopy(kind: jkSps, copy: "survey/files/s.sps",
        original: ProjectPath(absolute: src), size: id.size, modified: t, quick: id.quick,
        full: fullHash(src))
      setLastModificationTime(src, t + initDuration(seconds = 30))
      doAssert lookOriginal(copy, job).state == osAsCopied,
        "a touched original is offered as changed"
      writeFile(src, b)
      doAssert lookOriginal(copy, job).state == osChanged, "a changed middle is not seen"
      # found changed by a read of every byte: not read again until its time moves
      var reads = 0
      let counting = proc (done, total: int64): bool {.gcsafe.} =
        {.cast(gcsafe).}:
          inc reads
        true
      let first = lookOriginal(copy, job, counting)
      doAssert first.state == osChanged and first.readChanged and reads > 0, "not read whole"
      var known = copy
      known.changedModified = first.modified
      reads = 0
      let second = lookOriginal(known, job, counting)
      doAssert second.state == osChanged and reads == 0, "read whole again at the next open"
      setLastModificationTime(src, first.modified + initDuration(seconds = 30))
      reads = 0
      discard lookOriginal(known, job, counting)
      doAssert reads > 0, "not read after its time moved"
  echo "tprojectoutputs: done"

when isMainModule:
  main()
