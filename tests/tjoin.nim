## Keeping drafts on Unload or Clear left the old settings on a fresh row.
## Dropping choices from the window row lost the forced source below two header rows.
## The survey import in `core`, without a window (`ckJoin`, File > Import >
## Survey; parseSEG's join), on synthetic SEG-D records and synthetic survey
## files:
##
## - the survey's SPS files are put on the map as File > Open loads them (the
##   S file's sources and the R file's receivers, beside the file's own
##   positions), and the words say how many points are on the map; files
##   already on the map are not loaded twice; with no file open the survey
##   goes on the map only, and the words say no trace was matched; a cancel
##   leaves the map as it was;
## - a record whose headers name stations but give (0, 0) coordinates,
##   joined with the survey's S, R and X files: the coordinates are in the
##   keys, the traces the survey has no receiver for are unmatched and
##   selected on request, the file's header positions stay on the map, the
##   panel shows the joined keys, and **no reader holds the file while its
##   keys change** (the join's own count of holds, and the readers' holds
##   back after it);
## - a record whose headers give the record and channel numbers only, with
##   the X file: matched by record and channel, the R file's receivers then
##   linked to its traces both ways (before the join, none), and its records
##   checked against the joined relation records (the Records window's
##   "missing");
## - refusal of a CSV join; removing the CSV refusal starts a join job for the table.
## - a join that matches nothing says so and why (line numbers 100 times the
##   headers', line names that are text, which the trailing digits then
##   match), and changes nothing;
## - a cancel while the survey files are read, and while the join waits for
##   the file, leaves the file as it was and the plot reading it again (also
##   a record shown meanwhile, which waits for the join without a warning),
##   and puts back the layers of survey files already on the map that the
##   import's loads replaced; a cancel while the step changes the keys (held there by the job hook)
##   is refused, and the step is never abandoned however long it takes;
## - the survey's units confirmed with the join label the map;
## - an import's distances name their unit (confirmed, else the survey
##   files', else the headers');
## - an import's records are checked once, after it (not also against the
##   relation file it loads onto the map while it runs).
##
## Seen to fail: with the join's second job submitted with the file in
## `reads` (not `exclusive`), the join found a panel reader's hold and
## refused ("a reader still reads the file"), so "joined" failed; with
## `resumeReaders` left out, "the panel reads the file again" did not
## happen; with the automatic replacement of coordinates at (0, 0) left out,
## the join changed nothing and "no reader held the file" found it never ran;
## with a panel shown the file during the join not waiting for it, the log
## said "busy"; with the import's files not loaded (`loadSurvey` left out of
## `startJoin`), "the S file is not on the map"; with the layers of a
## cancelled import left on the map, "the map holds 2 survey files after the
## cancel"; with the layers a cancelled import replaced not put back (as at
## first: taken off with the import's), "the map after the cancel: @[]"; with the X file's load checking the records while the import
## runs, "the records checked 2 times"; with the survey files' unit not
## taken when none was confirmed, `distancesSayTheirUnit` found the distance
## without "ftUS".
## Using Jobs to cancel the ordered import reader left the import running.
## Without the request's relation-file check, two X files start an import.
## Using another file's O header or letting a cached X bypass the name check started
## a two-X import. Using a stale window header for an agent request did the same.
## Without the project request check, Update starts a job for two X files.
## Checking the interrupted import on reopen warned about two obsolete X files.
## Protecting b.x after reopen blocked export to that discarded original.
## Preserving the interrupted section on read made it survive the save to disk.
## With .sps in the extension table, west.sps (X records) and mixed.sps loaded while
## survey.r and survey.x were imported. Comparing file labels let mixed.s load
## during a rematch and replace the R and X layers despite its S label.
## Requiring a recognised prefix in the direct join refused the chosen SPS kind.
## The same prefix check in the map-only reader left the receivers off the map.
## Changing the reader's no-line sentence broke the saved-choice refusal for
## a remote join, Update and Import again.
## Dropping the format check let the same file through without a choice.
## Joining station coordinates into Recorded placed points for missing headers.
## Dropping the linked station keys broke the Preplot links after a record match.
## The inline record-match wording omitted the sentence with the record-match count.
## Without the nonzero count check, the station match reported a record-number match.
## A separate position job left the old station links in the frame the key revision changed.
## Without the map import's unit choices, its seismic unit was lost. Without cleanup,
## the choice survived removal, a failed reimport or opening and closing a project.

import std/[assertions, importutils, json, math, options, os, sequtils, strutils, tables, times]
import parseSEG
import viewSEG/core/app/surveyrequest
import viewSEG/core/[exporttaken, filesystem, projectnif, state]
from viewSEG/core/app/surveyrequest import initSpsChoices
from viewSEG/core/filejobs import sniff
from viewSEG/core/flows/survey import loadSurvey, projectChanged, startJoin
from viewSEG/remote/tools import Frontend, runCommand
import viewSEG/view/maplayers
import utils/[fixtures, steps, waiting, tilefixtures]

func near(a, b: float64; tol = 1e-6): bool = abs(a - b) <= tol * max(1.0, abs(b))

proc sps(paths: varargs[string]): seq[JoinFile] =
  for p in paths: result.add JoinFile(path: p, kind: jkSps)

proc keysOf(st: AppState; t: int): TraceKeys = st.sessions[0].file.index.keys[t]

proc opened(st: var AppState; path: string) =
  ## `path` shown in the main panel, a tile of it taken in, its positions read.
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
    st.survey.findTraces(st.sessions[0].id) >= 0)
  let p = st.panel(MainPanel)
  st.apply Command(kind: ckView, panel: MainPanel, view: fitAll(p.layout, 800, 600))
  doAssert st.settle(st.tiles(st.findPanel(MainPanel)).len > 0)

proc join(st: var AppState; files: seq[JoinFile]; opts = JoinOptions(); units = JoinUnits()) =
  ## Joins `files` to the open file and waits for the join to end.
  let before = st.joinReport.serial
  st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: files,
    joinOptions: opts, joinUnits: units)
  doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob),
    "the join did not end"

proc words(st: AppState): string = st.joinReport.words.join(" ")

