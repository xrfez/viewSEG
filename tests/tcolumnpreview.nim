## Excluding the left edge or including the right chose the wrong band at a boundary.
## Keeping the first series colour lost the field palette and its repeat.
## Removing the summary hold failed with "rejected ranges queued a summary".
## Removing the preview hold failed with "rejected ranges queued a preview job".
## Letting a rejected summary update the selection cleared another file's reading.
## Removing the held reply guard failed with "a late preview replaced the held reading".
## Removing the held failure guard failed with "a late failure replaced the held reading".
## Checking SPS ranges on SEG P1 held back its fixed-column preview.
## Forgetting the selected summary before copying it blanked the row during edits.
## Taking lines on a column error unwrapped an empty preview.
## Dropping a background reply lost the untold row. Treating it as selected replaced the lines.
## Without clearing on a file change, the next file showed the last file's lines.
## Skipping the draft ignored the header. Clearing on every edit blanked the lines.
## Accepting a superseded job replaced the edited reading with its late answer.
## SPS preview jobs and their fixed-width ruler and field bands.
## Treating a full 4096-byte prefix as whole let a project import its last P1 line.
## Seen to fail with empty bands, ruler or job result. Individual guard removals
## covered assigned columns, hit ranges, ruler tens, explicit and kept choices,
## regular files, open failure, empty buffers, the byte limit and record trimming,
## stale mail, cancelled work and replacement of a running request.
## Without the held observation's bounds check, an unrelated preview reads past
## the missing original lookup.
## An edit that reused a kept head returned the previous job after a same-size
## rewrite whose modification time was put back (`edited != first`).
## A proc-local `AT_FDCWD` (0, shadowing `<fcntl.h>`) failed `utimensat` on a relative path.
## Looking in Jobs history loses a failed preview after its job is removed.
## Ignoring a cancelled ending leaves the current preview waiting for mail.
## The longer preview read retold an unknown 60-card head as P1. Giving a P1 the
## SPS reading instead changes its raw lines. Ignoring either preview limit keeps
## a partial last line or too many lines.
import std/[assertions, importutils, options, os, sequtils, strutils, tempfiles, times]
import parseSEG/survey/sps
import viewSEG/core/[filekinds, jobs, join, project, state]
import viewSEG/core/app/[surveypreview, surveyrequest]
from viewSEG/core/inbox import Msg, mkSurveyPreview
import viewSEG/view/columnbands
from viewSEG/view/theme import EverforestDark, withAlpha
import utils/[faultyfs, waiting]

when defined(posix):
  type
    Timespec {.importc: "struct timespec", header: "<time.h>", completeStruct.} = object
      tv_sec: int64
      tv_nsec: int64
  proc utimensat(dirfd: cint; path: cstring; times: ptr Timespec; flags: cint): cint {.
    importc, cdecl, header: "<sys/stat.h>".}
  let AT_FDCWD {.importc: "AT_FDCWD", header: "<fcntl.h>".}: cint

proc restoreMtime(path: string; t: Time) =
  ## Puts `t` back exactly. `setLastModificationTime` keeps microseconds only, so a
  ## size-and-time cache would treat the rewrite as a different file.
  when defined(posix):
    var ts = [
      Timespec(tv_sec: t.toUnix, tv_nsec: t.nanosecond.int64),
      Timespec(tv_sec: t.toUnix, tv_nsec: t.nanosecond.int64)]
    if utimensat(AT_FDCWD, path, addr ts[0], 0) != 0:
      raiseOSError(osLastError(), path)
  else:
    setLastModificationTime(path, t)

proc waitFor(state: var AppState; job: JobId): JobInfo =
  doAssert waitUntil(state.jobs.info(job).get.state in {jsDone, jsFailed, jsCancelled}),
    "the preview job did not end"
  discard state.drainInbox()
  result = state.jobs.info(job).get

proc surveyRows(): string =
  result = "H00 SPS format version number     SPS 2.1;\n"
  var p = initSpsPoint(pkReceiver)
  (p.line, p.easting, p.northing, p.index) = (100.0, 400000.5, 6200000.5, 1)
  for point in 1..3:
    p.point = float64(point)
    p.index = if point == 2: 0 else: 1
    result.add encodeSps(p, sps21) & "\n"
  result.add "R short"

