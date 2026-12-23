## A project folder renamed or moved on this computer finds its records database again, by one
## question (D615): its folder has no database, and this computer holds the one of the same
## project id whose recorded folder is gone.
##
## - renamed: the question names the old folder; no records database is open while it waits
##   and no job waits on it; the survey notice is quiet; the agent's project part shows it.
##   No: the project's own database is tried, and the kept one may be offered again. Yes: the old
##   database is renamed to this folder's key (the empty one goes) and the survey is back; the
##   next open asks nothing (this folder's database holds records).
## - the old folder still present (a copy of the project): no question.
## - two databases of the id whose folders are gone: the one opened last is offered and the
##   question says how many; a database that records no folder is never offered.
## - leaving drops the question, and a take whose project was left is not waited for.
## - an answer with nothing asked does nothing; the database open now is not offered; a take
##   into a folder whose database holds records moves nothing.
## - a project given an id at open uses its own empty database without a question.
##
## Seen to fail first (today's open, before the question): the renamed project opened a new
## empty database, "the renamed project's survey is gone". Each guard removed alone failed:
## the records check of this folder's database ("asked though the folder's database holds
## records"), `job_meta` counted as records ("not asked again after no"), the gone check ("the
## survey did not come back"), the recorded-folder and key-name checks (the unnamed or odd
## database offered), the open database's exclusion ("the database open now was offered"),
## the answer with nothing asked ("started a take"), the take no longer waited for ("was
## waited for"), the drop at a leave ("the question outlived its project"), the wait in
## `adoptRecords` ("a records database is open while the question waits"), the quiet notice
## ("the survey notice while asking"), the records home check ("looked under the working
## folder"), and the take's refusals (`moveProjectDb`, `moveDbFolder`).
## With destination removal before source validation, a nested source erased the destination.
## Without rechecking the premise on Yes, a restored folder lost its database.
## Without excluding the destination's key, an interrupted take offered its own database.
## With an unchecked directory walk, a file in place of the source directory was renamed.
## Without the list-edit refusal during the question, a kept trace rule was accepted and lost.
## With the empty-store promise still in the refusal, Yes said it opened a new empty database
## after opening the destination database that had acquired a survey.
## Refusing every existing aside blocked Yes after an interrupted take. Skipping the row
## check removed a survey. Without the file and folder checks, an archive or the target of
## a link was removed. Ignoring failed cleanup let the take proceed with the aside still there.
## Checking only the working file at open offered a take that an archive would block.
## Removing only files listed before the row check left the SHM created by a WAL read.
## Raising only the restore error lost the original rename failure in Messages.
## Checking only the destination at open asked over an aside Yes refused (rows, another file,
## an unreadable database). Clearing the aside before a plain rename refused a take with no
## destination.
## The refusals said "this project folder's records directory" of the aside, and the No message
## promised the offer while the project's database holds no records; the check type was
## private and the move had no raises list (takeChecked did not compile).
## Seen to fail before the shared source check: a kept database with a subfolder was offered
## and Yes refused it ("offered a source Yes refuses"). The No message promised an offer an
## aside with rows blocks ("No promised an offer the aside blocks"). Each removed alone: the
## source check in `findGoneDb` (the same), the unreadable arm of the destination check
## (an unreadable aside "holds records now"), the aside path in its refusal ("cannot clear an
## earlier move's folder: injected rename failure"), and README's earlier wording restored
## ("README promises a cleanup confirmation").
## Seen to fail before the last fixes: No said "a new empty records database" though the
## project's own database had a survey ("No promised a new empty database"); a hard-linked
## file beside the kept database was offered ("offered a hard-linked entry"); a failed rename
## of the destination to its aside said only "injected rename failure"; the question counted
## and called "the one opened last" without saying they are the databases usable here. With
## the unreadable reset of `recordsIn` dropped, an aside whose table query fails (a table
## named `extra"name` with a row) was cleared and the take went on.
## Ignoring which tree is the project changed its id ("the renamed project's survey is gone").
## Without assigning an absent id, "Plain did not get an id".
## The old button and help promised an empty database after one arrived with a survey.
## Reading the button from the dialog source instead of its drawn label left that promise.
## The old No message claimed an unreadable database was in use. Checking a source file
## with `isPlainFile` lost its stat error. Without the plain-directory check, Yes moved
## a link that replaced the source directory while the question waited.

import std/[assertions, json, os, strutils, times]
import imguin/cimgui
import viewSEG/core/[filesystem, geometry, jobs, join, project, projectnif, state]
import viewSEG/ui/imgui/[dbfinddialog, marks]
import viewSEG/core/app/dbfind
import viewSEG/core/records/[projectdbfiles, travelnames]
from viewSEG/core/records/storeprotocol import ssUnavailable
from viewSEG/core/flows/files import surveyBusy
from viewSEG/core/store/db import close, exec, open, dmReadWrite
from viewSEG/core/records/schema import Migrations, RecordsAppId
from viewSEG/core/tracerules import len
from viewSEG/remote/tools import Frontend, runCommand, stateReport
import utils/[fixtures, records, waiting]

