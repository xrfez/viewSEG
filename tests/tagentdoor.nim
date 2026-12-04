## The door admits by the live level, through `runCommand`.
##
## At look, change, keep and write: a look is admitted, a change from change up,
## a keep from keep up, and a write and a never at none. At keep the saved
## project file holds the data folder, the coordinate system when the library
## is present, and the vibrator profile. Browsing a project folder below keep
## lists it without opening the project or writing a lock. Clearing a survey
## the project keeps is a keep: applied from keep up,
## refused below keep. A reopen that names a demux folder is asked at write
## and not done until allowed, and below write the level sentence refuses it.
## Deleting a reference with no project is asked the same way, and the archive
## keeps it until allowed. With a project open, generating a reference and
## deleting one are keep: applied at keep with no ask, the file only in the
## project's references folder, and refused below keep.
##
## Seen to fail: with `doorWords` returning "" for a non-write, a subfolders at
## look was applied. With clearing a kept survey raised to write, a clear at
## change said "needs write" instead of "needs keep". When the file scan tried to open a
## project, a browse below keep was refused instead of listing its files. With remove, clear, remap,
## cell edit, undo and redo of a shot log classed write and named in `FileRefusal`,
## each was refused at keep and at write and the stored copy stayed as it was.
## At change and look each is refused with the level sentence. An import of a
## shot log is a keep: refused below keep, applied from keep up. With generating
## and deleting a reference classed write, a project open at keep was asked and
## the reference was not stored (referencesAreWhatTheProjectKeeps). With the removal's and the clear's Messages
## line taken out, or the clear's old "not touched" line back, the answer did not
## name the deleted shotlogs/ file (storedCopyRemovalIsSaid). With an
## ignored project folder falling through to the save, the project file was
## rewritten (ignoredKeepWritesNothing); with the shot layout write unguarded,
## the same layout again rewrote it (sameShotLayoutWritesNothing).
## With projectDrop in the command variant, browse accepted it and requested a restart.
## With the wait for survey work removed, a keep-level clear was refused while the
## imported survey was still being stored, leaving the survey in place.
## With the coordinate library check removed, keptInTheFile expected a successful
## look-up in a build without the library. With shutdown after the assertions, that
## failure left the project lock open during fixture cleanup on Windows.

