## The door admits by the live level, through `runCommand`.
##
## At look, change, keep and write: a look is admitted, a change from change up,
## a keep from keep up, and a write and a never at none. At keep the saved
## project file holds the data folder, the coordinate system and the vibrator
## profile. Browsing a project folder below keep opens nothing and writes no
## lock. Clearing a survey the project keeps, and a reopen that names a demux
## folder, are refused: each would write a file, and the asking step is not
## built. Deleting a reference is refused the same way, and the archive keeps it.
##
## Seen to fail: with `doorWords` returning "" for a non-write, a subfolders at
## look was applied. With `openProject` submitting the job for an agent below
## keep, the log did not say the open needs keep. With remove, clear, remap,
## cell edit, undo and redo of a shot log classed keep and not in `FileRefusal`,
## each was applied at keep and at write and the stored copy changed. With an
## ignored project folder falling through to the save, the project file was
## rewritten (ignoredKeepWritesNothing); with the shot layout write unguarded,
## the same layout again rewrote it (sameShotLayoutWritesNothing).

import std/[json, os, strutils, times]
import viewSEG/core/[agentlevels, project, references, state]
import viewSEG/remote/tools
import utils/[fixtures, waiting]

proc appIn(dir: string): AppState =
  createDir(dir)
  result = initAppState()
  result.rememberFilesIn(dir)

proc textOf(raw: string): string =
  parseJson(raw)["content"][0]["text"].getStr

proc give(st: var AppState; fe: Frontend; command: JsonNode): tuple[applied: bool; text: string] =
  var applied = false
  let raw = st.runCommand(fe, $command, applied)
  (applied, textOf(raw))

proc refused(st: var AppState; fe: Frontend; command: JsonNode; parts: openArray[string]) =
  let (applied, text) = st.give(fe, command)
  doAssert not applied, $command & ": " & text
  for p in parts:
    doAssert p in text, $command & " missing \"" & p & "\": " & text

proc admitted(st: var AppState; fe: Frontend; command: JsonNode) =
  let (applied, text) = st.give(fe, command)
  doAssert applied, $command & ": " & text

proc said(st: AppState; part: string): bool =
  for e in st.log:
    if part in e.text: return true
  false

proc saved(st: var AppState; dir: string): string =
  st.flushFiles()
  readFile(dir / ProjectFileName)

proc sps(paths: varargs[string]): seq[JoinFile] =
  for p in paths: result.add JoinFile(path: p, kind: jkSps)