func markOf(marks: Marks; name: string): Rect =
  for item in marks:
    if item[0] == name: return item[1]

proc glyphsAt(draw: ptr ImDrawList; pos: ImVec2_c; text: string): bool =
  let expected = ImDrawList_ImDrawList(igGetDrawListSharedData())
  defer: ImDrawList_destroy(expected)
  expected.ImDrawList_ResetForNewFrame()
  expected.ImDrawList_PushClipRect(ImVec2_c(x: -1e6, y: -1e6), ImVec2_c(x: 1e6, y: 1e6), false)
  expected.ImDrawList_AddText_FontPtr(igGetFont(), igGetFontSize(), pos, high(ImU32),
    text.cstring, nil, 0, nil)
  let want = cast[ptr UncheckedArray[ImDrawVert]](expected.VtxBuffer.Data)
  let got = cast[ptr UncheckedArray[ImDrawVert]](draw.VtxBuffer.Data)
  let count = expected.VtxBuffer.Size.int
  if count > 0 and draw.VtxBuffer.Size.int >= count:
    for first in 0..(draw.VtxBuffer.Size.int - count):
      var same = true
      var lineY = -1e30'f32
      var lineShift = 0'f32
      for j in 0..<count:
        let drawn = got[first + j]
        let need = want[j]
        if drawn.uv != need.uv or drawn.pos.x != need.pos.x:
          same = false
          break
        if abs(need.pos.y - lineY) > 0.5:
          lineY = need.pos.y
          lineShift = drawn.pos.y - need.pos.y
          if abs(lineShift) > 0.5: same = false
        elif abs((drawn.pos.y - need.pos.y) - lineShift) > 4:
          same = false
        if not same: break
      if same: result = true

proc ownButtonMiss(st: AppState; label: string): string =
  ## "" when the No button's drawn glyphs are `label`; otherwise why not.
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.DisplaySize = ImVec2_c(x: 1280, y: 800)
  io.DeltaTime = 1.0 / 60
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint
  var ui: DbFindUi
  var seenButton, seenWindow, matched = false
  var glyphCount = 0
  for frame in 0..5:
    igNewFrame()
    var marks: Marks = @[]
    discard igBegin("host", nil, 0)
    discard ui.drawDbFind(st, marks)
    igEnd()
    let button = marks.markOf("records.find.new")
    let window = igFindWindowByName("###records.find")
    if button.size.x > 0: seenButton = true
    if window != nil: seenWindow = true
    if button.size.x > 0 and window != nil:
      let scale = io.DisplayFramebufferScale
      let origin = igGetMainViewport().Pos
      let pad = igGetStyle().FramePadding
      let pos = ImVec2_c(x: origin.x + button.pos.x / scale.x + pad.x,
        y: origin.y + button.pos.y / scale.y + pad.y)
      glyphCount = window.DrawList.VtxBuffer.Size.int
      if glyphsAt(window.DrawList, pos, label): matched = true
      result = "glyphs missed at " & $pos & " verts " & $glyphCount
    elif result.len == 0:
      result = "button " & $seenButton & " window " & $seenWindow
    igRender()
    if matched: break
  if matched: result = ""
  elif result.len == 0: result = "button " & $seenButton & " window " & $seenWindow

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc projectPart(st: AppState): JsonNode =
  let reply = parseJson(st.stateReport(Frontend(), """{"parts":["project"]}"""))
  parseJson(reply["content"][0]["text"].getStr)["project"]

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc settled(st: var AppState): bool =
  st.settle(st.projectOpening.len == 0 and not st.surveyBusy and st.jobs.active.len == 0)

proc openProject(st: var AppState; dir: string) =
  st.apply Command(kind: ckOpenProject, projectPath: dir)
  doAssert st.settled and st.inProject and st.project.dir == dir, "not opened: " & dir

proc idOf(dir: string): string =
  var problems: seq[string] = @[]
  readProject(readFile(documentOf(dir)), ProjectFileName, problems).id

proc keyOf(dir: string): string = projectKey(idOf(dir), canonicalFolder(dir))

proc dbOf(config, dir: string): string = localDir(config, keyOf(dir)) / WorkingName

var
  refusedPath {.threadvar.}: string
  sourceLists {.threadvar.}: int

