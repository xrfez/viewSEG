## What is remembered about the edits of a file with a project open (the user: "we wouldnt want
## to save anything for files like that. the discriminator for a file needs to be more than
## just its name."): it is the program's own records database
## (`<config>/records/records.vsdb`), keyed by the file's content, and never the project's
## folder (a project has no folder of edits):
##
## - edits made in a project are kept across the project's close and reopen, and across runs,
##   confirmed by the file's stamp; the project's folder holds nothing of them;
## - the same edits come back with no project open, and in another project: they are the
##   content's, not the project's;
## - a file output again with other first bytes: the earlier output's edits are offered with
##   the file, not applied; Apply (one step, Undo takes it back) and Forget (the content is
##   removed from the database, and offered no more) are the user's;
## - a project another program has open is read-only: its edits still go to the user's own
##   records database, and the other program's records are left as they were;
## - two paths of one content (a copy with the same time) open at once share their edits, which
##   are one row of the database.

import std/[os, sequtils, strutils, times]
import viewSEG/core/[edits, identity, project, projectjobs, state]
import utils/[fixtures, records, waiting]

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if part in e.text: return true
  false

proc showFile(st: var AppState; path: string) =
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.anyIt(it.path == path) and st.sessions[^1].path == path and
    st.panel(MainPanel).laidOut and st.decided(path) and not st.remembering(path).looking),
    "not shown: " & path & " (" & $st.recordState(path) & ")"

proc killed(st: AppState; trace: int): bool = st.editsOf(0).has(teKilled, trace)

proc kill(st: var AppState; trace: int) =
  st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
    edited: @[st.sessions[0].base + trace], on: true)

proc written(st: var AppState): bool =
  ## Every edit handed to the records database and answered, and no hash under way.
  st.settle(st.allWritten and st.jobs.active.len == 0)

proc openProject(st: var AppState; job: string) =
  st.apply Command(kind: ckOpenProject, projectPath: job)
  doAssert st.settle(st.inProject and st.projectOpening.len == 0), "the project did not open"

const Traces = 2000

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let a = field / "line7.sgy"
    copyFile(fx.manyTracesSegy(Traces, 40), a)
    let original = readFile(a)
    let job = fx.dir / "Job"
    let config = fx.dir / "config"
    let t0 = initTime(getTime().toUnix - 3600, 0)
    setLastModificationTime(a, t0)

    proc made(config, job: string; trace = 5) =
      ## A run that starts the project `job`, shows `a` and kills `trace`.
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.showFile(a)
      st.kill trace
      doAssert st.written
      doAssert st.recordState(a) == rsConfirmed, $st.recordState(a)
      st.shutdown()

    block keptAcrossProject:
      made(config, job)
      doAssert editsAt(config, a).lists[teKilled] == @[5], dumpRows(config)
      doAssert not dirExists(job / "files"), "the project holds a folder of what is remembered"
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      doAssert st.recordState(a) == rsConfirmed and st.killed(5), "not kept across runs"
      # closed and opened again in the same run
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      st.openProject(job)
      st.showFile(a)
      doAssert st.recordState(a) == rsConfirmed and st.killed(5), "not kept across a reopen"
      st.kill 6
      doAssert st.written
      st.shutdown()
      doAssert editsAt(config, a).lists[teKilled] == @[5, 6], dumpRows(config)
      doAssert countsIn(config).contents == 1, dumpRows(config)
      doAssert not dirExists(job / "files")

    block notTheProjects:
      var plain = start(config) # no project
      plain.showFile(a)
      doAssert plain.killed(5) and plain.killed(6), "the edits are the project's"
      plain.shutdown()
      let other = fx.dir / "Other"
      var st = start(config)
      st.apply Command(kind: ckNewProject, projectPath: other, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.showFile(a)
      doAssert st.killed(5) and st.killed(6), "another project does not see the edits"
      st.shutdown()
      doAssert countsIn(config).contents == 1, dumpRows(config)

    block earlierOutput: # other first bytes: offered, applied or forgotten by the user
      removeDir(config)
      removeDir(job)
      made(config, job)
      var d = original
      d[10] = char(ord(d[10]) xor 0x01)
      rewriteFile(a, d)
      block applied:
        var st = start(config)
        st.openProject(job)
        st.showFile(a)
        doAssert st.recordState(a) == rsNew and not st.killed(5), "applied by itself"
        doAssert st.earlierOf(a).len == 1 and st.said("not applied"), "not offered and said"
        let c = st.earlierOf(a)[0]
        doAssert not c.unconfirmed and c.edits.lists[teKilled] == @[5]
        st.apply Command(kind: ckImportEdits, panel: MainPanel, listPath: c.doc)
        doAssert st.settle(st.killed(5)), "Apply did not apply it"
        st.apply Command(kind: ckUndoEdit, panel: MainPanel)
        doAssert st.settle(not st.killed(5)), "Undo did not take it back"
        doAssert st.written
        let before = countsIn(config).contents
        st.apply Command(kind: ckForgetFiles, forget: @[c.doc])
        doAssert st.settle(st.earlierOf(a).len == 0), "Forget left it offered"
        doAssert st.written
        doAssert countsIn(config).contents == before - 1 and rowsWithEdits(config).len == 0,
          dumpRows(config)
        st.shutdown()
      block next:
        var st = start(config)
        st.openProject(job)
        st.showFile(a)
        doAssert st.earlierOf(a).len == 0 and not st.killed(5), "the forgotten output came back"
        st.shutdown()

    block readOnlyProject: # another program has the project: its edits go to the user's database
      removeDir(config)
      removeDir(job)
      rewriteFile(a, original)
      setLastModificationTime(a, t0)
      let configHolder = fx.dir / "config-holder"
      let configOther = fx.dir / "config-other"
      var holder = start(configHolder)
      holder.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert holder.settle(holder.inProject and holder.jobs.active.len == 0)
      holder.flushFiles()
      var other = start(configOther)
      other.openProject(job)
      doAssert other.project.readOnly, "the project is not read-only"
      other.showFile(a)
      other.kill 8
      doAssert other.written
      doAssert other.killed(8)
      doAssert editsAt(configOther, a).lists[teKilled] == @[8], dumpRows(configOther)
      doAssert not dirExists(job / "files"), "a read-only project got a folder of edits"
      doAssert editsAt(configHolder, a).isEmpty, "the other program's records were written"
      other.shutdown()
      holder.shutdown()

    block twoPaths: # a copy with the same time: one content, one row, shared edits
      removeDir(config)
      removeDir(job)
      made(config, job)
      let c = field / "line7-again.sgy"
      copyFile(a, c)
      setLastModificationTime(c, t0)
      var st = start(config)
      st.openProject(job)
      st.showFile(a)
      st.showFile(c)
      doAssert st.recordState(a) == rsConfirmed and st.recordState(c) == rsConfirmed
      doAssert st.killed(5), "the copy lacks the edits of its content"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[st.sessions.high].base + 9], on: true)
      doAssert st.written
      doAssert st.killed(9)
      st.showFile(a)
      doAssert st.killed(5) and st.killed(9), "the two paths do not share their edits"
      st.shutdown()
      doAssert countsIn(config).contents == 1, dumpRows(config)
      doAssert editsAt(config, c).lists[teKilled] == @[5, 9], dumpRows(config)
      removeFile(c)
  echo "tprojectedits: done"

when isMainModule:
  main()
