## The latest SPS file preview. Every request submits a peeks job, which reads the
## head again. Its outcome stays available until another request.

import std/[options, os, streams, strutils]
from parseSEG/survey/cards import skipBom
from parseSEG/survey/sps import SpsOptions, SpsPreview, previewSps, openLayout,
  CardWidth, tlLines, tlFixed80, tlEbcdic80

import ../[filesystem, inbox, jobs]

const PreviewHeadBytes* = 256 * 1024 ## Default byte limit for the head of an SPS file.

type
  SurveyPreviewState* = object ## The selected request's job and preview, owned by the main thread.
    job: JobId = NoJob
    preview: Option[SpsPreview]
    problem: string
    failure: string
    options: SpsOptions

proc readPreview(path: string; opts: SpsOptions; maxLines, maxBytes: Positive;
    problem: var string): Option[SpsPreview] =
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
  let text = newStringStream(head)
  var options = opts
  if more:
    text.skipBom()
    let start = text.getPosition()
    options.layout = text.openLayout()
    options.forceLayout = true
    # A partial last record is outside this preview, even when its fields would read.
    let last = case options.layout
      of tlLines: max(text.data.rfind('\n'), text.data.rfind('\r')) + 1
      of tlFixed80, tlEbcdic80: text.data.len - (text.data.len - start) mod CardWidth
    text.data.setLen(max(start, last))
    text.setPosition(0)
  try:
    var preview = previewSps(text, options, maxLines)
    preview.truncated = preview.truncated or more
    problem = ""
    result = some(preview)
  except ValueError as e:
    problem = e.msg
    result = none(SpsPreview)

proc previewWork(path: string; opts: SpsOptions; maxLines, maxBytes: Positive;
    to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    var problem = ""
    let preview = readPreview(path, opts, maxLines, maxBytes, problem)
    ctx.checkCancelled()
    to.post Msg(kind: mkSurveyPreview, job: ctx.id, spsPreview: preview,
      spsProblem: problem)

proc request*(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox; path: string;
    opts: SpsOptions; maxLines, maxBytes: Positive): JobId =
  ## Replace the current request with a peeks job that reads the head again.
  ## Clears the previous read failure and column problem.
  discard jobs.cancel(state.job)
  state.preview = none(SpsPreview)
  state.problem = ""
  state.failure = ""
  state.options = opts
  state.job = jobs.submit(JobSpec(title: "Preview " & path.extractFilename,
    lane: jlPeeks, reads: @[path], cancellable: true),
    previewWork(path, opts, maxLines, maxBytes, inbox.poster))
  result = state.job

proc store*(state: var SurveyPreviewState; m: var Msg) =
  ## Apply a read only if the window still wants that job.
  if m.job == state.job:
    state.preview = move m.spsPreview
    state.problem = move m.spsProblem

proc finish*(state: var SurveyPreviewState; job: JobInfo) =
  ## Remember the current read's ending independently of the Jobs window.
  if job.id == state.job:
    case job.state
    of jsFailed: state.failure = job.error
    of jsCancelled: state.failure = "Reading the first lines was cancelled."
    else: discard

func failure*(state: SurveyPreviewState): lent string {.inline.} =
  ## The current request's file read error or cancellation, or an empty string.
  result = state.failure

func preview*(state: SurveyPreviewState): lent Option[SpsPreview] {.inline.} =
  ## Parsed lines from the current request, when available.
  result = state.preview

func problem*(state: SurveyPreviewState): lent string {.inline.} =
  ## The current request's column validation error, or an empty string.
  result = state.problem

func optionsUsed*(state: SurveyPreviewState): lent SpsOptions {.inline.} =
  ## The reading choices supplied with the current request.
  result = state.options

func job*(state: SurveyPreviewState): JobId {.inline.} =
  ## The job of the current request, `NoJob` before the first.
  result = state.job