proc moveFault(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and path == refusedPath:
    raise newException(OSError, "injected rename failure")
  if op == foList and path.lastPathPart == "not a folder": inc sourceLists

proc plainFileStatFault(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foStat and path.lastPathPart == "plain.txt":
    raise newException(OSError, "injected metadata read failure")

proc blockRestore(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foWrite and not dirExists(path) and dirExists(path & ".before-take"):
    try:
      createDir(path)
    except IOError as e:
      raise newException(OSError, e.msg)
    raise newException(OSError, "injected rename failure")

proc listFault(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foList and path == refusedPath:
    raise newException(OSError, "injected listing failure")

proc unreachableFolder(op: FsOp; path: string) {.nimcall, gcsafe, raises: [OSError].} =
  if op == foStat and path.lastPathPart == "Job":
    raiseOSError(OSErrorCode(13), path)

proc answer(st: var AppState; yes: bool) =
  st.answerDbFind(yes)
  doAssert st.settle(not st.dbFind.asking and not st.dbFind.taking and st.recordsReady and
    not st.surveyBusy and st.jobs.active.len == 0), "the answer did not end"

proc noRecords(path: string; logged: bool): DbContent {.nimcall.} = dcEmpty

proc takeChecked(dir, dest: string): bool {.raises: [IOError, OSError].} =
  # Names the exported check type and holds the move to its raises list.
  let check: RecordsCheck = noRecords
  fs.moveDbFolder(dir, dest, WorkingName, check)

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    let field = fx.dir / "field"
    createDir(field)
    let paths = fx.surveySps()
    let job = fx.dir / "Job"
    var st = start(config)
    st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
    doAssert st.settle(st.inProject and st.jobs.active.len == 0)
    st.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[
      JoinFile(path: paths.r, kind: jkSps), JoinFile(path: paths.s, kind: jkSps)])
    doAssert st.settle(st.project.surveyHeld and not st.surveyBusy and st.jobs.active.len == 0)
    let oldDb = st.recordsFile
    st.shutdown()
    let renamed = fx.dir / "Job renamed"
    moveDir(job, renamed)
    let id = idOf(renamed)
    let offered = ProjectDb(key: oldDb.parentDir.lastPathPart, folder: job)

    block renamedNo:
      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking, "the renamed project's survey is gone: " & st.recordsFile
      let words = st.dbFind.question
      doAssert words == "This project's database was kept for " & job &
        ", which is gone. Use it here?", words
      doAssert st.recordsFile == "", "a records database is open while the question waits"
      doAssert st.jobs.active.len == 0, "a job waits for the answer"
      let part = st.projectPart
      doAssert part["recordsQuestion"].getStr == words, $part
      doAssert part["survey"]["notice"].getStr == "", "the survey notice while asking"
      st.agentLevel = alKeep
      var applied = false
      let request = """{"kind":"trace rule","ruleLine":1001,"rulePoint":101,"ruleIndex":1,
        "ruleComponent":12,"ruleKind":"killed","ruleOn":true,"ruleFrom":1772323230}"""
      let reply = parseJson(st.runCommand(Frontend(), request, applied))
      let result = parseJson(reply["content"][0]["text"].getStr)
      doAssert applied and result["ignored"].getBool, "a trace rule was accepted while asking"
      doAssert "the project is waiting for its records database" in $result["messages"], $result
      doAssert st.traceRules.len == 0 and st.project.doc.traceRules.len == 0
      st.answer(yes = false)
      doAssert st.recordsFile == dbOf(config, renamed), st.recordsFile
      doAssert not st.project.surveyHeld, "no took the old database"
      doAssert fileExists(oldDb), "no moved the old database"
      doAssert st.said("This project will try to open its own records database.")
      doAssert st.said("The one kept for " & job & " stays where it is on this computer " &
        "and may be offered again at the next open."), "the No message"
      doAssert st.projectPart["recordsQuestion"].getStr == ""
      st.shutdown()

    block blockedDestination:
      let own = dbOf(config, renamed)
      let archive = own.parentDir / "records-old-schema-1.vsdb"
      copyFile(oldDb, archive)
      let saved = readFile(archive)
      st = start(config)
      st.openProject(renamed)
      doAssert not st.dbFind.asking, "archive did not suppress the question"
      doAssert st.recordsFile == own and st.projectPart["recordsQuestion"].getStr == ""
      st.shutdown()
      doAssert readFile(archive) == saved and fileExists(oldDb)
      removeFile(archive)
      let extra = own.parentDir / "other"
      createDir(extra)
      doAssert findGoneDb(config, id, renamed).gone == 0, "offered over a subfolder"
      moveFile(own, fx.dir / WorkingName)
      doAssert findGoneDb(config, id, renamed).gone == 0, "offered over a non-database entry"
      moveFile(fx.dir / WorkingName, own)
      removeDir(extra)

      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking
      copyFile(oldDb, archive)
      st.answer(yes = true)
      doAssert st.said(own.parentDir & " also contains " & archive.lastPathPart),
        "the archive did not refuse the take"
      doAssert readFile(archive) == saved and fileExists(oldDb) and not st.project.surveyHeld
      st.shutdown()
      removeFile(archive)

    block refusedTakeKeepsFiles:
      let own = dbOf(config, renamed)
      let archive = own.parentDir / "records-old-schema-1.vsdb"
      let nested = oldDb.parentDir / "inside"
      createDir(nested)
      doAssert findGoneDb(config, id, renamed).gone == 0, "offered a source Yes refuses"
      st = start(config)
      st.openProject(renamed)
      doAssert not st.dbFind.asking, "asked though Yes refuses the source"
      st.shutdown()
      removeDir(nested)
      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking
      createDir(nested)
      copyFile(oldDb, archive)
      let saved = readFile(archive)
      st.answer(yes = true)
      doAssert fileExists(archive), "a refused take deleted the archived database"
      doAssert readFile(archive) == saved, "a refused take changed the archived database"
      doAssert fileExists(oldDb) and dirExists(nested), "a refused take moved the source"
      doAssert st.said(nested & " is not a plain file"), "the nested source was not reported"
      st.shutdown()
      removeDir(nested)
      let empty = readFile(own)
      let moved = moveProjectDb(config, offered, keyOf(renamed))
      doAssert moved.why.endsWith(archive.lastPathPart), "the archive did not refuse the take"
      doAssert readFile(own) == empty and readFile(archive) == saved and fileExists(oldDb),
        "the archive refusal changed the databases"
      removeFile(archive)

    block hardLinkedSourceEntry:
      when not defined(windows):
        let notes = oldDb.parentDir / "notes.txt"
        let link = fx.dir / "notes link"
        writeFile(notes, "kept")
        createHardlink(notes, link)
        doAssert findGoneDb(config, id, renamed).gone == 0, "offered a hard-linked entry"
        let moved = moveProjectDb(config, offered, keyOf(renamed))
        doAssert moved.why == notes & " is not a plain file", moved.why
        doAssert fileExists(oldDb) and readFile(notes) == "kept"
        removeFile(link)
        removeFile(notes)

    block sourceEntryStatFailure:
      let notes = oldDb.parentDir / "plain.txt"
      writeFile(notes, "kept")
      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking
      setFsHook(plainFileStatFault)
      try:
        doAssert findGoneDb(config, id, renamed).gone == 0, "offered a source with a stat error"
        st.answer(yes = true)
        let reason = "cannot look at " & notes & ": injected metadata read failure"
        doAssert st.said(reason), "Messages lost the source file's metadata error"
        doAssert fileExists(oldDb) and readFile(notes) == "kept"
      finally:
        setFsHook(nil)
        st.shutdown()
        removeFile(notes)

    block failedRenameRestores:
      let own = dbOf(config, renamed)
      let empty = readFile(own)
      let saved = readFile(oldDb)
      refusedPath = own.parentDir
      setFsHook(moveFault)
      let moved = moveProjectDb(config, offered, keyOf(renamed))
      setFsHook(nil)
      refusedPath = ""
      doAssert moved.why == "injected rename failure", moved.why
      doAssert fileExists(own), "the failed rename did not put back the empty database"
      doAssert readFile(own) == empty and readFile(oldDb) == saved,
        "the failed rename changed the databases"
      let aside = own.parentDir & ".before-take"
      refusedPath = aside
      setFsHook(moveFault)
      let setAside = moveProjectDb(config, offered, keyOf(renamed))
      setFsHook(nil)
      refusedPath = ""
      doAssert setAside.why == "cannot set the empty records database aside as " & aside &
        ": injected rename failure", setAside.why
      doAssert readFile(own) == empty and readFile(oldDb) == saved and not dirExists(aside)

    block failedRestore:
      let own = dbOf(config, renamed)
      let aside = own.parentDir & ".before-take"
      let empty = readFile(own)
      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking
      setFsHook(blockRestore)
      try:
        st.answer(yes = true)
      finally:
        setFsHook(nil)
      let reason = "cannot put the empty records database back from " & aside
      doAssert st.said(reason), "no restore error"
      var refusal = ""
      for entry in st.log:
        if reason in entry.text: refusal = entry.text
      doAssert "injected rename failure" in refusal, "lost the rename error"
      doAssert fileExists(oldDb) and readFile(aside / WorkingName) == empty
      st.shutdown()
      removeDir(aside)

    block unsafeAside:
      let own = dbOf(config, renamed)
      let aside = own.parentDir & ".before-take"
      let main = aside / WorkingName
      let archive = aside / "records-old-schema-1.vsdb"
      createDir(aside)
      proc refused(reason: string) =
        let moved = moveProjectDb(config, offered, keyOf(renamed))
        doAssert aside in moved.why, reason
        doAssert fileExists(oldDb) and fileExists(own) and dirExists(aside)
      copyFile(oldDb, main)
      refused("populated aside taken")
      doAssert readFile(main) == readFile(oldDb)
      removeFile(main)
      refused("empty folder taken")
      copyFile(own, main)
      copyFile(oldDb, archive)
      refused("archive in aside ignored")
      doAssert readFile(main) == readFile(own) and readFile(archive) == readFile(oldDb)
      removeDir(aside)
      when defined(posix):
        let target = fx.dir / "linked"
        createDir(target)
        copyFile(own, target / WorkingName)
        createSymlink(target, aside)
        refused("linked aside taken")
        doAssert fileExists(target / WorkingName), "linked database removed"
        removeFile(aside)

    block asideCheckedAsYes:
      let own = dbOf(config, renamed)
      let aside = own.parentDir & ".before-take"
      let main = aside / WorkingName
      createDir(aside)
      copyFile(oldDb, main)
      doAssert findGoneDb(config, id, renamed).gone == 0, "offered over an aside with rows"
      let rows = moveProjectDb(config, offered, keyOf(renamed)).why
      doAssert rows == "cannot clear an earlier move's folder: the records database in " &
        aside & " holds records now", rows
      st = start(config)
      st.openProject(renamed)
      doAssert not st.dbFind.asking, "asked though Yes cannot clear the aside"
      doAssert st.recordsFile == own and fileExists(oldDb)
      st.shutdown()
      doAssert readFile(main) == readFile(oldDb), "the open changed the aside"
      copyFile(own, main)
      writeFile(aside / "notes.txt", "kept")
      doAssert findGoneDb(config, id, renamed).gone == 0, "offered over an aside with a file"
      let other = moveProjectDb(config, offered, keyOf(renamed)).why
      doAssert other == "cannot clear an earlier move's folder: " & aside &
        " also contains notes.txt", other
      removeFile(aside / "notes.txt")
      writeFile(main, "not a database")
      doAssert findGoneDb(config, id, renamed).gone == 0, "offered over an unreadable aside"
      removeDir(aside)
      doAssert findGoneDb(config, id, renamed).gone == 1, "not offered without the aside"

    block asideErrorsKeepThePath:
      let own = dbOf(config, renamed)
      let aside = own.parentDir & ".before-take"
      let main = aside / WorkingName
      createDir(aside)
      writeFile(main, "unreadable")
      let unreadable = moveProjectDb(config, offered, keyOf(renamed)).why
      doAssert unreadable == "cannot clear an earlier move's folder: the records database in " &
        aside & " cannot be read", unreadable
      copyFile(own, main)
      var c = open(main, RecordsAppId, Migrations, dmReadWrite)
      c.exec("CREATE TABLE \"extra\"\"name\" (x)")
      c.exec("INSERT INTO \"extra\"\"name\" VALUES (1)")
      c.close()
      let late = moveProjectDb(config, offered, keyOf(renamed)).why
      doAssert late == "cannot clear an earlier move's folder: the records database in " &
        aside & " cannot be read", late
      doAssert fileExists(main) and fileExists(oldDb) and fileExists(own),
        "a failed table query cleared the aside"
      copyFile(own, main)
      proc refusedWith(hook: FsHook; path: string): string =
        refusedPath = path
        setFsHook(hook)
        try:
          result = moveProjectDb(config, offered, keyOf(renamed)).why
        finally:
          setFsHook(nil)
          refusedPath = ""
        doAssert fileExists(oldDb) and fileExists(own) and fileExists(main)
      let removal = refusedWith(moveFault, main)
      doAssert removal == "cannot clear an earlier move's folder " & aside &
        ": injected rename failure", removal
      let listing = refusedWith(listFault, aside)
      doAssert listing == "cannot clear an earlier move's folder " & aside &
        ": injected listing failure", listing
      removeDir(aside)

    block noWithAsideRows:
      let privateConfig = fx.dir / "no over rows"
      let source = localDir(privateConfig, offered.key)
      let aside = dbOf(privateConfig, renamed).parentDir & ".before-take"
      createDir(source)
      copyFile(oldDb, source / WorkingName)
      createDir(aside)
      copyFile(oldDb, aside / WorkingName)
      st = start(privateConfig)
      st.openProject(renamed)
      doAssert st.dbFind.asking, "not asked though Yes is a plain rename"
      st.answer(yes = false)
      doAssert not st.said("is offered again"), "No promised an offer the aside blocks"
      st.shutdown()
      st = start(privateConfig)
      st.openProject(renamed)
      doAssert not st.dbFind.asking, "asked over an aside with rows"
      doAssert fileExists(source / WorkingName) and fileExists(aside / WorkingName)
      st.shutdown()

    block docsPromiseNoCleanup:
      const readme = staticRead("../README.md")
      doAssert "and any cleanup" notin readme, "README promises a cleanup confirmation"

    block asideWithoutDestination:
      let privateConfig = fx.dir / "no destination"
      let source = localDir(privateConfig, offered.key)
      let aside = dbOf(privateConfig, renamed).parentDir & ".before-take"
      createDir(source)
      copyFile(oldDb, source / WorkingName)
      createDir(aside)
      writeFile(aside / "notes.txt", "kept")
      doAssert findGoneDb(privateConfig, id, renamed).gone == 1, "not offered"
      st = start(privateConfig)
      st.openProject(renamed)
      doAssert st.dbFind.asking, "not asked though Yes is a plain rename"
      st.answer(yes = true)
      doAssert st.project.surveyHeld and not dirExists(source), "the aside refused the rename"
      doAssert readFile(aside / "notes.txt") == "kept", "the rename touched the aside"
      st.shutdown()

    block stoppedBetweenRenames:
      let privateConfig = fx.dir / "stopped"
      let source = localDir(privateConfig, offered.key)
      let aside = dbOf(privateConfig, renamed).parentDir & ".before-take"
      createDir(source)
      copyFile(oldDb, source / WorkingName)
      createDir(aside)
      copyFile(dbOf(config, renamed), aside / WorkingName)
      createDir(dbOf(privateConfig, renamed).parentDir)
      copyFile(dbOf(config, renamed), dbOf(privateConfig, renamed))
      refusedPath = aside
      setFsHook(moveFault)
      try:
        let moved = moveProjectDb(privateConfig, offered, keyOf(renamed))
        doAssert aside in moved.why and dirExists(source), "ignored failed aside removal"
      finally:
        setFsHook(nil)
        refusedPath = ""
      copyFile(dbOf(config, renamed), aside / WorkingName)
      writeFile(aside / (WorkingName & "-wal"), "")
      st = start(privateConfig)
      st.openProject(renamed)
      doAssert st.dbFind.asking and fileExists(aside / WorkingName)
      st.answer(yes = true)
      doAssert not dirExists(aside), "Yes left the empty aside behind"
      doAssert st.project.surveyHeld and not dirExists(source)
      st.shutdown()

    block oldFolderReturned:
      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking
      createDir(job)
      st.answer(yes = true)
      doAssert fileExists(oldDb), "Yes took the database of a folder that came back"
      doAssert not st.project.surveyHeld, "Yes opened the database of a folder that came back"
      doAssert st.said("the recorded project folder is present"), "no explanation for refusal"
      st.shutdown()
      removeDir(job)

    block offeredDatabaseGone:
      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking
      let hidden = fx.dir / WorkingName
      moveFile(oldDb, hidden)
      st.answer(yes = true)
      doAssert st.said("the offered database is no longer there"), "no missing database refusal"
      doAssert fileExists(hidden) and dirExists(oldDb.parentDir), "Yes moved the source folder"
      st.shutdown()
      moveFile(hidden, oldDb)

    block recordedFolderChanged:
      let other = fx.dir / "other missing folder"
      var c = open(oldDb, RecordsAppId, Migrations, dmReadWrite)
      c.writeTravelMeta(TravelMeta(projectId: id, projectFolder: other))
      c.close()
      let moved = moveProjectDb(config, offered, keyOf(renamed))
      doAssert moved.why == "the offered database no longer records " & job, moved.why
      doAssert fileExists(oldDb)
      c = open(oldDb, RecordsAppId, Migrations, dmReadWrite)
      c.writeTravelMeta(TravelMeta(projectId: id, projectFolder: job))
      c.close()

    block recordedFolderUnreachable:
      setFsHook(unreachableFolder)
      let moved = moveProjectDb(config, offered, keyOf(renamed))
      setFsHook(nil)
      doAssert moved.why == "the recorded project folder cannot be reached", moved.why
      doAssert fileExists(oldDb)

    block interruptedTake:
      let config2 = fx.dir / "interrupted"
      let own = localDir(config2, keyOf(renamed)) / WorkingName
      createDir(own.parentDir)
      copyFile(dbOf(config, renamed), own)
      var c = open(own, RecordsAppId, Migrations, dmReadWrite)
      c.writeTravelMeta(TravelMeta(projectId: id, projectFolder: job))
      c.close()
      let self = ProjectDb(key: keyOf(renamed), folder: job)
      let mistaken = moveProjectDb(config2, self, self.key)
      doAssert mistaken.why == "the offered database already has this project folder's key",
        "a take into its own key was not refused"
      st = start(config2)
      st.openProject(renamed)
      doAssert not st.dbFind.asking, "reopening after a take offered its own database"
      doAssert fileExists(own), "reopening after a take removed its own database"
      st.shutdown()

    when defined(posix):
      block linkedSourceWhileAsking:
        let current = fx.dir / "Source became a link"
        copyDir(renamed, current)
        let privateConfig = fx.dir / "linked source config"
        let source = localDir(privateConfig, offered.key)
        createDir(source)
        copyFile(oldDb, source / WorkingName)
        st = start(privateConfig)
        st.openProject(current)
        doAssert st.dbFind.asking
        let held = fx.dir / "Held source"
        moveDir(source, held)
        createSymlink(held, source)
        let own = dbOf(privateConfig, current)
        try:
          st.answer(yes = true)
          doAssert st.said(source & " is not a plain directory"),
            "Yes did not refuse the linked source directory"
          doAssert symlinkExists(source) and fileExists(held / WorkingName) and
            not symlinkExists(own.parentDir)
          doAssert not st.project.surveyHeld, "Yes opened the survey through the link"
        finally:
          st.shutdown()
          if symlinkExists(source): removeFile(source)
          if symlinkExists(own.parentDir): removeFile(own.parentDir)

    block unlistableSource:
      let source = fx.dir / "not a folder"
      let dest = fx.dir / "move destination"
      writeFile(source, "file")
      sourceLists = 0
      setFsHook(moveFault)
      try:
        doAssertRaises(IOError):
          discard fs.moveDbFolder(source, dest, WorkingName, noRecords)
      finally:
        setFsHook(nil)
      doAssert sourceLists == 0, "the move tried to list a source that is a file"
      doAssert fileExists(source) and not fileExists(dest), "an unlistable source moved"

    block takeIntoRecords:
      let into = id & "-1111111111111111"
      let own = localDir(config, into) / WorkingName
      createDir(own.parentDir)
      copyFile(oldDb, own)
      let moved = moveProjectDb(config, offered, into)
      doAssert moved.why == "the records database in " & own.parentDir & " holds records now",
        moved.why
      doAssert fileExists(own) and fileExists(oldDb)
      removeDir(own.parentDir)

    block recordsArrivedWhileAsking:
      let current = fx.dir / "With its own records"
      copyDir(renamed, current)
      st = start(config)
      st.openProject(current)
      doAssert st.dbFind.asking
      let own = dbOf(config, current)
      createDir(own.parentDir)
      copyFile(oldDb, own)
      st.answer(yes = true)
      doAssert st.recordsFile == own and st.project.surveyHeld and fileExists(oldDb),
        "the project did not open its own populated database after refusal"
      let refusal = "The records database kept for " & job & " could not be taken: " &
        "the records database in " & own.parentDir & " holds records now."
      var message = ""
      for entry in st.log:
        if entry.text.startsWith(refusal): message = entry.text
      doAssert message == refusal, "the refusal promised an empty database: " & message
      st.shutdown()

    block recordsArrivedThenNo:
      let current = fx.dir / "Own records then no"
      copyDir(renamed, current)
      st = start(config)
      st.openProject(current)
      doAssert st.dbFind.asking
      let own = dbOf(config, current)
      createDir(own.parentDir)
      copyFile(oldDb, own)
      const
        help = staticRead("../docs/project.md")
        label = "Use this folder's database"
      let at = help.find(label)
      let nearby = if at >= 0: help[at ..< min(at + 160, help.len)] else: ""
      let missed = st.ownButtonMiss(label)
      doAssert missed.len == 0, "the No button or its help promises an empty database: " & missed
      doAssert at >= 0 and "tries to open the project's own database" in nearby,
        "the No button or its help promises an empty database"
      st.answer(yes = false)
      doAssert st.recordsFile == own and st.project.surveyHeld and fileExists(oldDb)
      doAssert st.said("This project will try to open its own records database. The one kept " &
        "for " & job & " stays where it is on this computer and may be offered again at the " &
        "next open."), "the No message or its conditional reoffer changed"
      st.shutdown()

    block unreadableRecordsArrivedThenNo:
      let current = fx.dir / "Unreadable records then no"
      copyDir(renamed, current)
      st = start(config)
      st.openProject(current)
      doAssert st.dbFind.asking
      let own = dbOf(config, current)
      let unreadable = repeat("not a records database", 20)
      createDir(own.parentDir)
      writeFile(own, unreadable)
      st.answerDbFind(yes = false)
      doAssert st.settle(not st.dbFind.asking and st.recordsStatus.state == ssUnavailable and
        st.recordsStatus.path == own), "the project did not report its database unavailable"
      doAssert readFile(own) == unreadable and fileExists(oldDb)
      doAssert st.said("This project will try to open its own records database."),
        "No said it uses the unreadable database"
      st.shutdown()

    block renamedYes:
      let own = dbOf(config, renamed)
      let aside = own.parentDir & ".before-take"
      createDir(aside)
      copyFile(own, aside / WorkingName)
      writeFile(aside / (WorkingName & "-wal"), "")
      writeFile(aside / (WorkingName & "-shm"), "")
      st = start(config)
      st.openProject(renamed)
      doAssert st.dbFind.asking, "not asked again after no"
      doAssert fileExists(aside / WorkingName), "the question cleared the aside before Yes"
      st.answer(yes = true)
      doAssert st.recordsFile == dbOf(config, renamed), st.recordsFile
      doAssert st.project.surveyHeld and st.project.doc.store.receivers > 0,
        "the survey did not come back"
      doAssert not dirExists(oldDb.parentDir), "the old database's folder is still there"
      doAssert not dirExists(aside), "Yes did not clear the stale database and side files"
      doAssert st.said("This project uses the records database kept for " & job)
      st.shutdown()
      # another database of the id whose folder is gone: still not offered
      let other = localDir(config, id & "-2222222222222222")
      createDir(other)
      copyFile(dbOf(config, renamed), other / WorkingName)
      var c = open(other / WorkingName, RecordsAppId, Migrations, dmReadWrite)
      c.writeTravelMeta(TravelMeta(projectId: id, projectFolder: fx.dir / "Elsewhere"))
      c.close()
      st = start(config)
      st.openProject(renamed)
      doAssert not st.dbFind.asking, "asked though the folder's database holds records"
      doAssert st.project.surveyHeld
      st.shutdown()
      removeDir(other)

    let copy = fx.dir / "Job copy"
    block oldFolderPresent:
      copyDir(renamed, copy)
      st = start(config)
      st.openProject(copy)
      doAssert not st.dbFind.asking, "asked though the old folder is there"
      doAssert st.recordsFile == dbOf(config, copy) and not st.project.surveyHeld
      st.shutdown()

    let third = fx.dir / "Third"
    block twoGone:
      # a database of the id that records no folder, opened last of all: never offered
      let unnamed = localDir(config, id & "-ffffffffffffffff")
      createDir(unnamed)
      copyFile(dbOf(config, renamed), unnamed / WorkingName)
      var c = open(unnamed / WorkingName, RecordsAppId, Migrations, dmReadWrite)
      c.writeTravelMeta(TravelMeta(projectId: id,
        lastOpenedAt: (getTime() + initDuration(hours = 1)).toUnix * 1_000_000_000))
      c.close()
      # and one in a folder whose name is not a key: never offered either
      let odd = localDir(config, id & "-odd")
      createDir(odd)
      copyFile(unnamed / WorkingName, odd / WorkingName)
      c = open(odd / WorkingName, RecordsAppId, Migrations, dmReadWrite)
      c.writeTravelMeta(TravelMeta(projectId: id, projectFolder: fx.dir / "nowhere",
        lastOpenedAt: (getTime() + initDuration(hours = 2)).toUnix * 1_000_000_000))
      c.close()
      # and the newest gone one, with a subfolder the move refuses: neither offered nor counted
      let nested = localDir(config, id & "-eeeeeeeeeeeeeeee")
      createDir(nested / "inside")
      copyFile(unnamed / WorkingName, nested / WorkingName)
      c = open(nested / WorkingName, RecordsAppId, Migrations, dmReadWrite)
      c.writeTravelMeta(TravelMeta(projectId: id, projectFolder: fx.dir / "gone too",
        lastOpenedAt: (getTime() + initDuration(hours = 3)).toUnix * 1_000_000_000))
      c.close()
      createDir(fx.dir / "aside")
      moveDir(renamed, fx.dir / "aside" / "Job renamed")
      moveDir(copy, third)
      st = start(config)
      st.openProject(third)
      doAssert st.dbFind.asking
      let words = st.dbFind.question
      doAssert ("kept for " & copy & ",") in words, words
      doAssert words.endsWith("\n\nThis computer holds 2 databases of this project whose " &
        "folders are gone and that can be used here: this is the one of them opened last."), words
      removeDir(nested)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.recordsReady)
      doAssert not st.dbFind.asking, "the question outlived its project"
      doAssert st.recordsFile == recordsFileIn(config), st.recordsFile
      st.shutdown()

    block leftWhileTaking:
      st = start(config)
      st.openProject(third)
      doAssert st.dbFind.asking
      st.answerDbFind(yes = true)
      st.apply Command(kind: ckCloseProject)
      doAssert st.settle(not st.inProject and st.recordsReady and st.jobs.active.len == 0)
      doAssert not st.said("This project uses the records database kept for"),
        "a take whose project was left was waited for"
      doAssert st.recordsFile == recordsFileIn(config), st.recordsFile
      st.shutdown()

    block openNotOffered:
      var f = DbFind()
      let gone = FoundDb(offered: ProjectDb(key: keyOf(third), folder: copy), gone: 1,
        into: id & "-0000000000000000")
      f.offer(third, gone, config, dbOf(config, third))
      doAssert not f.asking, "the database open now was offered"
      f.offer(third, gone, config, "")
      doAssert f.asking

    block takeRefused:
      let into = id & "-1111111111111111"
      doAssert moveProjectDb(config, ProjectDb(key: "nope"), into).why ==
        "it is not the name of a project database"
      st = start(config)
      st.openProject(third) # its database holds no records: asked again
      st.answer(yes = false) # its database is open now: the store holds it
      doAssertRaises(IOError):
        discard takeChecked(st.recordsFile.parentDir, fx.dir / "out")
      doAssert fileExists(st.recordsFile)
      st.shutdown()

    block noRecordsHome:
      # a run that keeps no records looks for none, not under its working folder
      let here = getCurrentDir()
      setCurrentDir(config)
      var bare = initAppState()
      bare.openProject(third)
      doAssert not bare.dbFind.asking, "looked under the working folder"
      bare.shutdown()
      setCurrentDir(here)

    block noId:
      let plain = fx.dir / "Plain"
      createDir(plain)
      writeFile(documentOf(plain), projectDocument(ProjectDoc(name: "Plain")))
      st = start(config)
      st.openProject(plain)
      doAssert not st.dbFind.asking
      doAssert st.settle(st.recordsReady)
      doAssert isProjectId(idOf(plain)), "Plain did not get an id"
      doAssert st.recordsFile == dbOf(config, plain), st.recordsFile
      doAssert st.surveyNotice.len == 0, "Plain has no originals to offer"
      st.answerDbFind(yes = true)
      doAssert st.jobs.active.len == 0, "an answer with nothing asked started a take"
      st.shutdown()

when isMainModule:
  main()
