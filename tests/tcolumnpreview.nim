## SPS preview jobs and their fixed-width ruler and field bands.
## Seen to fail with empty bands, ruler or job result. Individual guard removals
## covered assigned columns, hit ranges, ruler tens, explicit and kept choices,
## regular files, open failure, empty buffers, the byte limit and record trimming,
## stale mail, cancelled work and replacement of a running request, and the kept head:
## reads counted when the columns change, the limit differs, the file differs, the head
## has not arrived, or the file changed on disk.
## The old cache reused a changed head and resubmitted reads for invalid columns.
## Dropping the byte-limit flag on a cached parse hid the rest of a clipped file.
## Without the request serial check, metadata for the old file replaced the new preview.
## Without the pending-path check, the watch tried to stat an empty path.
import std/[assertions, importutils, options, os, strutils, tempfiles, times]
import parseSEG/survey/sps
import viewSEG/core/[inbox, jobs, join, project, state]
import viewSEG/core/app/surveyrequest
from viewSEG/core/watch import watchOpen
import viewSEG/view/columnbands
import utils/[faultyfs, waiting]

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

  block previewCounts:
    let job = state.requestSurveyPreview(original)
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

  block columnChoices:
    var cols = specPointColumns(sps21)
    cols[pfEasting] = cols[pfElevation]
    cols[pfElevation] = Columns()
    let choices = initSpsChoices(pointColumns = some(cols), headerLines = 1,
      readAs = sraReceivers)
    let job = state.requestSurveyPreview(original, some(choices))
    doAssert state.waitFor(job).state == jsDone
    doAssert settle(state, state.latestSurveyPreview.isSome)
    let edited = state.latestSurveyPreview.get
    let east = edited.lines[1][pfEasting]
    doAssert east.columns == cols[pfEasting] and east.problem.len > 0 and edited.dataLines == 0,
      "the picked easting columns show why the receiver row is unread"

    privateAccess(AppState)
    state.project.dir = dir
    state.project.doc.survey = @[SurveyCopy(kind: jkSps, copy: "kept.r",
      original: ProjectPath(path: "survey.r", absolute: original), choices: choices)]
    for path in [original, copy]:
      let job = state.requestSurveyPreview(path)
      doAssert state.waitFor(job).state == jsDone
      doAssert settle(state, state.latestSurveyPreview.isSome)
      doAssert state.latestSurveyPreview.get.lines[1][pfEasting].problem == east.problem,
        "the preview starts with the project's kept choices"

    let override = state.requestSurveyPreview(original, some(initSpsChoices()))
    doAssert state.waitFor(override).state == jsDone
    doAssert state.latestSurveyPreview.get.dataLines == 3, "explicit choices replace the kept map"

    let other = dir / "other.r"
    writeFile(other, rows)
    let newFile = state.requestSurveyPreview(other)
    doAssert state.waitFor(newFile).state == jsDone
    doAssert state.latestSurveyPreview.get.dataLines == 3, "a new file uses the specification"
    state.project.dir = ""
    state.project.doc.survey = @[]

  block keptHead:
    # Broken: `request` without the kept-head branch reads the file again on each edit.
    faultyfs.install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    let path = dir / "kept-head.r"
    writeFile(path, rows)
    resetCounts()
    let first = state.requestSurveyPreview(path)
    doAssert state.waitFor(first).state == jsDone
    doAssert calls(foOpen, path) == 1, "the first preview reads the file once"
    var cols = specPointColumns(sps21)
    let before = state.latestSurveyPreview.get.lines[1][pfEasting]
    cols[pfEasting] = cols[pfElevation]
    cols[pfElevation] = Columns()
    let edit = initSpsChoices(pointColumns = some(cols), headerLines = 1, readAs = sraReceivers)
    let second = state.requestSurveyPreview(path, some(edit))
    doAssert state.jobs.info(second).get.state == jsDone
    doAssert settle(state, state.latestSurveyPreview.isSome)
    let after = state.latestSurveyPreview.get.lines[1][pfEasting]
    doAssert calls(foOpen, path) == 1 and calls(foRead, path) == 1,
      "a change of the columns reads no file again"
    let statThread = caller(foStat, path)
    doAssert after.columns == cols[pfEasting] and after.columns != before.columns,
      "the easting follows the new columns"
    doAssert second == first, "no job was submitted"
    let before3 = calls(foOpen, path)
    let kept = state.requestSurveyPreview(path, maxLines = 2)
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert state.latestSurveyPreview.get.truncated and calls(foOpen, path) == before3,
      "a shorter preview is parsed from the kept head"
    doAssert caller(foStat, path) == statThread, "metadata checks reuse the folder watch"
    let changed = state.requestSurveyPreview(path, reread = true)
    doAssert state.waitFor(changed).state == jsDone and calls(foOpen, path) == before3 + 1,
      "a file changed on disk is read again"
    let opens = calls(foOpen, path)
    let wider = state.requestSurveyPreview(path, maxBytes = 300_000)
    doAssert state.waitFor(wider).state == jsDone and calls(foOpen, path) == opens + 1,
      "another byte limit reads the file again"
    let sibling = dir / "kept-sibling.r"
    writeFile(sibling, "Title\n" & rows)
    let named = state.requestSurveyPreview(sibling)
    doAssert state.waitFor(named).state == jsDone and calls(foOpen, sibling) == 1,
      "another file is read"
    doAssert state.latestSurveyPreview.get.lines.len == 6, "and its own text is shown"
    let pending = state.requestSurveyPreview(path)
    let edited = state.requestSurveyPreview(path, some(edit))
    doAssert edited != pending, "a request whose head has not arrived submits its own job"
    doAssert state.waitFor(edited).state == jsDone
    doAssert state.latestSurveyPreview.get.lines[1][pfEasting].columns == cols[pfEasting]
    doAssert uiCalls().len == 0

  block changedHead:
    faultyfs.install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    let path = dir / "changed-head.r"
    writeFile(path, rows)
    let first = state.requestSurveyPreview(path)
    doAssert state.waitFor(first).state == jsDone
    let changedRows = rows.replace("400000.5", "500000.5")
    let before = getFileInfo(path)
    writeFile(path, changedRows)
    setLastModificationTime(path, before.lastWriteTime + initDuration(seconds = 10))
    let rewritten = getFileInfo(path)
    doAssert before.size == rewritten.size and before.lastWriteTime != rewritten.lastWriteTime
    discard state.requestSurveyPreview(path)
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert state.latestSurveyPreview.get.lines[1][pfEasting].value == 500000.5,
      "a same-size rewrite refreshes the easting"
    let changed = state.jobs.list[^1].id
    doAssert changed != first and calls(foOpen, path) == 2

    writeFile(path, changedRows & "\nR short")
    setLastModificationTime(path, rewritten.lastWriteTime)
    let grown = getFileInfo(path)
    doAssert grown.size > rewritten.size and grown.lastWriteTime == rewritten.lastWriteTime
    discard state.requestSurveyPreview(path)
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert state.latestSurveyPreview.get.lines.len == 6,
      "growth with the same mtime refreshes the line count"
    let longer = state.jobs.list[^1].id
    doAssert longer != changed and calls(foOpen, path) == 3

    removeFile(path)
    discard state.requestSurveyPreview(path)
    doAssert settle(state, state.jobs.list[^1].id != longer and
        state.jobs.list[^1].state == jsFailed) and state.latestSurveyPreview.isNone,
      "a missing file invalidates the kept preview and reports the failed read"
    doAssert uiCalls().len == 0, "size and modification time are checked off the UI thread"

  block staleCheck:
    privateAccess(AppState)
    faultyfs.install()
    let path = dir / "stale-check.r"
    defer:
      faultyfs.release(path)
      setFsHook(nil)
      setIoHook(nil)
    writeFile(path, "Title\n" & rows)
    let first = state.requestSurveyPreview(path)
    doAssert state.waitFor(first).state == jsDone
    fault(path, fkHang, {foStat})
    discard state.requestSurveyPreview(path)
    doAssert waitUntil(hung() == 1), "the old metadata check is on the watch thread"
    let selected = state.requestSurveyPreview(original)
    doAssert state.waitFor(selected).state == jsDone
    faultyfs.release(path)

    var mail: seq[Msg] = @[]
    doAssert waitUntil(state.inbox.hasMail), "the old metadata check reports back"
    state.inbox.drainInto(mail)
    doAssert mail.len == 1 and mail[0].kind == mkSurveyPreviewStat
    state.inbox.poster.post move mail[0]
    discard state.drainInbox()
    doAssert state.latestSurveyPreview.get.lines.len == 5 and state.jobs.list[^1].id == selected,
      "the old metadata check cannot replace the new selection"

  block invalidColumns:
    faultyfs.install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    let path = dir / "invalid-columns.r"
    writeFile(path, rows)
    var cols = specPointColumns(sps21)
    cols[pfEasting] = Columns()
    let invalid = some(initSpsChoices(pointColumns = some(cols)))
    let first = state.requestSurveyPreview(path)
    doAssert state.waitFor(first).state == jsDone
    let jobsBefore = state.jobs.list.len
    let cleared = state.requestSurveyPreview(path, invalid)
    doAssert settle(state, state.latestSurveyPreviewProblem.len > 0)
    doAssert cleared == first and state.jobs.list.len == jobsBefore,
      "clearing required columns submits no job"
    doAssert "easting" in state.latestSurveyPreviewProblem and state.latestSurveyPreview.isNone,
      "the cached parse reports the missing easting columns"
    let corrected = state.requestSurveyPreview(path)
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert corrected == first and state.jobs.list.len == jobsBefore,
      "correcting required columns submits no job"
    doAssert calls(foOpen, path) == 1 and calls(foRead, path) == 1,
      "clearing and correcting required columns reuse the same read"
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
    let job = state.requestSurveyPreview(path, some(opts))
    doAssert state.waitFor(job).state == jsDone
    let preview = state.latestSurveyPreview.get
    doAssert preview.headerLines == 1 and preview.headerOthers == 1 and preview.dataLines == 1,
      "forced receiver rows take column 1 as data beneath the selected header"

  block bounded:
    let lf = rows.find('\n')
    let second = rows.find('\n', lf + 1)
    let clipped = state.requestSurveyPreview(original, maxBytes = second + 5)
    doAssert state.waitFor(clipped).state == jsDone
    let prefix = state.latestSurveyPreview.get
    doAssert prefix.truncated, "the byte limit leaves more file to preview"
    doAssert prefix.lines.len == 2 and prefix.dataLines == 1 and prefix.unreadLines == 0,
      "a receiver cut by the byte limit is left out"

    let choices = initSpsChoices(headerLines = 1, readAs = sraSources)
    let jobsBefore = state.jobs.list.len
    let edited = state.requestSurveyPreview(original, some(choices), maxBytes = second + 5)
    doAssert settle(state, state.latestSurveyPreview.isSome)
    let clippedEdit = state.latestSurveyPreview.get
    doAssert edited == clipped and clippedEdit.lines[1].recordType == 'S'
    doAssert state.jobs.list.len == jobsBefore, "a clipped Read as edit submits no job"
    doAssert clippedEdit.truncated, "a Read as edit with the same byte cap still reports more"

    let short = state.requestSurveyPreview(original, maxLines = 1)
    doAssert state.waitFor(short).state == jsDone
    doAssert state.latestSurveyPreview.get.truncated and state.latestSurveyPreview.get.dataLines == 0
    let longer = state.requestSurveyPreview(original, maxLines = 10)
    doAssert state.waitFor(longer).state == jsDone
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert state.latestSurveyPreview.get.dataLines == 3, "a longer preview reaches the data"

    let cards = dir / "fixed.r"
    let card = rows[lf + 1..<second].alignLeft(CardWidth)
    writeFile(cards, card & card)
    let fixed = state.requestSurveyPreview(cards, maxBytes = CardWidth + 3)
    doAssert state.waitFor(fixed).state == jsDone
    doAssert state.latestSurveyPreview.get.lines.len == 1 and
        state.latestSurveyPreview.get.truncated,
      "a fixed card cut by the byte limit is left out"

    let ebcdic = dir / "ebcdic.r"
    writeFile(ebcdic, repeat('A', 60) & repeat('\x40', 100))
    let ebcdicJob = state.requestSurveyPreview(ebcdic, maxBytes = CardWidth + 3)
    doAssert state.waitFor(ebcdicJob).state == jsDone
    doAssert state.latestSurveyPreview.get.layout == tlEbcdic80,
      "a clipped head keeps the layout detected before trimming"

    let blank = dir / "empty.r"
    writeFile(blank, "")
    let empty = state.requestSurveyPreview(blank)
    doAssert state.waitFor(empty).state == jsDone and state.latestSurveyPreview.get.lines.len == 0,
      "an empty file gives an empty preview"

  block failures:
    let older = state.requestSurveyPreview(original)
    doAssert waitUntil(state.jobs.info(older).get.state == jsDone), "old preview is in the inbox"
    let current = state.requestSurveyPreview(dir)
    let info = state.waitFor(current)
    doAssert state.latestSurveyPreview.isNone, "the old result cannot replace the new request"
    doAssert info.state == jsFailed and "regular file" in info.error,
      "a directory is refused before opening"

    var invalid = specPointColumns(sps21)
    invalid[pfEasting] = Columns()
    let invalidJob = state.requestSurveyPreview(original,
      some(initSpsChoices(pointColumns = some(invalid))))
    doAssert state.waitFor(invalidJob).state == jsDone and
        "easting" in state.latestSurveyPreviewProblem and
        state.latestSurveyPreview.isNone,
      "a first read with invalid columns reports the field problem"
    doAssert state.requestSurveyPreview(original) == invalidJob,
      "a first read with invalid columns keeps the head for correction"
    doAssert settle(state, state.latestSurveyPreview.isSome)
    doAssert state.latestSurveyPreview.get.dataLines == 3

  block workerCancellation:
    faultyfs.install()
    defer:
      faultyfs.release(original)
      setFsHook(nil)
      setIoHook(nil)
    fault(original, fkFail, {foOpen})
    let unavailable = state.requestSurveyPreview(original, reread = true)
    let info = state.waitFor(unavailable)
    doAssert info.state == jsFailed and "Cannot open " in info.error,
      "a failed open is reported through the Jobs window"
    faultyfs.release(original)

    fault(original, fkHang, {foRead})
    let job = state.requestSurveyPreview(original)
    doAssert waitUntil(hung() == 1 or state.jobs.info(job).get.state == jsFailed) and hung() == 1,
      "the preview job reached the filesystem seam"
    doAssert state.jobs.cancel(job)
    faultyfs.release(original)
    doAssert state.waitFor(job).state == jsCancelled and state.latestSurveyPreview.isNone,
      "a cancelled read does not publish a preview"
    fault(original, fkHang, {foRead})
    let superseded = state.requestSurveyPreview(original)
    doAssert waitUntil(hung() == 1 or state.jobs.info(superseded).get.state == jsFailed) and
      hung() == 1, "the previous preview job reached the read"
    let newJob = state.requestSurveyPreview(copy)
    faultyfs.release(original)
    doAssert state.waitFor(superseded).state == jsCancelled, "a new selection cancels the old read"
    doAssert state.waitFor(newJob).state == jsDone and state.latestSurveyPreview.isSome
    doAssert uiCalls().len == 0, "preview I/O stays off the UI thread"

  block watchWithoutPreviewRequest:
    privateAccess(AppState)
    faultyfs.install()
    defer:
      setFsHook(nil)
      setIoHook(nil)
    resetCounts()
    state.watch.watchOpen(@[original])
    doAssert waitUntil(calls(foStat, original) > 0), "the open-file watch looked at the file"
    doAssert calls(foStat) == calls(foStat, dir), "the watch skips empty preview requests"

when isMainModule: main()
