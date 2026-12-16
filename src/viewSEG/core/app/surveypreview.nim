## The latest SPS file preview. The UI submits a read and keeps the result
## it receives through the inbox. All file I/O and parsing run on the peeks lane.

import std/[options, os, streams, strutils]
from parseSEG/survey/cards import skipBom
from parseSEG/survey/sps import SpsOptions, SpsPreview, previewSps, openLayout, CardWidth,
  tlLines, tlFixed80, tlEbcdic80

import ../[filesystem, inbox, jobs]

const PreviewHeadBytes* = 256 * 1024 ## Default byte limit for the head of an SPS file.

type
  SurveyPreviewState* = object
    ## The selected request's job and its preview, owned by the main thread.
    job: JobId = NoJob
    preview: Option[SpsPreview]

proc readPreview(path: string; opts: SpsOptions; maxLines, maxBytes: Positive): SpsPreview =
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

  let moreBytes = head.len == maxBytes and info.size > maxBytes.int64
  let text = newStringStream(head)
  var options = opts
  if moreBytes:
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
  result = previewSps(text, options, maxLines)
  result.truncated = result.truncated or moreBytes

proc previewWork(path: string; opts: SpsOptions; maxLines, maxBytes: Positive;
    to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    let preview = readPreview(path, opts, maxLines, maxBytes)
    ctx.checkCancelled()
    to.post Msg(kind: mkSurveyPreview, job: ctx.id, spsPreview: preview)

proc request*(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox; path: string;
    opts: SpsOptions; maxLines, maxBytes: Positive): JobId =
  ## Replace the current request. The job reports read or column-map errors in
  ## Jobs and posts a preview only on success.
  discard jobs.cancel(state.job)
  state.preview = none(SpsPreview)
  state.job = jobs.submit(JobSpec(title: "Preview " & path.extractFilename,
    lane: jlPeeks, reads: @[path], cancellable: true),
    previewWork(path, opts, maxLines, maxBytes, inbox.poster))
  result = state.job

proc store*(state: var SurveyPreviewState; job: JobId; preview: sink SpsPreview) =
  ## Keep the result only if the window still wants this request.
  if job == state.job:
    state.preview = some(preview)

func preview*(state: SurveyPreviewState): lent Option[SpsPreview] {.inline.} =
  ## The current request's result, absent while pending or when the job failed.
  state.preview