proc main*() =
  let fe = Frontend()
  let scratch = currentSourcePath().parentDir.parentDir / ".scratch" / "tagentdoor"
  let look = %*{"kind": "list references"}
  let change = %*{"kind": "subfolders", "subfolders": true}
  let keep = %*{"kind": "project folder", "folderAction": "add", "folderPath": scratch / "data"}
  let write = %*{"kind": "export messages"}
  let never = %*{"kind": "settings"}

  block theDoor:
    for level in AgentLevel:
      var st = appIn(scratch / $level)
      st.agentLevel = level
      st.admitted(fe, look)
      if level < alChange:
        st.refused(fe, change, ["\"subfolders\"", "needs change", agentLevelWord(level),
          "Settings > Agent"])
      else:
        st.admitted(fe, change)
      if level < alKeep:
        st.refused(fe, keep, ["\"project folder\"", "needs keep", agentLevelWord(level),
          "Settings > Agent"])
      else:
        st.admitted(fe, keep)
      st.refused(fe, write, ["\"export messages\"", "writes a file", "asking step"])
      st.refused(fe, never, ["\"settings\"", "preferences"])
      st.shutdown()

  block keptInTheFile:
    withFixtures fx:
      let job = fx.dir / "kept"
      let data = fx.dir / "field"
      createDir(data)
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
      st.agentLevel = alKeep
      st.admitted(fe, %*{"kind": "project folder", "folderAction": "add", "folderPath": data})
      doAssert data in st.saved(job), "the project file did not hold the folder"
      st.admitted(fe, %*{"kind": "project crs", "crsCode": "EPSG:4326"})
      doAssert st.settle(st.said("(EPSG:4326), in degrees")), "the system was not looked up"
      doAssert "EPSG:4326" in st.saved(job), "the project file did not hold the system"
      st.admitted(fe, %*{"kind": "vibrator profile", "vibProfile": {"harmonics": 7}})
      let nif = st.saved(job)
      doAssert "harmonics" in nif and "7" in nif, "the project file did not hold the profile"
      st.shutdown()

  block browseWritesNoLock:
    withFixtures fx:
      let job = fx.dir / "browsed"
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject)
      # closing lets the lock go but leaves the file; a browse must not make one
      let lock = job / LockName
      if fileExists(lock): removeFile(lock)
      st.agentLevel = alChange
      st.admitted(fe, %*{"kind": "browse", "paths": [job]})
      doAssert st.settle(not st.fileList.scanning), "the listing did not end"
      doAssert not st.inProject, "a browse below keep opened the project"
      doAssert not fileExists(lock), "a browse below keep created a lock"
      doAssert st.said("needs keep"), "the open was not refused"
      st.shutdown()

  block clearSurveyIsAWrite:
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      let record = field / "stations.sgd"
      moveFile(fx.stationsSegd(), record)
      let survey = fx.surveySps()
      let job = fx.dir / "surveyed"
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: sps(survey.s, survey.r, survey.x), joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(st.project.doc.hasSurvey and not st.importing), "the survey was not kept"
      st.agentLevel = alChange
      st.refused(fe, %*{"kind": "clear survey"}, ["\"clear survey\"", "writes a file",
          "asking step"])
      doAssert st.project.doc.hasSurvey, "a refused clear dropped the survey"
      st.agentLevel = alWrite
      st.refused(fe, %*{"kind": "clear survey"}, ["writes a file", "asking step"])
      doAssert st.project.doc.hasSurvey, "a write-level clear dropped the survey"
      st.shutdown()

  block ignoredKeepWritesNothing:
    withFixtures fx:
      let field = fx.dir / "field"
      createDir(field)
      let record = field / "stations.sgd"
      moveFile(fx.stationsSegd(), record)
      let survey = fx.surveySps()
      let job = fx.dir / "ignored"
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
      doAssert st.settle(st.inProject)
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: sps(survey.s, survey.r, survey.x), joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(st.project.doc.hasSurvey and not st.importing), "the survey was not kept"
      st.flushFiles()
      let stray = job / "survey" / "files" / "stray.sps"
      copyFile(survey.s, stray)
      let store = job / SurveyStoreName
      let nif = job / ProjectFileName
      let held = (readFile(store), getLastModificationTime(store), readFile(nif),
        getLastModificationTime(nif))
      st.agentLevel = alKeep
      let asks = [
        %*{"kind": "project folder", "folderAction": "add", "folderPath": ""},
        %*{"kind": "project folder", "folderAction": "remove",
          "folderPath": fx.dir / "nowhere"},
        %*{"kind": "project folder", "folderAction": "add", "folderPath": job / "inside"}]
      for ask in asks:
        let (applied, text) = st.give(fe, ask)
        doAssert applied, $ask & ": " & text
        st.flushFiles()
        doAssert fileExists(stray), $ask & " deleted the unused survey copy"
        doAssert readFile(store) == held[0] and getLastModificationTime(store) == held[1],
          $ask & " rewrote the survey store"
        doAssert readFile(nif) == held[2] and getLastModificationTime(nif) == held[3],
          $ask & " rewrote the project file"
      st.shutdown()

  block demuxIsAWrite:
    withFixtures fx:
      let path = fx.surveySegy()
      let copy = fx.dir / "demuxed"
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.agentLevel = alWrite
      st.refused(fe, %*{"kind": "reopen", "reopenPath": path,
        "openChoice": {"demuxDir": copy}}, ["\"reopen\"", "writes a file", "asking step"])
      doAssert not dirExists(copy), "a refused reopen wrote a demux folder"
      st.shutdown()

  block deleteReferenceIsAWrite:
    withFixtures fx:
      var st = appIn(fx.dir / "config")
      doAssert st.settle(st.referencesLoaded), "the archive was not read"
      st.apply Command(kind: ckGenerateReference, refGenerate: GeneratedReference(
        name: "door", law: rlLinear, f1Hz: 8, f2Hz: 40, durationMs: 200, dtMs: 2,
        amplitude: 1))
      doAssert st.settle(st.references.entries.len >= 1), st.log[st.log.len - 1].text
      var id = ""
      for e in st.references.entries:
        if e.name == "door": id = e.id
      doAssert id.len > 0
      let held = st.references.entries.len
      st.agentLevel = alWrite
      st.refused(fe, %*{"kind": "delete reference", "refId": id},
        ["\"delete reference\"", "writes a file", "asking step"])
      doAssert st.references.entries.len == held, "a refused delete removed the reference"
      st.shutdown()

  block shotLogCopyIsAWrite:
    const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    withFixtures fx:
      let job = fx.dir / "shot"
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
      st.apply Command(kind: ckImportShotLog, logPath: ShotSample)
      doAssert st.settle(st.shotLogCount == 1 and st.shotLogStored(0).len > 0 and
        st.jobs.active.len == 0), "the shot log was not stored"
      st.apply Command(kind: ckEditShotCell, logIndex: 0, logRow: 0, logCol: 0, logCell: "A")
      doAssert st.settle(st.shotCell(0, 0, 0) == "A" and st.jobs.active.len == 0)
      st.apply Command(kind: ckEditShotCell, logIndex: 0, logRow: 0, logCol: 0, logCell: "B")
      doAssert st.settle(st.shotCell(0, 0, 0) == "B" and st.jobs.active.len == 0)
      st.apply Command(kind: ckUndoShotEdit, logIndex: 0)
      doAssert st.settle(st.shotCell(0, 0, 0) == "A" and st.jobs.active.len == 0)
      st.flushFiles()
      let copy = job.partOf(st.shotLogStored(0).shotLogCopy)
      let held = (readFile(copy), getLastModificationTime(copy))
      let asks = [
        %*{"kind": "remove shot log", "logIndex": 0},
        %*{"kind": "clear shot log"},
        %*{"kind": "remap shot log", "logIndex": 0},
        %*{"kind": "edit shot log cell", "logIndex": 0, "logRow": 0, "logCol": 0,
          "logCell": "NO"},
        %*{"kind": "undo shot log edit", "logIndex": 0},
        %*{"kind": "redo shot log edit", "logIndex": 0}]
      for level in [alKeep, alWrite]:
        st.agentLevel = level
        for ask in asks:
          st.refused(fe, ask, ["writes a file", "asking step"])
          doAssert (readFile(copy), getLastModificationTime(copy)) == held,
            $ask & " changed the copy at " & $level
      st.shutdown()

  block sameShotLayoutWritesNothing:
    const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    withFixtures fx:
      let job = fx.dir / "layout"
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
      st.apply Command(kind: ckImportShotLog, logPath: ShotSample)
      doAssert st.settle(st.shotLogCount == 1 and st.shotLogStored(0).len > 0 and
        st.jobs.active.len == 0), "the shot log was not stored"
      st.agentLevel = alKeep
      let layout = ShotLayout(columns: @[ShotColumnLayout(name: "sequence", width: 4.0)])
      st.apply Command(kind: ckShotLayout, origin: coAgent, slogIndex: 0, slogLayout: layout)
      doAssert st.saved(job).len > 0
      let nif = job / ProjectFileName
      let held = (readFile(nif), getLastModificationTime(nif))
      st.apply Command(kind: ckShotLayout, origin: coAgent, slogIndex: 0, slogLayout: layout)
      st.flushFiles()
      doAssert (readFile(nif), getLastModificationTime(nif)) == held,
        "the same layout again rewrote the project file"
      st.shutdown()

  echo "tagentdoor: done"

when isMainModule:
  main()