proc main*() =
  block geometry:
    let line = SpsPreviewLine(fields: @[
      SpsPreviewField(name: "easting", columns: Columns(first: 47, last: 55)),
      SpsPreviewField(name: "omitted"),
      SpsPreviewField(name: "northing", columns: Columns(first: 56, last: 65))
    ])
    let bands = columnBands(line, 8)
    doAssert bands.len == 2, "only assigned fields have bands"
    doAssert bands[0] == ColumnBand(field: 0, columns: line.fields[0].columns, x0: 368, x1: 440),
      "easting occupies every cell from 47 through 55"
    doAssert bands[1].field == 2 and bands[1].x0 == bands[0].x1, "adjacent bands share an edge"
    doAssert findField(bands, 47) == 0, "column 47 selects easting"
    doAssert findField(bands, 55) == 0, "the final easting column selects easting"
    doAssert findField(bands, 56) == 2, "column 56 selects northing"
    doAssert findField(bands, 46) == -1, "a gap has no field"
    doAssert bands.findFieldAt(368) == 0, "left band edge must be included"
    doAssert bands.findFieldAt(440) == 2, "right band edge must be excluded"
    doAssert bands.findFieldAt(367) == -1, "a gap has no band"
    doAssert bands.findFieldAt(-1) == -1, "no band before column one"
    for i in 0..13:
      doAssert EverforestDark.fieldColour(i) == EverforestDark.series[i mod 8].withAlpha(80),
        "wrong colour for field " & $i
    doAssert columnBands(SpsPreviewLine(kind: slHeader), 8).len == 0

  block ruler:
    let marks = rulerMarks(81, 8)
    doAssert marks.len == 81, "the ruler extends past column 80"
    doAssert marks[0] == RulerMark(x: 0, tens: ' ', ones: '1')
    doAssert marks[9] == RulerMark(x: 72, tens: '1', ones: '0')
    doAssert marks[46] == RulerMark(x: 368, tens: ' ', ones: '7')
    doAssert marks[79] == RulerMark(x: 632, tens: '8', ones: '0')
    doAssert marks[80] == RulerMark(x: 640, tens: ' ', ones: '1')
    doAssert rulerMarks(0, 8).len == 0

  let dir = createTempDir("viewseg-preview-", "")
  defer: removeDir(dir)
  let original = dir / "survey.r"
  let copy = dir / "kept.r"
  let rows = surveyRows()
  writeFile(original, rows)
  writeFile(copy, rows)
  var state = initAppState()

  block longHead:
    let path = dir / "long.dat"
    let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "land.p1"
    writeFile(path, repeat("H" & repeat(' ', 79) & "\n", 60) & readFile(sample))
    state.apply Command(kind: ckSurveyUnits, unitsOf: @[JoinFile(path: path)])
    doAssert state.settle(state.heads[0].done)
    let kind = state.heads[0].kind
    doAssert kind == fkUnknown, "units lookup read beyond the prefix"
    let job = state.requestSurveyPreview(path, kind)
    doAssert state.waitFor(job).state == jsDone
    doAssert state.latestSurveyPreview.get.lines[0].kind == slHeader, "preview retold unknown as P1"

    let other = state.requestSurveyPreview(original, fkSpsReceiver, summaryOnly = true)
    doAssert state.waitFor(other).state == jsDone
    doAssert state.previewSummary(other).data == 3
    doAssert state.previewSummary(other).unread == 1, "background unread count"
    doAssert state.latestSurveyPreviewJob == job and state.latestSurveyPreview.get.lines.len > 60,
      "summary replaced the selected preview"
    let untold = state.requestSurveyPreview(path, fkUnknown, summaryOnly = true)
    doAssert state.waitFor(untold).state == jsDone
    doAssert state.previewSummary(untold).revision != spsAuto, "untold row lost its reading"
    state.forgetSummary(other)
    doAssert state.previewSummary(other).revision == spsAuto, "unticked summary retained"

  block fullPrefix:
    let path = dir / "exact.dat"
    let sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "land.p1"
    let last = readFile(sample).splitLines[2]
    writeFile(path, "H" & repeat(' ', 4094 - last.len) & "\n" & last)
    doAssert getFileSize(path) == 4096
    var project = initAppState()
    defer: project.shutdown()
    project.rememberFilesIn(dir / "config")
    project.apply Command(kind: ckNewProject, projectPath: dir / "survey")
    doAssert project.settle(project.inProject and project.jobs.active.len == 0)
    project.apply Command(kind: ckJoin, joinFile: NoSession, joinFiles: @[JoinFile(path: path)])
    doAssert project.settle(project.joinReport.serial > 0 and not project.importing)
    doAssert "not an SPS or SEG P1 file" in project.joinReport.words.join(" "),
      "project treated a full prefix as whole: " & project.joinReport.words.join(" ")

  block previewCounts:
    let job = state.requestSurveyPreview(original, fkSpsReceiver)
    let info = state.waitFor(job)
    doAssert info.state == jsDone, info.error
    doAssert info.spec.lane == jlPeeks and info.spec.reads == @[original]
    let preview = state.latestSurveyPreview.get
    doAssert preview.headerLines == 1, "the preview proposes one header row"
    doAssert preview.dataLines == 3, "the preview sees three receiver rows"
    doAssert preview.warnedLines == 1, "one receiver reads with a field warning"
    doAssert preview.unreadLines == 1, "the preview sees the short receiver row"
    doAssert not preview.truncated and preview.lines.len == 5
    let east = preview.lines[1][pfEasting]
    doAssert east.columns == Columns(first: 47, last: 55) and east.value == 400000.5,
      "the preview shows the specification easting and its value"
    doAssert findField(columnBands(preview.lines[1], 8), 47) == ord(pfEasting)

  block verdictsAndKind:
    # The row supplies the kind, including when the preview sees only two headers.
    let job = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert state.waitFor(job).state == jsDone
    var verdicts: seq[SpsLineVerdict]
    for line in state.latestSurveyPreview.get.lines: verdicts.add line.verdict
    doAssert verdicts == @[lvNone, lvData, lvWarned, lvData, lvUnread],
      "the lines do not carry the reader's verdicts"
    let p1Text = readFile(currentSourcePath().parentDir.parentDir / "samples" / "land" / "land.p1")
    let p1 = dir / "land.dat"
    writeFile(p1, p1Text)
    let unusedMap = some(initSpsChoices(pointColumns = some(default(SpsPointColumns))))
    let p1Job = state.requestSurveyPreview(p1, fkP1, unusedMap)
    doAssert p1Job != NoJob and state.waitFor(p1Job).state == jsDone,
      "unused SPS ranges held back a SEG P1 preview"
    doAssert state.previewSummary(p1Job).revision == spsAuto, "P1 acquired a revision"
    let raw = state.latestSurveyPreview.get
    let rows = p1Text.splitLines
    doAssert raw.lines.len > 2 and not raw.truncated
    for i, line in raw.lines:
      doAssert line.number == i + 1 and line.text == rows[i], "a P1 line is not as in the file"
      doAssert line.kind == slOther and line.verdict == lvNone and line.fields.len == 0 and
        line.problem.len == 0, "a P1 line was given the SPS reading"
    doAssert raw.dataLines == 0 and raw.unreadLines == 0 and raw.headerLines == 0,
      "a P1 preview carries SPS counts"
    let second = p1Text.find('\n', p1Text.find('\n') + 1)
    let cut = state.requestSurveyPreview(p1, fkP1, maxBytes = p1Text.find('\n', second + 1) + 6)
    doAssert state.waitFor(cut).state == jsDone
    doAssert state.latestSurveyPreview.get.truncated and
      state.latestSurveyPreview.get.lines.len == 3, "a P1 line cut by the byte limit is shown"
    let few = state.requestSurveyPreview(p1, fkP1, maxLines = 2)
    doAssert state.waitFor(few).state == jsDone
    doAssert state.latestSurveyPreview.get.truncated and
      state.latestSurveyPreview.get.lines.len == 2, "the line limit does not hold for a P1"

  block editedRow:
    let stale = state.requestSurveyPreview(original, fkSpsReceiver, maxLines = 1)
    doAssert waitUntil(state.jobs.info(stale).get.state == jsDone)
    let edit = some(initSpsChoices(headerLines = 2, readAs = sraSources))
    state.apply Command(kind: ckSurveyDraft, draftFile: JoinFile(path: original, choices: edit))
    let current = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert state.latestSurveyPreviewOptions.headerLines == 2, "draft ignored"
    doAssert state.waitFor(current).state == jsDone
    privateAccess(AppState)
    var late = Msg(kind: mkSurveyPreview, job: stale, spsPreview: some(SpsPreview()))
    state.surveyPreview.store(late)
    doAssert state.latestSurveyPreview.get.lines.len == 5, "stale preview replaced edit"
    doAssert state.latestSurveyPreview.get.lines[2].recordType == 'S'
    let previous = state.previewSummary(current)
    let header = state.requestSurveyPreview(original, fkSpsReceiver,
      some(initSpsChoices(headerLines = 1, readAs = sraSources)))
    doAssert state.previewSummary(header) == previous, "Header rows blanked the summary"
    doAssert state.waitFor(header).state == jsDone
    let revised = state.previewSummary(header)
    let letters = state.requestSurveyPreview(original, fkSpsReceiver,
      some(initSpsChoices(headerLines = 1)))
    doAssert state.previewSummary(letters) == revised, "Read as blanked the summary"
    doAssert state.waitFor(letters).state == jsDone
    doAssert state.previewSummary(letters) != revised, "Read as kept the old summary"
    let override = state.requestSurveyPreview(original, fkSpsReceiver, some(SpsChoices()))
    doAssert state.latestSurveyPreview.isSome, "edit blanked lines"
    doAssert state.waitFor(override).state == jsDone
    doAssert state.latestSurveyPreview.get.lines[1].recordType == 'R'
    state.apply Command(kind: ckSurveyDraft, draftFile: JoinFile(path: original))

  block columnChoices:
    var cols = specPointColumns(sps21)
    cols[pfEasting] = cols[pfElevation]
    cols[pfElevation] = Columns()
    let choices = initSpsChoices(pointColumns = some(cols), headerLines = 1,
      readAs = sraReceivers)
    let job = state.requestSurveyPreview(original, fkSpsReceiver, some(choices))
    doAssert state.waitFor(job).state == jsDone
    doAssert settle(state, state.latestSurveyPreview.isSome)
    let edited = state.latestSurveyPreview.get
    let east = edited.lines[1][pfEasting]
    doAssert east.columns == cols[pfEasting] and east.problem.len > 0 and edited.dataLines == 0,
      "the picked easting columns show why the receiver row is unread"

    privateAccess(AppState)
    state.project.dir = dir
    state.project.doc.survey = @[SurveyEntry(kind: jkSps,
      original: ProjectPath(path: "survey.r", absolute: original), choices: choices)]
    let keptJob = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert state.waitFor(keptJob).state == jsDone
    doAssert settle(state, state.latestSurveyPreview.isSome)
    let loaded = state.requestSurveyPreview(original, fkSpsReceiver, summaryOnly = true)
    doAssert state.waitFor(loaded).state == jsDone
    doAssert state.previewSummary(loaded).changed == 2, "kept columns lost"
    doAssert state.latestSurveyPreview.get.lines[1][pfEasting].problem == east.problem,
      "the preview starts with the project's kept choices"
    state.apply Command(kind: ckSurveyDraft,
      draftFile: JoinFile(path: original, choices: some(SpsChoices())))
    let reset = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert state.waitFor(reset).state == jsDone and state.latestSurveyPreview.get.dataLines == 3,
      "draft reset lost to kept choices"
    state.apply Command(kind: ckSurveyDraft, draftFile: JoinFile(path: original))
    let otherJob = state.requestSurveyPreview(copy, fkSpsReceiver)
    doAssert state.latestSurveyPreview.isNone, "another file retained lines"
    doAssert state.waitFor(otherJob).state == jsDone
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert state.latestSurveyPreview.get.dataLines == 3,
      "a same-content file at another path has its own choices"

    let override = state.requestSurveyPreview(original, fkSpsReceiver, some(initSpsChoices()))
    doAssert state.waitFor(override).state == jsDone
    doAssert state.latestSurveyPreview.get.dataLines == 3, "explicit choices replace the kept map"

    let other = dir / "other.r"
    writeFile(other, rows)
    let newFile = state.requestSurveyPreview(other, fkSps)
    doAssert state.waitFor(newFile).state == jsDone
    doAssert state.latestSurveyPreview.get.dataLines == 3, "a new file uses the specification"
    state.project.dir = ""
    state.project.doc.survey = @[]

  block rewriteEdit:
    # Broken: an edit that kept the previous head showed the old easting after a
    # same-size rewrite whose modification time was put back.
    let path = dir / "rewritten.r"
    writeFile(path, rows)
    let first = state.requestSurveyPreview(path, fkSps)
    doAssert state.waitFor(first).state == jsDone
    doAssert state.latestSurveyPreview.get.lines[1][pfEasting].value == 400000.5
    let changedRows = rows.replace("400000.5", "500000.5")
    let before = getFileInfo(path)
    writeFile(path, changedRows)
    restoreMtime(path, before.lastWriteTime)
    let savedDir = getCurrentDir()
    setCurrentDir(path.parentDir)
    try:
      restoreMtime(path.extractFilename, before.lastWriteTime)
    finally:
      setCurrentDir(savedDir)
    let rewritten = getFileInfo(path)
    doAssert before.size == rewritten.size and before.lastWriteTime == rewritten.lastWriteTime,
      "the rewrite keeps the size and modification time the kept head would accept"
    var cols = specPointColumns(sps21)
    cols[pfWater] = Columns()
    let reading = initSpsChoices(pointColumns = some(cols))
    let edited = state.requestSurveyPreview(path, fkSps, some(reading))
    doAssert edited != first, "an edit submits the preview job again"
    doAssert state.waitFor(edited).state == jsDone
    doAssert state.latestSurveyPreview.get.lines[1][pfEasting].value == 500000.5,
      "an edit after a rewrite shows the new content"

    writeFile(path, changedRows & "\nR short")
    restoreMtime(path, before.lastWriteTime)
    let grown = state.requestSurveyPreview(path, fkSps, some(initSpsChoices(readAs = sraSources)))
    doAssert grown != edited, "an edit of Read as submits the preview job again"
    doAssert state.waitFor(grown).state == jsDone
    doAssert state.latestSurveyPreview.get.lines.len == 6,
      "an edit after a rewrite shows the new content"

  block invalidColumns:
    let path = dir / "invalid-columns.r"
    writeFile(path, rows)
    var cols = specPointColumns(sps21)
    cols[pfWater] = Columns()
    cols[pfEasting] = Columns(first: 46, last: 54)
    cols[pfNorthing] = Columns(first: 54, last: 65)
    let invalid = some(initSpsChoices(pointColumns = some(cols)))
    let first = state.requestSurveyPreview(path, fkSps)
    doAssert state.waitFor(first).state == jsDone
    let before = state.latestSurveyPreview.get
    let count = state.jobs.list.len
    let summary = state.requestSurveyPreview(copy, fkSps, invalid, summaryOnly = true)
    doAssert summary == NoJob and state.jobs.list.len == count, "rejected ranges queued a summary"
    doAssert state.latestSurveyPreviewJob == first and state.latestSurveyPreviewReceived,
      "a rejected summary changed the selection"
    proc keepsLines(state: AppState; before: SpsPreview): bool =
      let current = state.latestSurveyPreview
      current.isSome and current.get.lines.mapIt((it.text, it.columnBands(1))) ==
        before.lines.mapIt((it.text, it.columnBands(1)))
    let cleared = state.requestSurveyPreview(path, fkSps, invalid)
    doAssert state.jobs.list.len == count and cleared == first,
      "rejected ranges queued a preview job"
    const Sentence = "Easting (46-54) and Northing (54-65) overlap"
    doAssert state.latestSurveyPreviewProblem == Sentence, "the selected range problem was lost"
    doAssert state.keepsLines(before), "rejected ranges lost the lines or bands"
    doAssert not state.latestSurveyPreviewReceived, "rejected ranges enabled the old proposal"
    privateAccess(AppState)
    var late = Msg(kind: mkSurveyPreview, job: first, spsPreview: some(SpsPreview()))
    state.surveyPreview.store(late)
    doAssert state.keepsLines(before) and not state.latestSurveyPreviewReceived,
      "a late preview replaced the held reading"
    state.surveyPreview.finish(JobInfo(id: first, state: jsFailed, error: "old read"))
    doAssert state.keepsLines(before) and state.latestSurveyPreviewFailure == "",
      "a late failure replaced the held reading"
    doAssert state.previewSummary(first).data == before.dataLines and
        state.previewSummary(first).problem.len == 0, "late mail replaced the held summary"
    let corrected = state.requestSurveyPreview(path, fkSps)
    doAssert corrected != cleared, "correcting the columns submits a preview job"
    doAssert state.waitFor(corrected).state == jsDone
    doAssert state.latestSurveyPreview.get.dataLines == 3
    doAssert state.latestSurveyPreviewProblem.len == 0, "correcting the columns clears the problem"

  block forcedKind:
    let first = rows.find('\n') + 1
    let after = rows.find('\n', first)
    var point = rows[first..<after]
    point[0] = 'H'
    let path = dir / "forced.r"
    writeFile(path, "Survey title\n" & point)
    let opts = initSpsChoices(revision = sps21, headerLines = 1, readAs = sraReceivers)
    let job = state.requestSurveyPreview(path, fkSps, some(opts))
    doAssert state.waitFor(job).state == jsDone
    let preview = state.latestSurveyPreview.get
    doAssert preview.headerLines == 1 and preview.headerOthers == 1 and preview.dataLines == 1,
      "forced receiver rows take column 1 as data beneath the selected header"

  block bounded:
    let lf = rows.find('\n')
    let second = rows.find('\n', lf + 1)
    let clipped = state.requestSurveyPreview(original, fkSpsReceiver, maxBytes = second + 5)
    doAssert state.waitFor(clipped).state == jsDone
    let prefix = state.latestSurveyPreview.get
    doAssert prefix.truncated, "the byte limit leaves more file to preview"
    doAssert prefix.lines.len == 2 and prefix.dataLines == 1 and prefix.unreadLines == 0,
      "a receiver cut by the byte limit is left out"

    let choices = initSpsChoices(headerLines = 1, readAs = sraSources)
    let edited = state.requestSurveyPreview(original, fkSpsReceiver, some(choices),
        maxBytes = second + 5)
    doAssert edited != clipped, "an edit of Read as submits the preview job again"
    doAssert state.waitFor(edited).state == jsDone
    let clippedEdit = state.latestSurveyPreview.get
    doAssert clippedEdit.lines[1].recordType == 'S'
    doAssert clippedEdit.truncated, "a Read as edit with the same byte cap still reports more"

    let short = state.requestSurveyPreview(original, fkSpsReceiver, maxLines = 1)
    doAssert state.waitFor(short).state == jsDone
    doAssert state.latestSurveyPreview.get.truncated and state.latestSurveyPreview.get.dataLines == 0
    let longer = state.requestSurveyPreview(original, fkSpsReceiver, maxLines = 10)
    doAssert state.waitFor(longer).state == jsDone
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert state.latestSurveyPreview.get.dataLines == 3, "a longer preview reaches the data"

    let cards = dir / "fixed.r"
    let card = rows[lf + 1..<second].alignLeft(CardWidth)
    writeFile(cards, card & card)
    let fixed = state.requestSurveyPreview(cards, fkSps, maxBytes = CardWidth + 3)
    doAssert state.waitFor(fixed).state == jsDone
    doAssert state.latestSurveyPreview.get.lines.len == 1 and
        state.latestSurveyPreview.get.truncated,
      "a fixed card cut by the byte limit is left out"

    let ebcdic = dir / "ebcdic.r"
    writeFile(ebcdic, repeat('A', 60) & repeat('\x40', 100))
    let ebcdicJob = state.requestSurveyPreview(ebcdic, fkSps, maxBytes = CardWidth + 3)
    doAssert state.waitFor(ebcdicJob).state == jsDone
    doAssert state.latestSurveyPreview.get.layout == tlEbcdic80,
      "a clipped head keeps the layout detected before trimming"

    let blank = dir / "empty.r"
    writeFile(blank, "")
    let empty = state.requestSurveyPreview(blank, fkSps)
    doAssert state.waitFor(empty).state == jsDone and state.latestSurveyPreview.get.lines.len == 0,
      "an empty file gives an empty preview"

  block failures:
    let older = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert waitUntil(state.jobs.info(older).get.state == jsDone), "old preview is in the inbox"
    let current = state.requestSurveyPreview(dir, fkSps)
    doAssert waitUntil(state.jobs.info(current).get.state == jsFailed)
    let info = state.jobs.info(current).get
    doAssert state.jobs.remove(current) == jrRemoved
    discard state.drainInbox()
    doAssert state.latestSurveyPreview.isNone, "the old result cannot replace the new request"
    doAssert info.state == jsFailed and "regular file" in info.error,
      "a directory is refused before opening"
    doAssert "regular file" in state.latestSurveyPreviewFailure,
      "clearing finished jobs erased the preview failure"

    let stale = state.requestSurveyPreview(dir, fkSps)
    doAssert state.latestSurveyPreviewFailure == "", "a fresh request kept the old failure"
    doAssert waitUntil(state.jobs.info(stale).get.state == jsFailed)
    let fresh = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert state.waitFor(fresh).state == jsDone and state.latestSurveyPreview.isSome
    doAssert state.latestSurveyPreviewFailure == "", "a superseded job published its failure"

    var invalid = specPointColumns(sps21)
    invalid[pfEasting] = Columns()
    let invalidJob = state.requestSurveyPreview(copy, fkSpsReceiver,
      some(initSpsChoices(pointColumns = some(invalid))))
    doAssert invalidJob == NoJob and state.latestSurveyPreview.isNone and
        state.latestSurveyPreviewProblem == "Easting has no columns",
      "a new selection with invalid columns kept the previous file or queued a job"
    let corrected = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert corrected != invalidJob, "correcting columns submits a preview job"
    doAssert state.waitFor(corrected).state == jsDone
    doAssert state.latestSurveyPreview.get.dataLines == 3
    doAssert state.latestSurveyPreviewProblem.len == 0

  block workerCancellation:
    faultyfs.install()
    defer:
      faultyfs.release(original)
      setFsHook(nil)
      setIoHook(nil)
    fault(original, fkFail, {foOpen})
    let unavailable = state.requestSurveyPreview(original, fkSpsReceiver)
    let info = state.waitFor(unavailable)
    doAssert info.state == jsFailed and "Cannot open " in info.error,
      "a failed open is reported through the Jobs window"
    faultyfs.release(original)

    fault(original, fkHang, {foRead})
    let job = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert waitUntil(hung() == 1 or state.jobs.info(job).get.state == jsFailed) and hung() == 1,
      "the preview job reached the filesystem seam"
    doAssert state.jobs.cancel(job)
    faultyfs.release(original)
    doAssert state.waitFor(job).state == jsCancelled and state.latestSurveyPreview.isNone,
      "a cancelled read does not publish a preview"
    doAssert "cancelled" in state.latestSurveyPreviewFailure,
      "the cancelled preview still says it is reading"
    fault(original, fkHang, {foRead})
    let superseded = state.requestSurveyPreview(original, fkSpsReceiver)
    doAssert waitUntil(hung() == 1 or state.jobs.info(superseded).get.state == jsFailed) and
      hung() == 1, "the previous preview job reached the read"
    let newJob = state.requestSurveyPreview(copy, fkSpsReceiver)
    faultyfs.release(original)
    doAssert state.waitFor(superseded).state == jsCancelled, "a new selection cancels the old read"
    doAssert state.waitFor(newJob).state == jsDone and state.latestSurveyPreview.isSome
    doAssert uiCalls().len == 0, "preview I/O stays off the UI thread"

when isMainModule: main()
