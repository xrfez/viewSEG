## The latest survey file preview. Every request submits a peeks job, which reads the
## head again using the kind supplied by the row. It gives a SEG P1's lines as
## they are, any other file's as the SPS reader takes them. Its outcome stays available
## during a reread with edited choices for the same file.

import std/[options, os, streams, strutils]
from parseSEG/survey/cards import skipBom
from parseSEG/survey/sps import SpsOptions, SpsPreview, SpsPreviewLine, slOther, previewSps,
  openLayout, textRecords, TextLayout, CardWidth, tlLines, tlFixed80, tlEbcdic80

import ../[filekinds, filesystem, inbox, jobs]

const PreviewHeadBytes* = 256 * 1024 ## Default byte limit for a survey preview.

type
  SurveyPreviewState* = object ## The selected request's job and preview, owned by the main thread.
    path: string
    kind: FileKind
    job: JobId = NoJob
    received: bool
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

proc request*(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox; path: string;
    kind: FileKind; opts: SpsOptions; maxLines, maxBytes: Positive): JobId =
  ## Replace the current request with a peeks job that reads the head again.
  ## Use the supplied file kind and clear the previous read failure and column problem.
  ## Keep the last lines only while editing the same file and format.
  discard jobs.cancel(state.job)
  if state.path != path or state.kind != kind or state.options == opts:
    state.preview = none(SpsPreview)
  state.path = path
  state.kind = kind
  state.problem = ""
  state.failure = ""
  state.options = opts
  state.received = false
  state.job = jobs.submit(JobSpec(title: "Preview " & path.extractFilename,
    lane: jlPeeks, reads: @[path], cancellable: true),
    previewWork(path, kind, opts, maxLines, maxBytes, inbox.poster))
  result = state.job

proc store*(state: var SurveyPreviewState; m: var Msg) =
  ## Apply a read only if the window still wants that job.
  if m.job == state.job:
    state.received = true
    state.preview = move m.spsPreview
    state.problem = move m.spsProblem

proc finish*(state: var SurveyPreviewState; job: JobInfo) =
  ## Remember the current read's ending independently of the Jobs window.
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
  result = state.problem

func received*(state: SurveyPreviewState): bool {.inline.} =
  ## Whether the current request's reply has reached the preview.
  state.received

func optionsUsed*(state: SurveyPreviewState): lent SpsOptions {.inline.} =
  ## The reading choices supplied with the current request.
  result = state.options

func job*(state: SurveyPreviewState): JobId {.inline.} =
  ## The job of the current request, `NoJob` before the first.
  result = state.job
