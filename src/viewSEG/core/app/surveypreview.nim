## The selected survey preview and summaries of ticked rows. Each peeks job
## reads the head again using the kind supplied by the row. It gives a SEG P1's lines as
## they are, any other file's as the SPS reader takes them. Its outcome stays available
## during a reread with edited choices for the same file.

import std/[options, os, streams, strutils, tables]
from parseSEG/survey/cards import skipBom
from parseSEG/survey/sps import SpsOptions, SpsPreview, SpsPreviewLine, slOther, previewSps,
  openLayout, textRecords, TextLayout, CardWidth, tlLines, tlFixed80, tlEbcdic80,
  SpsRevision, spsAuto, SpsPointField, SpsRelationField, specPointColumns, specRelationColumns, `[]`

import ../[filekinds, filesystem, inbox, jobs]

const PreviewHeadBytes* = 256 * 1024 ## Default byte limit for a survey preview.

type
  PreviewSummary* = object
    ## A row's SPS reading without its lines. Revision is auto until read or for SEG P1.
    revision: SpsRevision
    revisionDeclared, fixed: bool
    data, unread, changed: int
    records: array[FileKind, int]
    problem: string

  RowRead = object
    options: SpsOptions
    summary: PreviewSummary

  SurveyPreviewState* = object
    ## The selected preview and the window's row readings, owned by the main thread.
    rows: Table[int, RowRead]
    path: string
    kind: FileKind
    job: JobId = NoJob
    received: bool
    heldProblem: string
    preview: Option[SpsPreview]
    problem: string
    failure: string
    options: SpsOptions

  HeadRead = object # what a preview job takes from a file's head
    preview: Option[SpsPreview]
    problem: string

func hasSpsReading*(kind: FileKind): bool {.inline.} =
  ## Whether a preview of a file of `kind` holds the SPS reader's lines (fields,
  ## verdicts, counts): every kind but SEG P1, whose lines are given as they are.
  kind != fkP1

proc rawLines(text: Stream; layout: TextLayout; maxLines: Positive): SpsPreview =
  # The first lines as they are in the file, with no SPS reading: no fields, no verdict.
  result = SpsPreview(layout: layout)
  for record in textRecords(text, layout):
    if result.lines.len == maxLines:
      result.truncated = true
      break
    result.lines.add SpsPreviewLine(number: record.index + 1, text: record.text, kind: slOther)

proc readHead(path: string; kind: FileKind; opts: SpsOptions; maxLines,
    maxBytes: Positive): HeadRead =
  let info = fs.getFileInfo(path)
  if info.kind notin {pcFile, pcLinkToFile} or info.isSpecial:
    raise newException(IOError, path & " is not a regular file")
  var file: File
  if not fs.open(file, path):
    raise newException(IOError, "Cannot open " & path)
  var head = newString(int(min(info.size, maxBytes.int64)))
  try:
    if head.len > 0:
      head.setLen(fs.readBuffer(file, path, addr head[0], head.len))
  finally:
    close(file)

  let more = head.len == maxBytes and info.size > maxBytes.int64
  result = HeadRead()
  let text = newStringStream(head)
  text.skipBom()
  let start = text.getPosition()
  let layout = text.openLayout()
  if more:
    # A partial last record is outside this preview, even when its fields would read.
    let last = case layout
      of tlLines: max(text.data.rfind('\n'), text.data.rfind('\r')) + 1
      of tlFixed80, tlEbcdic80: text.data.len - (text.data.len - start) mod CardWidth
    text.data.setLen(max(start, last))
  if not kind.hasSpsReading:
    var preview = rawLines(text, layout, maxLines)
    preview.truncated = preview.truncated or more
    result.preview = some(preview)
  else:
    var options = opts
    if more:
      options.layout = layout
      options.forceLayout = true
    text.setPosition(0)
    try:
      var preview = previewSps(text, options, maxLines)
      preview.truncated = preview.truncated or more
      result.preview = some(preview)
    except ValueError as e:
      result.problem = e.msg