import std/[json, os, strutils, times]
import viewSEG/core/[agentlevels, coords, nif, project, projectnif, references]
import viewSEG/core/state {.all.}
import viewSEG/remote/[schema, tools]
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
      if level < alWrite:
        st.refused(fe, write, ["\"export messages\"", "needs write", agentLevelWord(level)])
      else:
        let (applied, text) = st.give(fe, write)
        doAssert not applied, text
        doAssert parseJson(text)["status"].getStr == "asked", text
      st.refused(fe, never, ["\"settings\"", "preferences"])
      st.shutdown()

  block keptInTheFile:
    withFixtures fx:
      let job = fx.dir / "kept"
      let data = fx.dir / "field"
      createDir(data)
      var st = appIn(fx.dir / "config")
      defer: st.shutdown()
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
      st.agentLevel = alKeep
      st.admitted(fe, %*{"kind": "project folder", "folderAction": "add", "folderPath": data})
      doAssert nifString(data) in st.saved(job), "the project file did not hold the folder"
      st.admitted(fe, %*{"kind": "project crs", "crsCode": "EPSG:4326"})
      doAssert st.settle(st.jobs.active.len == 0), "the coordinate system look-up did not finish"
      when HaveCoords:
        doAssert st.said("(EPSG:4326), in degrees"), "the system was not looked up"
        doAssert "EPSG:4326" in st.saved(job), "the project file did not hold the system"
      else:
        doAssert st.said("this build has no coordinate library"), "the missing library was not reported"
        doAssert "EPSG:4326" notin st.saved(job), "the project file held an unchecked system"
      st.admitted(fe, %*{"kind": "vibrator profile", "vibProfile": {"harmonics": 7}})
      let nif = st.saved(job)
      doAssert "harmonics" in nif and "7" in nif, "the project file did not hold the profile"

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
      doAssert st.fileList.folder == job, "a browse below keep did not list the project folder"
      doAssert not st.inProject, "a browse below keep opened the project"
      doAssert not fileExists(lock), "a browse below keep created a lock"
      doAssert not st.said("needs keep"), "the listing asked to open a project"
      st.refused(fe, %*{"kind": "open project", "projectPath": job}, ["needs keep"])
      st.shutdown()

  block browseStaysInTheCurrentProject:
    withFixtures fx:
      let active = fx.dir / "active"
      let listed = fx.dir / "listed"
      createDir(listed)
      writeFile(documentOf(listed), projectDocument(ProjectDoc(name: "Listed")))
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: active)
      doAssert st.settle(st.inProject)
      st.relaunchOnProjectChange(true)
      st.agentLevel = alKeep
      let (applied, answer) = st.give(fe,
        %*{"kind": "browse", "paths": [listed], "projectDrop": true})
      doAssert st.settle(not st.fileList.scanning), "the listing did not end"
      doAssert not st.relaunchWanted, "agent browse requested a restart"
      doAssert not applied and "takes no field" in answer and "projectDrop" in answer, answer
      doAssert not commandSchema()["properties"].hasKey("projectDrop"),
        "the command schema exposed the drop flag"
      st.admitted(fe, %*{"kind": "browse", "paths": [listed]})
      doAssert st.settle(not st.fileList.scanning), "the listing did not end"
      doAssert st.fileList.folder == listed, "agent browse did not list the project folder"
      doAssert st.project.dir == active and not st.relaunchWanted,
        "agent browse left the current project"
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
      st.refused(fe, %*{"kind": "clear survey"}, ["\"clear survey\"", "needs keep"])
      doAssert st.project.doc.hasSurvey, "a refused clear dropped the survey"
      doAssert st.settle(not st.surveyBusy), "survey work did not finish"
      st.agentLevel = alKeep
      let (applied, answer) = st.give(fe, %*{"kind": "clear survey"})
      doAssert applied, answer
      doAssert not st.project.doc.hasSurvey, "a keep-level clear left the survey: " & answer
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
      let (applied, text) = st.give(fe, %*{"kind": "reopen", "reopenPath": path,
        "openChoice": {"demuxDir": copy}})
      doAssert not applied and parseJson(text)["status"].getStr == "asked", text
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
      let (applied, text) = st.give(fe, %*{"kind": "delete reference", "refId": id})
      doAssert not applied and parseJson(text)["status"].getStr == "asked", text
      doAssert st.references.entries.len == held, "a refused delete removed the reference"
      st.shutdown()

  block referencesAreWhatTheProjectKeeps:
    let gen = %*{"kind": "generate reference", "refGenerate": {
      "name": "kept", "law": "linear", "f1Hz": 8.0, "f2Hz": 40.0,
      "durationMs": 200.0, "dtMs": 2.0, "amplitude": 1.0}}
    withFixtures fx:
      let job = fx.dir / "refs-keep"
      var st = appIn(fx.dir / "refs-cfg")
      doAssert st.settle(st.referencesLoaded), "the archive was not read"
      let main = st.referencesHome
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject and st.referencesHome == referencesFolder(job)),
        st.log[st.log.len - 1].text
      doAssert st.referencesHome != main
      st.agentLevel = alChange
      st.refused(fe, gen, ["\"generate reference\"", "needs keep", "change"])
      doAssert st.references.entries.len == 0, "a refused generate stored a reference"
      st.agentLevel = alKeep
      let (applied, text) = st.give(fe, gen)
      doAssert applied and parseJson(text).hasKey("command"), text
      doAssert st.settle(st.references.entries.len == 1), st.log[st.log.len - 1].text
      let id = st.references.entries[0].id
      let file = st.references.entries[0].file
      doAssert st.references.entries[0].name == "kept" and id.len > 0 and file.len > 0
      doAssert fileExists(st.referencesHome / file), "not stored in the project archive"
      doAssert not fileExists(main / file), "stored in the program's own archive"
      st.agentLevel = alChange
      st.refused(fe, %*{"kind": "delete reference", "refId": id},
        ["\"delete reference\"", "needs keep"])
      doAssert st.references.entries.len == 1, "a refused delete removed the reference"
      doAssert fileExists(st.referencesHome / file)
      st.agentLevel = alKeep
      let (gone, goneText) = st.give(fe, %*{"kind": "delete reference", "refId": id})
      doAssert gone and parseJson(goneText).hasKey("command"), goneText
      doAssert st.settle(st.references.entries.len == 0), st.log[st.log.len - 1].text
      doAssert not fileExists(st.referencesHome / file), "a kept delete left the file"
      st.shutdown()

  block shotLogCopyIsWhatTheProjectKeeps:
    const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    proc stored(job: string): AppState =
      result = appIn(job & ".config")
      result.apply Command(kind: ckNewProject, projectPath: job)
      doAssert result.settle(result.inProject), result.log[result.log.len - 1].text
      result.apply Command(kind: ckImportShotLog, logPath: ShotSample)
      doAssert result.settle(result.shotLogCount == 1 and result.shotLogStored(0).len > 0 and
        result.jobs.active.len == 0), "the shot log was not stored"
    let edit = %*{"kind": "edit shot log cell", "logIndex": 0, "logRow": 0, "logCol": 0,
      "logCell": "A"}
    let asks = [
      %*{"kind": "remove shot log", "logIndex": 0},
      %*{"kind": "clear shot log"},
      %*{"kind": "remap shot log", "logIndex": 0},
      edit,
      %*{"kind": "undo shot log edit", "logIndex": 0},
      %*{"kind": "redo shot log edit", "logIndex": 0}]
    withFixtures fx:
      # at keep and at write each is admitted, and the copy changes as the command says
      for level in [alKeep, alWrite]:
        let job = fx.dir / ("kept" & $level)
        var st = stored(job)
        st.agentLevel = level
        let copy = job.partOf(st.shotLogStored(0).shotLogCopy)
        st.flushFiles()
        let first = readFile(copy)
        st.admitted(fe, edit)
        doAssert st.settle(st.shotCell(0, 0, 0) == "A" and st.jobs.active.len == 0)
        st.flushFiles()
        let edited = readFile(copy)
        doAssert edited != first, "the cell edit did not change the copy at " & $level
        st.admitted(fe, asks[4])
        doAssert st.settle(st.shotCell(0, 0, 0) != "A" and st.jobs.active.len == 0)
        st.flushFiles()
        doAssert readFile(copy) == first, "the undo did not restore the copy at " & $level
        st.admitted(fe, asks[5])
        doAssert st.settle(st.shotCell(0, 0, 0) == "A" and st.jobs.active.len == 0)
        st.flushFiles()
        doAssert readFile(copy) == edited, "the redo did not restore the edit at " & $level
        st.admitted(fe, asks[2])
        doAssert st.settle(st.jobs.active.len == 0)
        st.admitted(fe, asks[0])
        doAssert st.settle(st.shotLogCount == 0 and st.jobs.active.len == 0)
        st.flushFiles()
        doAssert not fileExists(copy), "the remove left the copy at " & $level
        st.shutdown()
      block clearAtKeep:
        let job = fx.dir / "cleared"
        var st = stored(job)
        let copy = job.partOf(st.shotLogStored(0).shotLogCopy)
        st.admitted(fe, asks[1])
        doAssert st.settle(st.shotLogCount == 0 and st.jobs.active.len == 0)
        st.flushFiles()
        doAssert not fileExists(copy), "the clear left the copy"
        st.shutdown()
      # below keep each is refused with the level sentence and the copy is untouched
      let job = fx.dir / "held"
      var st = stored(job)
      st.flushFiles()
      let copy = job.partOf(st.shotLogStored(0).shotLogCopy)
      let held = (readFile(copy), getLastModificationTime(copy))
      for level in [alChange, alLook]:
        st.agentLevel = level
        for ask in asks:
          st.refused(fe, ask, ["needs keep", "this run is at " & agentLevelWord(level),
            "Settings > Agent"])
          doAssert (readFile(copy), getLastModificationTime(copy)) == held,
            $ask & " changed the copy at " & $level
      # an import copies a file the agent names into the project: a keep
      for level in AgentLevel:
        st.agentLevel = level
        if level < alKeep:
          st.refused(fe, %*{"kind": "import shot log", "logPath": ShotSample},
            ["needs keep", agentLevelWord(level)])
          doAssert st.shotLogCount == 1, "an import was applied at " & $level
        else:
          st.admitted(fe, %*{"kind": "import shot log", "logPath": ShotSample})
          doAssert st.settle(st.shotLogCount > 1 and st.jobs.active.len == 0),
            "an import was not applied at " & $level
      st.shutdown()

  block storedCopyRemovalIsSaid:
    const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    withFixtures fx:
      for ask in [%*{"kind": "clear shot log"}, %*{"kind": "remove shot log", "logIndex": 0}]:
        let job = fx.dir / ("said " & ask["kind"].getStr)
        var st = appIn(job & ".config")
        st.apply Command(kind: ckNewProject, projectPath: job)
        doAssert st.settle(st.inProject)
        st.apply Command(kind: ckImportShotLog, logPath: ShotSample)
        doAssert st.settle(st.shotLogCount == 1 and st.shotLogStored(0).len > 0 and
          st.jobs.active.len == 0), "the shot log was not stored"
        let copy = job.partOf(st.shotLogStored(0).shotLogCopy)
        st.flushFiles()
        # the log is now read from the project's own copy
        st.apply Command(kind: ckCloseProject)
        doAssert st.settle(not st.inProject)
        st.apply Command(kind: ckOpenProject, projectPath: job)
        doAssert st.settle(st.inProject and st.shotLogCount == 1 and st.jobs.active.len == 0)
        let (applied, text) = st.give(fe, ask)
        doAssert applied, text
        doAssert st.settle(not fileExists(copy) and st.jobs.active.len == 0)
        doAssert "shotlogs/" & copy.extractFilename in text, $ask & ": " & text
        doAssert "project's own copy" in text, text
        doAssert "not opened or changed" in text, text
        doAssert "not touched" notin text, text
        doAssert fileExists(ShotSample), "the imported file was touched"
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
