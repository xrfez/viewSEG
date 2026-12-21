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
## each was refused at keep and at write and the shot table stayed as it was.
## At change and look each is refused with the level sentence. An import of a
## shot log is a keep: refused below keep, applied from keep up. With generating
## and deleting a reference classed write, a project open at keep was asked and
## the reference was not stored (referencesAreWhatTheProjectKeeps). With an
## ignored project folder falling through to the save, the project file was
## rewritten (ignoredKeepWritesNothing); with the shot layout write unguarded,
## the same layout again rewrote it (sameShotLayoutWritesNothing).
## With projectDrop in the command variant, browse accepted it and requested a restart.
## With the wait for survey work removed, a keep-level clear was refused while the
## imported survey was still being stored, leaving the survey in place.
## With the coordinate library check removed, keptInTheFile expected a successful
## look-up in a build without the library. With shutdown after the assertions, that
## failure left the project lock open during fixture cleanup on Windows.

## Applying an all-missing replace cleared the selection. Reporting it as a partial
## selection lost the ignored reply. Treating an empty replace as all skipped kept the
## selection. Passing through an out-of-range index kept an invalid point. Removing
## the warning's count check reported skipped points for a valid selection.
## Reading a binary survey file missed the rows retained after a refused clear.

import std/[assertions, intsets, json, options, os, strutils, times]
import viewSEG/core/[agentlevels, coords, nif, project, projectnif, references]
import viewSEG/core/state {.all.}
import viewSEG/remote/[schema, tools]
from viewSEG/core/shotlog import crSequence
import viewSEG/core/records/surveyparts
import viewSEG/core/store/db
import utils/[fixtures, records, waiting]