proc previewWork(path: string; kind: FileKind; opts: SpsOptions; maxLines, maxBytes: Positive;
    to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    let read = readHead(path, kind, opts, maxLines, maxBytes)
    ctx.checkCancelled()
    to.post Msg(kind: mkSurveyPreview, job: ctx.id,
      spsPreview: read.preview, spsProblem: read.problem)

func summarize*(p: SpsPreview; opts: SpsOptions): PreviewSummary =
  ## Count record types as read, and fields differing from the preview revision's ranges.
  result = PreviewSummary(revision: p.revision, revisionDeclared: p.revisionDeclared,
    fixed: opts.revision != spsAuto, data: p.dataLines, unread: p.unreadLines)
  let points = specPointColumns(p.revision)
  let relations = specRelationColumns(p.revision)
  let chosenPoints = opts.pointColumns.get(points)
  let chosenRelations = opts.relationColumns.get(relations)
  for field in SpsPointField:
    inc result.changed, ord(chosenPoints[field] != points[field])
  for field in SpsRelationField:
    inc result.changed, ord(chosenRelations[field] != relations[field])
  for line in p.lines:
    case line.recordType
    of 'R': inc result.records[fkSpsReceiver]
    of 'S': inc result.records[fkSpsSource]
    of 'X': inc result.records[fkSpsRelation]
    of 'O': inc result.records[fkSpsReceiverRelation]
    else: discard

func summary*(state: SurveyPreviewState; job: JobId): PreviewSummary {.inline.} =
  ## The latest reading, retained during edits and cleared on removal.
  let reading = state.rows.getOrDefault(int(job))
  result = reading.summary

proc forget*(state: var SurveyPreviewState; jobs: Jobs; job: JobId) =
  ## Retire a row's reading and ignore any late answer.
  state.rows.del(int(job))
  discard jobs.cancel(job)

proc request*(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox; path: string;
    kind: FileKind; opts: SpsOptions; problem: string; maxLines, maxBytes: Positive;
    summaryOnly = false): JobId =
  ## Submit a peeks job, or hold back unreadable SPS choices with a validation `problem`.
  ## A held summary returns `NoJob`. A held selection keeps the same file's last
  ## lines and job ID, or resets to `NoJob` for a different file or format.
  let sameSelection = state.path == path and state.kind == kind
  if problem.len > 0:
    result = NoJob
    if not summaryOnly:
      if not sameSelection:
        state.preview = none(SpsPreview)
        state.forget(jobs, state.job)
        state.job = NoJob
      state.path = path
      state.kind = kind
      state.options = opts
      state.heldProblem = problem
      state.failure = ""
      state.received = false
      result = state.job
  else:
    let title = (if summaryOnly: "Summarize " else: "Preview ") & path.extractFilename
    result = jobs.submit(JobSpec(title: title,
      lane: jlPeeks, reads: @[path], cancellable: true),
      previewWork(path, kind, opts, maxLines, maxBytes, inbox.poster))
    state.rows[int(result)] = RowRead(options: opts)
    if not summaryOnly:
      if not sameSelection or state.options == opts:
        state.preview = none(SpsPreview)
      else:
        state.rows[int(result)].summary = state.summary(state.job)
      state.forget(jobs, state.job)
      state.path = path
      state.kind = kind
      state.heldProblem = ""
      state.problem = ""
      state.failure = ""
      state.options = opts
      state.received = false
      state.job = result

proc store*(state: var SurveyPreviewState; m: var Msg) =
  ## Apply the selected job's read and update the summary of any row still tracked.
  if m.job != state.job or state.heldProblem.len == 0:
    state.rows.withValue(int(m.job), row):
      if m.spsPreview.isSome:
        row.summary = summarize(m.spsPreview.get, row.options)
      row.summary.problem = m.spsProblem
    if m.job == state.job:
      state.received = true
      state.preview = move m.spsPreview
      state.problem = move m.spsProblem

proc finish*(state: var SurveyPreviewState; job: JobInfo) =
  ## Remember a failed or cancelled read independently of the Jobs window.
  if job.id != state.job or state.heldProblem.len == 0:
    state.rows.withValue(int(job.id), row):
      case job.state
      of jsFailed: row.summary.problem = job.error
      of jsCancelled: row.summary.problem = "Reading the first lines was cancelled."
      else: discard
    if job.id == state.job:
      case job.state
      of jsFailed:
        state.preview = none(SpsPreview)
        state.failure = job.error
      of jsCancelled:
        state.preview = none(SpsPreview)
        state.failure = "Reading the first lines was cancelled."
      else: discard

func failure*(state: SurveyPreviewState): lent string {.inline.} =
  ## The current request's file read error or cancellation, or an empty string.
  result = state.failure

func preview*(state: SurveyPreviewState): lent Option[SpsPreview] {.inline.} =
  ## The last lines, retained while an edit is being read. A SEG P1's as they are
  ## in the file, of kind `slOther` with no fields and no verdict; any other file's as
  ## the SPS reader takes them.
  result = state.preview

func problem*(state: SurveyPreviewState): lent string {.inline.} =
  ## The current request's column validation error, or an empty string.
  if state.heldProblem.len > 0: result = state.heldProblem
  else: result = state.problem

func received*(state: SurveyPreviewState): bool {.inline.} =
  ## Whether the current request's reply has reached the preview.
  state.received

func optionsUsed*(state: SurveyPreviewState): lent SpsOptions {.inline.} =
  ## The requested choices, including a range held back from the reader.
  result = state.options

func job*(state: SurveyPreviewState): JobId {.inline.} =
  ## The selected job, or `NoJob` before a job has been accepted for the selection.
  result = state.job

func revision*(s: PreviewSummary): SpsRevision {.inline.} =
  ## The revision used, or `spsAuto` without an SPS reading.
  s.revision

func revisionDeclared*(s: PreviewSummary): bool {.inline.} =
  ## Whether H00 supplied the revision.
  s.revisionDeclared

func fixed*(s: PreviewSummary): bool {.inline.} =
  ## Whether the reading specified a revision.
  s.fixed

func data*(s: PreviewSummary): int {.inline.} =
  ## Preview lines read as data, including those with warnings.
  s.data

func unread*(s: PreviewSummary): int {.inline.} =
  ## Preview lines the reader marked unread.
  s.unread

func changed*(s: PreviewSummary): int {.inline.} =
  ## Fields whose ranges differ from this revision's specification.
  s.changed

func records*(s: PreviewSummary; kind: FileKind): int {.inline.} =
  ## Preview records read as this SPS kind, including unread records of that kind.
  s.records[kind]

func problem*(s: PreviewSummary): lent string {.inline.} =
  ## Column or file error, cancellation message, or empty.
  s.problem