proc surveyFiles(st: AppState): int =
  ## The survey files on the map.
  for l in st.survey.layers:
    if l.origin == loSurveyFile: inc result

proc readsAgain(st: var AppState; path: string): bool =
  ## The main panel's reader holds the file again and a tile made after the
  ## join came.
  let k = st.findPanel(MainPanel)
  st.settle(st.jobs.held(path) == 1 and st.tiles(k).len > 0 and
    st.tiles(k).lastTile.request.gen >= st.panel(MainPanel).samplesGen)

proc main*() =
  block editedRow:
    withFixtures fx:
      let path = fx.dir / "forced.r"
      var point = initSpsPoint(pkReceiver)
      (point.line, point.point, point.easting, point.northing) = (1.0, 2.0, 300000.0, 5100000.0)
      let first = encodeSps(point, sps21)
      point.point = 3
      var second = encodeSps(point, sps21)
      second[0] = 'H'
      writeFile(path, "H00 SPS format version num.     SPS V2.1;\n" & first & "\n" & second & "\n")
      var st = initAppState()
      defer: discard st.shutdown()
      let file = JoinFile(path: path, kind: jkSps)
      let choices = some(initSpsChoices(headerLines = 2, readAs = sraSources))
      st.apply Command(kind: ckSurveyDraft, draftFile: JoinFile(path: path, choices: choices))
      st.apply Command(kind: ckJoin, joinFiles: @[st.importRow(file)])
      doAssert st.settle(st.joinReport.serial > 0 and not st.importing)
      let at = st.survey.findFile(path)
      doAssert at >= 0 and st.survey.layers[at].points[prSource].len == 1, "wrong forced count"
      st.apply Command(kind: ckUnloadSurvey, layer: st.survey.layers[at].id)
      doAssert st.importRow(file).choices.isNone, "unload retained draft"
      st.apply Command(kind: ckJoin, joinFiles: @[file])
      doAssert st.settle(st.joinReport.serial > 1 and not st.importing)
      let other = JoinFile(path: fx.dir / "other.r")
      st.apply Command(kind: ckSurveyDraft, draftFile: JoinFile(path: other.path, choices: choices))
      st.apply Command(kind: ckClearSurvey)
      doAssert st.importRow(other).choices.isNone, "clear retained draft"


  block distancesSayTheirUnit:
    # The headers' coordinates kept, the survey's up to 0.1 from them: said
    # in the unit confirmed, else the survey files' (H201: US survey feet),
    # else "units".
    var p = JoinPlan(traces: 10, seismic: 10, matched: 10)
    p.given[prReceiver] = 10
    p.differ[prReceiver] = 0.1
    var g = initSurveyGeometry()
    func said(p: JoinPlan; u: SurveyUnit): string = planWords(p, JoinSurvey(), JoinOptions(),
        u).join(" ")
    doAssert "the survey's are up to 0.1 units from them" in p.said(wordsUnit(suNotGiven, g,
      suNotGiven)), p.said(suNotGiven)
    g.addSps(parseSps("H00 SPS format version num.     SPS 2.1;\n" &
      "H20 Description of grid units   feet;\nH201Factor to meters            0.3048006096;\n",
      "units.s"))
    doAssert g.gridUnit.known, "the H201 is read"
    let u = wordsUnit(suNotGiven, g, suMetres)
    doAssert u == suUsFeet and "up to 0.1 ftUS from them" in p.said(u), p.said(u)
    doAssert wordsUnit(suMetres, g, suNotGiven) == suMetres, "the unit confirmed first"

  block onTheMap:
    withFixtures fx:
      let path = fx.stationsSegd()
      let survey = fx.surveySps()
      var st = initAppState()
      st.opened(path)
      doAssert st.surveyFiles == 0
      st.join(sps(survey.s, survey.r, survey.x))
      doAssert st.joinReport.outcome == joJoined, st.words
      let (s, r) = (st.survey.findFile(survey.s), st.survey.findFile(survey.r))
      doAssert s >= 0, "the S file is not on the map"
      doAssert st.survey.layers[s].points[prSource].len == Shots,
        $st.survey.layers[s].points[prSource].len
      doAssert r >= 0 and st.survey.layers[r].points[prReceiver].len == Channels
      doAssert st.survey.findFile(survey.x) >= 0 and st.surveyFiles == 3
      doAssert st.survey.findTraces(st.sessions[0].id) >= 0, "the file's own positions went"
      doAssert st.words.startsWith("On the map: " & $Shots & " source points and " & $Channels &
        " receiver points (survey.s, survey.r, survey.x). 12 of 24 seismic traces matched"),
        st.words
      doAssert "matched by record number and channel" notin st.words,
        "station matches reported a record-number match"
      var said = false
      for e in st.log:
        if e.text.startsWith("Survey imported for stations-only.sgd (survey.s, survey.r, " &
            "survey.x): On the map:"): said = true
      doAssert said, "the log does not say what is on the map"
      # The records checked once, against the survey imported (not first
      # against the X file the import put on the map).
      doAssert st.settle(st.jobs.active.len == 0)
      var checks: seq[string]
      for j in st.jobs.list:
        if j.spec.title.startsWith("Check the records of"): checks.add j.spec.title
      doAssert checks == @["Check the records of stations-only.sgd against the survey imported"],
        "the records checked " & $checks.len & " times: " & $checks
      # Again: nothing is loaded twice.
      let layers = st.survey.layers.len
      st.join(sps(survey.s, survey.r, survey.x))
      doAssert st.survey.layers.len == layers and st.surveyFiles == 3, $st.survey.layers.len
      echo "tjoin: on the map: ", st.joinReport.words[0]
  block onTheMapOnly: # no file open
    withFixtures fx:
      let survey = fx.surveySps()
      var st = initAppState()
      st.apply Command(kind: ckJoin, joinFiles: sps(survey.s, survey.r),
        joinUnits: JoinUnits(survey: suMetres, file: suUsFeet))
      doAssert st.importing
      doAssert st.settle(st.joinReport.serial > 0 and not st.importing), "it did not end"
      doAssert st.joinReport.outcome == joMapOnly, $st.joinReport.outcome
      doAssert st.unitsInForce.file == suUsFeet, "the map import lost its seismic unit"
      doAssert st.surveyFiles == 2 and st.survey.layers[st.survey.findFile(survey.s)].points[
        prSource].len == Shots
      doAssert "No seismic file is open, so no trace was matched" in st.words, st.words
      doAssert st.words.startsWith("On the map: " & $Shots & " source points"), st.words
      echo "tjoin: no file open: ", st.words
      st.apply Command(kind: ckClearSurvey)
      doAssert st.unitsInForce.file == suNotGiven, "the removed map survey kept its seismic unit"
      # The units last while one survey file is on the map, and go with the last one.
      st.apply Command(kind: ckJoin, joinFiles: sps(survey.s, survey.r),
        joinUnits: JoinUnits(survey: suMetres, file: suUsFeet))
      doAssert st.settle(st.surveyFiles == 2 and not st.importing), "it did not end"
      for left in [1, 0]:
        st.apply Command(kind: ckUnloadSurvey, layer: st.survey.layers[0].id)
        doAssert st.surveyFiles == left
        doAssert st.unitsInForce.file == (if left > 0: suUsFeet else: suNotGiven),
          "wrong unit after unload, files left " & $left
      # They go too with a file an import can no longer read, which leaves the map.
      st.apply Command(kind: ckJoin, joinFiles: sps(survey.s),
        joinUnits: JoinUnits(survey: suMetres, file: suUsFeet))
      doAssert st.settle(st.surveyFiles == 1 and not st.importing), "it did not end"
      doAssert st.unitsInForce.file == suUsFeet
      writeFile(survey.s, "no survey\n")
      st.apply Command(kind: ckJoin, joinFiles: sps(survey.s),
        joinUnits: JoinUnits(survey: suUsFeet, file: suMetres))
      doAssert st.settle(st.joinReport.outcome == joFailed and not st.importing), st.words
      doAssert st.surveyFiles == 0 and st.unitsInForce.file == suNotGiven, "the units stayed"
  block projectTakesOverUnits:
    withFixtures fx:
      let survey = fx.surveySps()
      var st = initAppState()
      defer: discard st.shutdown()
      st.apply Command(kind: ckJoin, joinFiles: sps(survey.s, survey.r),
        joinUnits: JoinUnits(survey: suMetres, file: suUsFeet))
      doAssert st.settle(st.joinReport.serial > 0 and not st.importing), "it did not end"
      doAssert not st.inProject and st.unitsInForce.file == suUsFeet
      st.apply Command(kind: ckNewProject, projectPath: fx.dir / "Job")
      doAssert st.settle(st.inProject and st.jobs.active.len == 0), "the project was not made"
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.jobs.active.len == 0), "the project did not close"
      doAssert st.unitsInForce.file == suNotGiven, "the map's units outlived the project's open"

  block chosenKindWithUnknownPrefix:
    withFixtures fx:
      let survey = fx.surveySps()
      let path = fx.dir / "forced.stations"
      var cards = @["Survey title"]
      for line in lines(survey.r):
        if line.startsWith('R'):
          var card = line
          card[0] = 'A'
          cards.add card
      writeFile(path, cards.join("\n"))
      doAssert sniff(path) == fkUnknown
      var st = initAppState()
      defer: st.shutdown()
      st.opened(fx.stationsSegd())
      st.join(sps(path))
      doAssert st.joinReport.outcome == joFailed and
        "forced.stations is not an SPS or SEG P1 file" in st.words,
        "the join accepted an unknown prefix without a choice: " & st.words
      let choices = initSpsChoices(revision = sps21, headerLines = 1, readAs = sraReceivers)
      st.join(@[JoinFile(path: path, kind: jkSps, choices: some(choices))],
        units = JoinUnits(survey: suMetres))
      doAssert st.joinReport.outcome == joJoined, "the join refused the chosen SPS kind: " & st.words
      doAssert near(st.keysOf(1).rcvX, rcvX(1)), "the join did not place the chosen receiver"

      block mapOnly:
        var map = initAppState()
        defer: map.shutdown()
        map.apply Command(kind: ckJoin, joinFiles: sps(path))
        doAssert map.settle(map.joinReport.serial > 0 and not map.importing)
        doAssert map.joinReport.outcome == joFailed and
          "is not an SPS or SEG P1 file" in map.words,
          "the map-only import accepted an unknown prefix without a choice: " & map.words
        let before = map.joinReport.serial
        map.apply Command(kind: ckJoin, joinFiles: @[
          JoinFile(path: path, kind: jkSps, choices: some(choices))])
        doAssert map.settle(map.joinReport.serial > before and not map.importing)
        let layer = map.survey.findFile(path)
        doAssert layer >= 0 and map.survey.layers[layer].points[prReceiver].len == Channels,
          "the map-only import refused the chosen SPS kind: " & map.words

      block savedChoicesForAgent:
        var saved = initAppState()
        defer: saved.shutdown()
        saved.rememberFilesIn(fx.dir / "config")
        saved.apply Command(kind: ckNewProject, projectPath: fx.dir / "Project")
        doAssert saved.settle(saved.inProject and saved.jobs.active.len == 0)
        saved.apply Command(kind: ckJoin, joinFiles: @[
          JoinFile(path: path, kind: jkSps, choices: some(choices))])
        doAssert saved.settle(saved.project.survey == srLoaded and saved.jobs.active.len == 0),
          saved.words
        saved.opened(fx.stationsSegd())
        saved.apply Command(kind: ckAgentLevel, agentLevel: alChange)
        let before = saved.joinReport.serial
        var applied = false
        let answer = saved.runCommand(Frontend(), $(%*{"kind": "join geometry",
          "joinFiles": [{"path": path, "kind": "SPS"}]}), applied)
        doAssert applied and not parseJson(answer)["isError"].getBool, answer
        doAssert saved.settle(saved.joinReport.serial > before and not saved.importing)
        doAssert saved.joinReport.outcome == joJoined,
          "the agent's join refused the saved SPS kind: " & saved.words

        privateAccess(AppState)
        privateAccess(ProjectState)
        saved.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
        writeFile(path, "Survey title\nA broken\n")
        const reason = "forced.stations has no line with a line, a point, an easting and northing"
        var refusals: seq[string] = @[]
        for action in [ckJoin, ckUpdateSurvey, ckImportAgain]:
          let serial = saved.joinReport.serial
          case action
          of ckJoin:
            let reply = saved.runCommand(Frontend(), $(%*{"kind": "join geometry",
              "joinFiles": [{"path": path, "kind": "SPS"}]}), applied)
            doAssert applied and not parseJson(reply)["isError"].getBool, reply
          of ckUpdateSurvey:
            saved.project.originals = @[OriginalLook(path: path, state: osChanged)]
            saved.apply Command(kind: ckUpdateSurvey)
          else:
            saved.project.doc.unheld = saved.project.doc.survey
            saved.project.doc.survey = @[]
            saved.apply Command(kind: ckImportAgain)
          doAssert saved.settle(saved.joinReport.serial > serial and not saved.importing),
            $action & " did not finish"
          doAssert saved.joinReport.outcome == joFailed, $action & " accepted an unread file"
          refusals.add saved.words
        doAssert refusals.allIt(reason in it), "reader refusal missing: " & $refusals

  block twoRelationFiles:
    withFixtures fx:
      let survey = fx.surveySps()
      let (a, b) = (fx.dir / "a.x", fx.dir / "b.x")
      copyFile(survey.x, a)
      copyFile(survey.x, b)
      var st = initAppState()
      defer: st.shutdown()
      st.apply Command(kind: ckLoadSurvey, paths: @[survey.r])
      doAssert st.settle(st.surveyFiles == 1 and st.jobs.active.len == 0)
      let offset = fx.dir / "offset.x"
      copyFile(fx.mapOps(), offset)
      st.apply Command(kind: ckSurveyUnits, unitsOf: sps(a, offset))
      doAssert st.settle(st.jobs.active.len == 0 and st.surveyHead(a) >= 0 and
        st.surveyHead(offset) >= 0)
      doAssert st.heads[st.surveyHead(a)].kind == fkSpsRelation and
        st.heads[st.surveyHead(offset)].kind == fkSpsReceiverRelation
      let beforeWindow = st.log.len
      st.apply Command(kind: ckJoin, joinFiles: sps(survey.s, a, b))
      doAssert not st.importing, "two X files started an import"
      doAssert st.log.len == beforeWindow + 1 and
        st.log[beforeWindow].text == "Name one relation file: a.x and b.x both hold relations"
      copyFile(survey.x, offset)
      st.apply Command(kind: ckAgentLevel, agentLevel: alChange)
      let before = st.log.len
      var applied = false
      let answer = st.runCommand(Frontend(), $(%*{"kind": "join geometry", "joinFiles": [
        {"path": survey.s, "kind": "SPS"}, {"path": a, "kind": "SPS"},
        {"path": offset, "kind": "SPS"}]}), applied)
      doAssert not st.importing, "an agent started a two-X import using an old O header"
      doAssert st.jobs.active.len == 0, "two X files started a job"
      doAssert st.surveyFiles == 1 and st.survey.findFile(survey.r) >= 0
      doAssert applied and parseJson(answer)["isError"].getBool, answer
      doAssert st.log.len == before + 1 and
        st.log[before].text == "Name one relation file: a.x and offset.x both hold relations"
      let o = fx.dir / "gathers.o01"
      copyFile(survey.x, o)
      st.apply Command(kind: ckJoin, joinFiles: sps(a, o))
      doAssert st.settle(st.joinReport.serial > 0 and not st.importing)
      doAssert st.survey.findFile(a) >= 0 and st.survey.findFile(o) >= 0,
        "one X file and one O file were not imported together"
      doAssert st.survey.layers[st.survey.findFile(o)].contents == {scORecords},
        ".o01 imported beside .x lost its receiver-domain relations"

  block projectRelationRequests:
    withFixtures fx:
      let survey = fx.surveySps()
      let config = fx.dir / "config"
      let folder = fx.dir / "Project"
      let (a, b) = (folder / "a.x", folder / "b.x")
      let refusal = "Name one relation file: a.x and b.x both hold relations"
      var doc = ProjectDoc()
      block update:
        privateAccess(AppState)
        privateAccess(ProjectState)
        var st = initAppState()
        defer: st.shutdown()
        st.rememberFilesIn(config)
        st.apply Command(kind: ckNewProject, projectPath: folder)
        doAssert st.settle(st.inProject and st.jobs.active.len == 0)
        st.apply Command(kind: ckJoin, joinFiles: sps(survey.s, survey.r))
        doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
        doc = st.project.doc
        let layers = st.surveyFiles
        # Both originals were found again under X names.
        st.project.originals = @[OriginalLook(path: a, state: osChanged),
          OriginalLook(path: b, state: osChanged)]
        st.apply Command(kind: ckUpdateSurvey)
        doAssert st.jobs.active.len == 0, "Update started a job for two X files"
        doAssert st.project.doc.survey == doc.survey and st.surveyFiles == layers
        doAssert st.log.countIt(it.text == refusal) == 1, "Update did not refuse two X files once"
        copyFile(survey.s, a)
        st.project.originals[1].state = osAsCopied
        st.apply Command(kind: ckUpdateSurvey)
        doAssert st.jobs.active.len > 0, "Update counted an unchanged original"
        doAssert st.settle(st.project.survey == srLoaded and st.jobs.active.len == 0)
        doc = st.project.doc
      block reopen:
        const interrupted = """
(importing (file (path "a.x")) (file (path "b.x")))
"""
        let legacy = doc.projectDocument.replace("(project", "(project " & interrupted)
        let document = folder / ProjectFileName
        writeFile(document, legacy)
        block opened:
          var st = initAppState()
          defer: doAssert st.shutdown()
          st.rememberFilesIn(config)
          st.apply Command(kind: ckOpenProject, projectPath: folder)
          doAssert st.settle(st.inProject and st.jobs.active.len == 0)
          doAssert st.log.allIt(it.text != refusal), "reopen checked the interrupted import"
          doAssert st.project.survey == srLoaded and st.surveyFiles == 2 and
            st.project.doc.survey == doc.survey, "reopen changed the kept survey"
          let taken = st.exportTaken()
          doAssert document in taken, "the project document is unprotected"
          doAssert b notin taken, "the interrupted import still blocks export"
          st.projectChanged()
        let saved = readFile(document)
        doAssert "(importing" notin saved, "the interrupted import survived the disk save"
        var problems: seq[string] = @[]
        let again = readProject(saved, document, problems)
        doAssert problems.len == 0, $problems
        doAssert again.unheld == doc.survey, "the disk save changed the survey listing"

  block stationsJoined:
    withFixtures fx:
      let path = fx.stationsSegd()
      let survey = fx.surveySps()
      var st = initAppState()
      st.opened(path)
      doAssert st.jobs.held(path) == 1, "the panel's reader holds the file"
      doAssert st.sessions[0].file.keysRevision == 0
      st.join(sps(survey.s, survey.r, survey.x), units = JoinUnits(survey: suMetres))
      let r = st.joinReport
      doAssert r.outcome == joJoined, $r.outcome & ": " & st.words
      doAssert r.heldAtJoin == 0, "no reader held the file: " & $r.heldAtJoin
      doAssert st.sessions[0].file.keysRevision == 1
      doAssert "12 of 24 seismic traces matched the survey" in st.words, st.words
      doAssert "12 seismic traces are not matched: the survey has no receiver station for them." in
        st.words, st.words
      doAssert "were all (0, 0), so the survey's take their place" in st.words, st.words
      doAssert "1 auxiliary trace is left alone" in st.words, st.words
      doAssert r.unmatched == 12
      # Traces 1 .. 12: line 100, points 101 .. 112, in the R file; 13 .. 24:
      # line 101, in no survey file. The source (1 / 1001) is in the S file.
      for t in 1 .. 2 * SegdChannels:
        let k = st.keysOf(t)
        doAssert near(k.srcX, srcX(0)) and near(k.srcY, OriginY), "trace " & $t & "'s source"
        if t <= SegdChannels:
          doAssert near(k.rcvX, rcvX(t)) and near(k.rcvY, OriginY), "receiver " & $(100 + t) &
            " is placed: trace " & $t & " " & $k.rcvX
          doAssert jgReceiverXy in st.sessions[0].file.index.joinedGroups(t)
          doAssert near(k.offset, abs(rcvX(t) - srcX(0)), 1e-9), "its offset"
        else:
          doAssert k.rcvX == 0 and k.rcvY == 0, "trace " & $t & " keeps its header's (0, 0)"
      doAssert st.keysOf(0).srcX.isNaN or not st.keysOf(0).isSeismic # the time break: alone
      let joined = st.joinedOf(st.sessions[0].id)
      doAssert joined >= 0 and st.joins[joined].plan.unmatched == toSeq(SegdChannels + 1 ..
        2 * SegdChannels)
      # The plot reads the file again, from the joined keys.
      doAssert st.readsAgain(path), "the panel reads the file again"
      template tile: untyped = st.tiles(st.findPanel(MainPanel)).lastTile
      var lit = 0
      for row in 0 ..< tile.traces.len:
        if tile.traces[row] in 1 .. SegdChannels:
          doAssert near(tile.keys[row].rcvX, rcvX(tile.traces[row]))
          doAssert jgReceiverXy in tile.joinedAt(row)
          inc lit
      doAssert lit == SegdChannels, "the tile's joined keys: " & $lit
      # Recorded still has no header positions. The traces named their stations before the
      # join, so its layer is the one made at the open.
      doAssert st.settle(st.survey.findTraces(st.sessions[0].id) >= 0 and
        st.jobs.active.len == 0)
      doAssert st.survey.layers[st.survey.findTraces(st.sessions[0].id)].keysRevision == 0,
        "a join that found no new station made the layer again"
      let own = st.survey.layers[st.survey.findTraces(st.sessions[0].id)]
      doAssert own.points[prReceiver].len == 0 and own.points[prSource].len == 0,
        "the join put survey positions in Recorded even though the trace headers were empty"
      doAssert own.pointOf(prReceiver, -1) == -1, "a trace outside the file has no Recorded point"
      let preplot = st.survey.findFile(survey.r)
      doAssert preplot >= 0
      doAssert st.survey.layers[preplot].pointOf(prReceiver, 0) == -1,
        "a Preplot layer has no Recorded trace lookup"
      let (x, y) = own.recorded[].xy(prReceiver, 1)
      doAssert x.isNaN and y.isNaN, "missing Recorded coordinates must stay missing"
      doAssert st.unitsOf == "m", "the units confirmed: " & st.unitsOf
      # Select unmatched traces: line 101's.
      st.apply Command(kind: ckSelectUnmatched, unmatchedOf: st.sessions[0].id)
      doAssert st.selection.selected.len == SegdChannels
      doAssert st.lastTracesKept == SegdChannels, "the unmatched traces were not kept as " &
        "selected last: " & $st.lastTracesKept
      for t in SegdChannels + 1 .. 2 * SegdChannels:
        doAssert st.sessions[0].base + t in st.selection.selected
      doAssert "12 unmatched traces of stations-only.sgd selected, 12 in the record shown" in
        st.log[st.log.len - 1].text, st.log[st.log.len - 1].text
      # Joined again with the same files: nothing more changes, and the plot is not stopped.
      st.join(sps(survey.s, survey.r))
      doAssert st.joinReport.outcome == joJoined and st.joinReport.heldAtJoin == -1
      doAssert st.sessions[0].file.keysRevision == 1
      doAssert "No trace's keys changed" in st.words, st.words
      doAssert "The coordinates the headers give are kept: they are the survey's." in st.words,
        st.words
      echo "tjoin: stations: ", st.words

  block byRecordAndChannel:
    withFixtures fx:
      let path = fx.recordOnlySegd()
      let survey = fx.surveySps()
      var st = initAppState()
      st.opened(path)
      doAssert st.keysOf(1).rcvLine.isNaN and st.keysOf(1).rcvX.isNaN
      doAssert st.sessions[0].records[0].planned == -1
      # The R file loaded: its receivers find no trace of a record whose headers
      # name no station, until the join gives them their stations.
      st.apply Command(kind: ckLoadSurvey, paths: @[survey.r])
      doAssert st.settle(st.survey.findFile(survey.r) >= 0)
      proc receiver(st: AppState; point: float64): PointRef =
        let i = st.survey.findFile(survey.r)
        PointRef(layer: st.survey.layers[i].id, role: prReceiver, point: st.survey.layers[
          i].stationPoint(prReceiver, Station(line: RcvLine, point: point, index: 1)))
      let base = st.sessions[0].base
      doAssert st.survey.tracesAt(st.receiver(FirstRcvPoint)).len == 0
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: sps(survey.s, survey.r, fx.segdRelation()))
      doAssert waitUntil(block:
        discard st.drainInbox()
        st.sessions[0].keysRevision == 1), "no joined keys"
      doAssert st.jobs.list.countIt(it.spec.title.startsWith("Read the positions")) == 1,
        "a second position job followed the join"
      let at = st.survey.findTraces(st.sessions[0].id)
      doAssert at >= 0
      doAssert st.survey.layers[at].stationOf(prReceiver, 5).point == st.keysOf(5).rcvPoint,
        "station links lag the keys"
      doAssert st.settle(st.joinUnderWay.job == NoJob)
      doAssert st.joinReport.outcome == joJoined, st.words
      doAssert st.joinReport.heldAtJoin == 0
      let plan = st.joins[0].plan
      doAssert plan.matches[jmRecord] == SegdChannels and plan.matched == SegdChannels, $plan.matches
      let sentence = $SegdChannels &
        " traces were matched by record number and channel through the relation file."
      doAssert sentence in st.joinReport.words, "record-match sentence missing: " & st.words
      doAssert st.log.anyIt(sentence in it.text), "record-match sentence missing from Messages"
      for t in 1 .. SegdChannels:
        let k = st.keysOf(t)
        doAssert k.rcvLine == RcvLine and k.rcvPoint == FirstRcvPoint + float64(t - 1)
        doAssert k.srcLine == SrcLine and k.srcPoint == FirstSrcPoint
        doAssert near(k.rcvX, rcvX(t)) and near(k.srcX, srcX(0))
      # The R file's receivers and the traces are linked both ways now.
      template layer: untyped = st.survey.layers[st.survey.findTraces(st.sessions[0].id)]
      let source = layer.stationOf(prSource, 5)
      doAssert source.line == SrcLine and source.point == FirstSrcPoint, "the source station link is missing"
      doAssert layer.stationOf(prReceiver, 5).point == FirstRcvPoint + 4,
        "the receiver station link is missing"
      doAssert st.survey.tracesAt(st.receiver(FirstRcvPoint + 4)) == @[base + 5]
      doAssert st.receiver(FirstRcvPoint + 4) in st.survey.tracePointsOf(base + 5)
      doAssert st.survey.tracePointsOf(base + 5).len == 2,
        "a trace without header positions should link only to Preplot"
      # The records are checked against the joined relation records.
      doAssert st.settle(st.sessions[0].records[0].planned == SegdChannels), "records checked"
      doAssert st.sessions[0].records[0].plannedMissing == 0
      doAssert st.sessions[0].records[0].unlisted == 0
      doAssert "segd.x" in st.sessions[0].checkedAgainst, st.sessions[0].checkedAgainst
      echo "tjoin: by record and channel: ", st.words

  block csvRefused:
    withFixtures fx:
      # A CSV join request is refused before it can change any trace keys.
      let path = fx.stationsSegd()
      let table = fx.dir / "stations.csv"
      writeFile(table, "kind,line,point,x,y\nR,100,101,11,21\n")
      var st = initAppState()
      st.opened(path)
      let before = st.joinReport.serial
      let fromLog = st.log.nextSerial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: @[JoinFile(path: table, kind: jkSps)])
      doAssert st.joinUnderWay.job == NoJob and st.joinReport.serial == before,
        "a CSV join request started work"
      doAssert st.sessions[0].file.keysRevision == 0, "a CSV request changed trace keys"
      var messages: seq[string]
      for entry in st.log.since(fromLog): messages.add entry.text
      doAssert messages == @["A survey must use SPS or SEG P1 files, " &
        "so CSV tables cannot be read as a survey."], $messages

  block nothingMatched:
    withFixtures fx:
      let path = fx.stationsSegd()
      # The survey numbers its lines 100 times larger than the headers do.
      let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
      proc point(kind: SpsPointKind; line, pt, x: float64): SpsPoint =
        SpsPoint(kind: kind, line: line, point: pt, index: 1, code: "G1", easting: x,
          northing: OriginY, elevation: Elevation, dayOfYear: -1, hour: -1, minute: -1, second: -1)
      var s, r = SpsFile(headers: @[header])
      s.points.add point(pkSource, SrcLine * 100, FirstSrcPoint, srcX(0))
      for c in 1 .. SegdChannels:
        r.points.add point(pkReceiver, RcvLine * 100, FirstRcvPoint + float64(c - 1), rcvX(c))
      doAssert writeSps(s, fx.dir / "big.s").len == 0 and writeSps(r, fx.dir / "big.r").len == 0
      var st = initAppState()
      st.opened(path)
      st.join(sps(fx.dir / "big.s", fx.dir / "big.r"))
      doAssert st.joinReport.outcome == joNothing, $st.joinReport.outcome
      doAssert st.joinReport.heldAtJoin == -1, "the readers were not stopped"
      doAssert st.sessions[0].file.keysRevision == 0
      doAssert "No seismic trace was matched to the survey" in st.words, st.words
      doAssert "24 seismic traces are not matched: the survey has neither their source nor " &
        "their receiver station." in st.words, st.words
      doAssert "the headers' receiver lines (100 to 101) are not the survey's (10000): the " &
        "survey numbers its lines 100 times larger, so the line numbering differs" in st.words,
        st.words
      doAssert "the headers' source lines (1) are not the survey's (100)" in st.words, st.words
      doAssert st.log[st.log.len - 1].severity == sevWarning
      doAssert "The survey matches none of the traces of stations-only.sgd" in
        st.log[st.log.len - 1].text, st.log[st.log.len - 1].text
      doAssert st.joinedOf(st.sessions[0].id) < 0
      echo "tjoin: nothing matched: ", st.words
      # Line names that are text (SPS 1.0): passed by, then matched by their trailing digits.
      var s10, r10 = SpsFile(revision: sps10, headers: @[SpsHeader(code: "00",
        description: "SPS format version num.", data: "SPS001,")])
      var p = point(pkSource, NaN, FirstSrcPoint, srcX(0))
      p.lineName = "SL1"
      s10.points.add p
      for c in 1 .. SegdChannels:
        var q = point(pkReceiver, NaN, FirstRcvPoint + float64(c - 1), rcvX(c))
        q.lineName = "RL100"
        r10.points.add q
      doAssert writeSps(s10, fx.dir / "named.s").len == 0
      doAssert writeSps(r10, fx.dir / "named.r").len == 0
      st.join(sps(fx.dir / "named.s", fx.dir / "named.r"))
      doAssert st.joinReport.outcome == joNothing, st.words
      doAssert "the survey files name lines with text (\"SL1\", \"RL100\"), so 13 records were " &
        "passed by: turn on \"Use the trailing digits of line names\"" in st.words, st.words
      st.join(sps(fx.dir / "named.s", fx.dir / "named.r"), JoinOptions(trailingDigits: true))
      doAssert st.joinReport.outcome == joJoined, st.words
      doAssert st.joins[0].plan.matched == SegdChannels
      doAssert near(st.keysOf(1).rcvX, rcvX(1))
      echo "tjoin: matched by trailing digits: ", st.words

  var gate: Gate

  block spsRefusedMidImport:
    # An Open admitted before the import finishes identifying its file during the read.
    for carried in [true, false]:
      withFixtures fx:
        let path = fx.stationsSegd()
        let survey = fx.surveySps()
        let x = readFile(survey.x)
        let mixed = x & readFile(survey.r).splitLines.filterIt(not it.startsWith('H')).join("\n")
        writeFile(fx.dir / "west.sps", x)
        writeFile(fx.dir / "mixed.sps", mixed)
        writeFile(fx.dir / "mixed.s", mixed)
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckBrowse, paths: @[fx.dir])
        doAssert st.settle(not st.fileList.scanning and st.jobs.active.len == 0)
        let entry = st.fileList.find(fx.dir / "mixed.s")
        doAssert entry >= 0 and st.fileList.entries[entry].kind == fkSpsSource, "mixed.s label"
        st.opened(path)
        installSteps()
        let phase = "reading " & survey.r.extractFilename & " (1 of 2)"
        holdStep(phase)
        try:
          let cmd = Command(kind: ckJoin, joinFile: st.sessions[0].id,
            joinFiles: sps(survey.r, survey.x))
          if carried: st.startJoin(0, cmd, carried = true)
          else: st.apply(cmd)
          doAssert st.settle(inStep(phase).len == 1 and st.importing)
          for name in ["mixed.s", "west.sps", "mixed.sps"]:
            st.loadSurvey(fx.dir / name)
            doAssert not st.surveyLoading(fx.dir / name), name & " is loading mid-import"
            doAssert st.log.anyIt(" is being imported" in it.text and
              it.text.endsWith("load " & name & ".")), name & " loaded mid-import"
        finally:
          releaseStep(phase)
        doAssert st.settle(st.joinUnderWay.job == NoJob and st.jobs.active.len == 0)

  block cancelled:
    withFixtures fx:
      let path = fx.stationsSegd()
      let survey = fx.surveySps()
      var st = initAppState()
      st.opened(path)
      # Use the Import survey dialog's cancellation while the reader is held.
      installSteps()
      let phase = "reading " & survey.r.extractFilename
      holdStep(phase)
      try:
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id, joinFiles: sps(survey.r))
        doAssert st.settle(inStep(phase).len == 1 and st.joinUnderWay.step == jpReading)
        doAssert st.jobs.cancel(st.joinUnderWay.job)
      finally:
        releaseStep(phase)
      doAssert st.settle(st.joinUnderWay.job == NoJob)
      doAssert st.joinReport.outcome == joCancelled, $st.joinReport.outcome
      doAssert "The survey import was cancelled: stations-only.sgd is as it was, and so is " &
        "the map." == st.words, st.words
      doAssert st.sessions[0].file.keysRevision == 0 and st.jobs.held(path) == 1
      doAssert st.settle(not st.surveyLoading(survey.r))
      doAssert st.surveyFiles == 0, "the map holds " & $st.surveyFiles &
        " survey files after the cancel"
      # While the join waits for the file: another job reads it.
      gate.close()
      discard st.jobs.submit(JobSpec(title: "Read it", lane: jlBackground, reads: @[path]),
        proc (ctx: JobContext) {.gcsafe.} = gate.waitAt(ctx))
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: sps(survey.s, survey.r))
      doAssert st.settle(st.joinUnderWay.step == jpJoining and st.jobs.held(path) == 0),
        "the panel's reader let go of the file"
      let k = st.findPanel(MainPanel)
      doAssert st.tiles(k).len > 0, "the tiles stay drawn meanwhile"
      # The record shown again meanwhile (its auxiliary trace too): it waits for
      # the join, quietly.
      let said = st.log.len
      st.apply Command(kind: ckFilter, panel: MainPanel,
        filter: TraceFilter(seismic: true, auxiliary: true))
      doAssert not st.panel(MainPanel).laidOut
      for e in said ..< st.log.len:
        doAssert "busy" notin st.log[e].text, st.log[e].text
      doAssert st.jobs.cancel(st.joinUnderWay.job)
      doAssert st.settle(st.joinUnderWay.job == NoJob)
      doAssert st.joinReport.outcome == joCancelled
      doAssert st.sessions[0].file.keysRevision == 0
      doAssert st.keysOf(1).rcvX == 0, "the keys as they were"
      doAssert st.settle(not st.surveyLoading(survey.s) and not st.surveyLoading(survey.r))
      doAssert st.surveyFiles == 0, "the map holds " & $st.surveyFiles &
        " survey files after the cancel"
      doAssert st.readsAgain(path) and st.panel(MainPanel).laidOut,
        "the panel reads the file again"
      gate.open()
      # The same join, let through, does it.
      st.join(sps(survey.s, survey.r))
      doAssert st.joinReport.outcome == joJoined and st.sessions[0].file.keysRevision == 1
      echo "tjoin: cancelled twice, then joined"

  block cancelledPutsBack:
    # Survey files already on the map, imported again with other line names
    # (so read again, their layers made from the import's read in place of
    # theirs) and cancelled after that: the map has its layers back, as they
    # were (their ids, their points).
    withFixtures fx:
      let path = fx.stationsSegd()
      let survey = fx.surveySps()
      var st = initAppState()
      st.opened(path)
      st.apply Command(kind: ckLoadSurvey, paths: @[survey.s, survey.r])
      doAssert st.settle(st.surveyFiles == 2 and not st.surveyLoading(survey.s) and
        not st.surveyLoading(survey.r))
      var before: seq[(SurveyLayerId, string, int)]
      for l in st.survey.layers:
        if l.origin == loSurveyFile:
          before.add (l.id, l.path, l.points[prSource].len + l.points[prReceiver].len)
      # the join held at its step by another job reading the file, the files on
      # the map again from its read
      gate.close()
      discard st.jobs.submit(JobSpec(title: "Read it", lane: jlBackground, reads: @[path]),
        proc (ctx: JobContext) {.gcsafe.} = gate.waitAt(ctx))
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: sps(survey.s, survey.r), joinOptions: JoinOptions(trailingDigits: true))
      doAssert st.settle(st.joinUnderWay.step == jpJoining)
      var replaced = 0
      for l in st.survey.layers:
        if l.origin == loSurveyFile and before.allIt(it[0] != l.id): inc replaced
      doAssert replaced == 2, "the import's loads replaced " & $replaced & " layers"
      doAssert st.jobs.cancel(st.joinUnderWay.job)
      doAssert st.settle(st.joinUnderWay.job == NoJob)
      gate.open()
      doAssert st.joinReport.outcome == joCancelled
      doAssert "The survey import was cancelled: stations-only.sgd is as it was, and so is " &
        "the map." == st.words, st.words
      var after: seq[(SurveyLayerId, string, int)]
      for l in st.survey.layers:
        if l.origin == loSurveyFile:
          after.add (l.id, l.path, l.points[prSource].len + l.points[prReceiver].len)
      doAssert after == before, "the map after the cancel: " & $after & ", before: " & $before
      echo "tjoin: a cancelled import put back the 2 layers it replaced"

  block cancelInTheStep:
    # The step that changes the keys runs to its end: a cancel then is refused,
    # and the step is never left behind as cancelled while it still works.
    withFixtures fx:
      let path = fx.stationsSegd()
      let survey = fx.surveySps()
      var st = initAppState()
      st.opened(path)
      installSteps()
      holdStep("matching") # the step, as a join of millions of traces holds it
      let before = st.joinReport.serial
      st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
        joinFiles: sps(survey.s, survey.r, survey.x), joinUnits: JoinUnits(survey: suMetres))
      doAssert st.settle(inStep("matching").len == 1), "the join's step runs"
      let job = st.joinUnderWay.job
      let said = st.log.len
      st.apply Command(kind: ckCancelJob, job: job)
      var refused = false
      for e in said ..< st.log.len:
        if "cannot be cancelled" in st.log[e].text: refused = true
      doAssert refused, "the cancel is refused, and said so"
      advanceFsClock(initDuration(seconds = 10)) # far past any grace: still not abandoned
      for _ in 1 .. 3: discard st.drainInbox()
      doAssert st.joinUnderWay.job == job and st.joinReport.serial == before,
        "still joining: " & st.words
      doAssert not st.jobs.info(job).get.abandoned
      releaseStep("matching")
      doAssert st.settle(st.joinReport.serial > before)
      doAssert st.joinReport.outcome == joJoined, $st.joinReport.outcome & ": " & st.words
      doAssert st.sessions[0].file.keysRevision == 1
      doAssert st.readsAgain(path) and st.panel(MainPanel).laidOut,
        "the panel reads the file again"
      echo "tjoin: a cancel in the step refused, the join done"

  block pointCodesSaidOnce:
    # A receiver station the R file gives with two codes of one letter (G1,
    # G2: the later is used) is said once in the log, by the station, however
    # many traces it has; a survey with one code a station says nothing of
    # codes. Seen to fail: with the join's `pointCodeWarnings` left out, "no
    # warning of the two stations".
    withFixtures fx:
      let path = fx.stationsSegd()
      let survey = fx.surveySps()
      proc point(line, pt, x: float64; code: string): SpsPoint =
        SpsPoint(kind: pkReceiver, line: line, point: pt, index: 1, code: code, easting: x,
          northing: OriginY, elevation: Elevation, dayOfYear: -1, hour: -1, minute: -1, second: -1)
      var r = SpsFile(headers: @[SpsHeader(code: "00", description: "SPS format version num.",
        data: "SPS 2.1;")])
      for c in 1 .. Channels:
        r.points.add point(RcvLine, FirstRcvPoint + float64(c - 1), rcvX(c), "G1")
      for c in 1 .. 2: # the first two stations again, with the same letter's other number
        r.points.add point(RcvLine, FirstRcvPoint + float64(c - 1), rcvX(c), "G2")
      doAssert writeSps(r, fx.dir / "coded.r").len == 0
      func said(st: AppState): seq[string] =
        for e in st.log:
          if "has several point codes" in e.text: result.add e.text
      var st = initAppState()
      st.opened(path)
      st.join(sps(survey.s, fx.dir / "coded.r", survey.x))
      doAssert st.joinReport.outcome == joJoined, st.words
      let told = st.said
      doAssert told.len == 2, "no warning of the two stations: " & $told
      doAssert "receiver 100.0/101.0/1 has several point codes (G1, G2)" in told[0], told[0]
      var plain = initAppState()
      plain.opened(path)
      plain.join(sps(survey.s, survey.r, survey.x))
      doAssert plain.said.len == 0, $plain.said

  echo "tjoin: done"

when isMainModule:
  main()