proc heldFiles(st: AppState): seq[HeldSurveyFile] =
  var files: seq[HeldSurveyFile] = @[]
  readDb(st.recordsFile, proc (db: Database) = files = db.heldSurveyFiles())
  result = files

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

  block selectsOnlyValidMapPoints:
    withFixtures fx:
      var st = appIn(fx.dir / "config")
      defer: st.shutdown()
      st.agentLevel = alChange
      st.apply Command(kind: ckOpen, paths: @[fx.surveySegy()])
      doAssert st.settle(st.jobs.active.len == 0 and st.sessions.len == 1),
        "the survey file did not open"
      let map = parseJson(textOf(st.stateReport(fe, """{"parts":["map"]}""")))["map"]
      let layers = map["layers"]
      doAssert layers.len == 2, $layers
      let shown = %*{"layer": layers[0]["layer"], "role": layers[0]["mapLayer"]["role"],
        "point": 0}
      let hidden = %*{"layer": layers[1]["layer"], "role": layers[1]["mapLayer"]["role"],
        "point": 0}
      st.admitted(fe, %*{"kind": "map layer", "mapLayer": layers[1]["mapLayer"], "shown": false})
      let afterHide = parseJson(textOf(st.stateReport(fe, """{"parts":["map"]}""")))["map"]
      doAssert not afterHide["layers"][1]["shown"].getBool, "the layer was not hidden"
      let gone = %*{"layer": 9000, "role": "source", "point": 0}
      let alsoGone = %*{"layer": 9001, "role": "receiver", "point": 0}
      st.admitted(fe, %*{"kind": "select points", "points": [shown, hidden]})
      st.apply Command(kind: ckSelect, traces: @[st.sessions[0].base], mode: smAdd)
      let points = st.selection.points
      let traces = st.selection.selected
      doAssert points.len == 2 and traces.len > 0, "the fixture needs points and traces selected"
      let (_, ignoredText) = st.give(fe, %*{"kind": "select points", "points": [gone, alsoGone]})
      doAssert st.selection.points == points and st.selection.selected == traces,
        "all-missing replace cleared the selection"
      doAssert parseJson(ignoredText)["ignored"].getBool,
        "an all-missing replace was not reported as ignored"
      doAssert "no matching layer and point index for 2 points" in ignoredText, ignoredText

      let outOfRange = %*{"layer": shown["layer"], "role": shown["role"], "point": 999999}
      let (applied, text) = st.give(fe,
        %*{"kind": "select points", "points": [gone, shown, hidden, alsoGone, outOfRange]})
      doAssert applied, text
      doAssert st.selection.points == points,
        "select points kept a point from an unknown layer or with an out-of-range index"
      doAssert st.selection.points[0].layer.int == shown["layer"].getInt and
        $st.selection.points[0].role == shown["role"].getStr and
        st.selection.points[1].layer.int == hidden["layer"].getInt and
        $st.selection.points[1].role == hidden["role"].getStr,
        "select points dropped a shown or hidden layer's point"
      doAssert not parseJson(text)["ignored"].getBool, text
      doAssert "Left out 3 points with missing layers or out-of-range indexes." in text, text
      let (validApplied, validText) = st.give(fe,
        %*{"kind": "select points", "points": [shown, hidden]})
      doAssert validApplied, validText
      doAssert "Left out" notin validText, "a valid selection reported skipped points"
      let (emptyApplied, emptyText) = st.give(fe, %*{"kind": "select points", "points": []})
      doAssert emptyApplied and not parseJson(emptyText)["ignored"].getBool, emptyText
      doAssert st.selection.points.len == 0 and st.selection.selectedCount == 0,
        "an empty replace did not clear the selection"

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
      doAssert st.settle(st.project.surveyHeld and not st.importing), "the survey was not kept"
      let before = st.heldFiles()
      doAssert before.len == 4
      st.agentLevel = alChange
      st.refused(fe, %*{"kind": "clear survey"}, ["\"clear survey\"", "needs keep"])
      doAssert st.project.surveyHeld, "a refused clear dropped the survey"
      doAssert st.settle(not st.surveyBusy), "survey work did not finish"
      doAssert st.heldFiles() == before, "a refused clear changed the held files"
      st.agentLevel = alKeep
      let (applied, answer) = st.give(fe, %*{"kind": "clear survey"})
      doAssert applied, answer
      doAssert not st.project.surveyHeld, "a keep-level clear left the survey: " & answer
      doAssert st.settle(not st.surveyBusy) and st.heldFiles().len == 0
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
      doAssert st.settle(st.project.surveyHeld and not st.importing), "the survey was not kept"
      st.flushFiles()
      let files = st.heldFiles()
      doAssert files.len == 4
      let nif = job / ProjectFileName
      let held = (readFile(nif), getLastModificationTime(nif))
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
        doAssert st.heldFiles() == files, $ask & " rewrote the held survey"
        doAssert (readFile(nif), getLastModificationTime(nif)) == held,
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

  block shotTableIsWhatTheProjectKeeps:
    const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    proc first(st: AppState): string =
      ## The sequence of the shot table's first shot, as text; "" before it is read.
      let table = st.shotTableView
      if table == nil or table.view.rows.len == 0: "" else: $table.view.rows[0].sequence
    proc stored(job: string): AppState =
      result = appIn(job & ".config")
      result.apply Command(kind: ckNewProject, projectPath: job)
      doAssert result.settle(result.inProject), result.log[result.log.len - 1].text
      result.apply Command(kind: ckImportShotLog, logPath: ShotSample)
      doAssert result.settle(result.shotTableListed and result.first.len > 0 and
        result.jobs.active.len == 0), "the shot log was not stored"
    proc editOf(st: AppState): JsonNode =
      ## The edit of the first shot's sequence, by the table's column of it.
      %*{"kind": "edit shot log cell", "logRow": 0,
        "logCol": st.shotTableView[].columnFor(crSequence, ""), "logCell": "77"}
    let asks = [
      %*{"kind": "clear shot log"},
      %*{"kind": "edit shot log cell", "logRow": 0, "logCol": 0, "logCell": "77"},
      %*{"kind": "undo shot log edit"},
      %*{"kind": "redo shot log edit"}]
    withFixtures fx:
      # at keep and at write each is admitted, and the shot table changes as the command
      # says; no copy of the log is written into the project
      for level in [alKeep, alWrite]:
        let job = fx.dir / ("kept" & $level)
        var st = stored(job)
        st.agentLevel = level
        let was = st.first
        st.admitted(fe, st.editOf)
        doAssert st.settle(st.first == $some(77'i64) and st.jobs.active.len == 0),
          "the cell edit did not change the shot table at " & $level
        st.admitted(fe, asks[2])
        doAssert st.settle(st.first == was and st.jobs.active.len == 0),
          "the undo did not restore the shot table at " & $level
        st.admitted(fe, asks[3])
        doAssert st.settle(st.first == $some(77'i64) and st.jobs.active.len == 0),
          "the redo did not restore the edit at " & $level
        doAssert not dirExists(job / "shotlogs"), "a copy was written at " & $level
        st.shutdown()
      block clearAtKeep:
        let job = fx.dir / "cleared"
        var st = stored(job)
        st.admitted(fe, asks[0])
        doAssert st.settle(not st.shotTableListed and st.first.len == 0 and
          st.jobs.active.len == 0), "the clear left the shot table"
        st.shutdown()
      # below keep each is refused with the level sentence and the table is untouched
      let job = fx.dir / "held"
      var st = stored(job)
      let held = (st.first, st.shotTableView.revision)
      for level in [alChange, alLook]:
        st.agentLevel = level
        for ask in asks:
          st.refused(fe, ask, ["needs keep", "this run is at " & agentLevelWord(level),
            "Settings > Agent"])
          doAssert st.settle(st.jobs.active.len == 0)
          doAssert (st.first, st.shotTableView.revision) == held,
            $ask & " changed the shot table at " & $level
      # an import reads a file the agent names into the project's table: a keep
      for level in AgentLevel:
        st.agentLevel = level
        if level < alKeep:
          st.refused(fe, %*{"kind": "import shot log", "logPath": ShotSample},
            ["needs keep", agentLevelWord(level)])
          doAssert st.shotTableListed, "an import was applied at " & $level
        else:
          st.admitted(fe, %*{"kind": "import shot log", "logPath": ShotSample})
          doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
            "an import was not applied at " & $level
      st.shutdown()

  block sameShotLayoutWritesNothing:
    const ShotSample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
    withFixtures fx:
      let job = fx.dir / "layout"
      var st = appIn(fx.dir / "config")
      st.apply Command(kind: ckNewProject, projectPath: job)
      doAssert st.settle(st.inProject), st.log[st.log.len - 1].text
      st.apply Command(kind: ckImportShotLog, logPath: ShotSample)
      doAssert st.settle(st.shotTableListed and st.jobs.active.len == 0),
        "the shot log was not read"
      st.agentLevel = alKeep
      let layout = ShotLayout(columns: @[ShotColumnLayout(name: "sequence", width: 4.0)])
      st.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: layout)
      doAssert st.saved(job).len > 0
      let nif = job / ProjectFileName
      let held = (readFile(nif), getLastModificationTime(nif))
      st.apply Command(kind: ckShotLayout, origin: coAgent, slogLayout: layout)
      st.flushFiles()
      doAssert (readFile(nif), getLastModificationTime(nif)) == held,
        "the same layout again rewrote the project file"
      st.shutdown()

  echo "tagentdoor: done"

when isMainModule:
  main()
