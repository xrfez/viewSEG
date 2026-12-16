## The latest SPS file preview. The UI submits a read and keeps the result
## it receives through the inbox, with the head text the job read. A new request for
## the same file and byte limit parses that kept text again in memory (no file read, no
## job): the cost is bounded by the line limit. Only a new file, another byte limit or a
## request that says the file changed (`reread`) reads the file, on the peeks lane.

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
    path: string   ## the file the job (and the kept head) belongs to
    maxBytes: int  ## the byte limit the job read with
    head: string   ## the head text the job read, trimmed to whole records
    more: bool     ## the file goes on past `head`
    headKept: bool ## `head` came from the job of this request

proc readPreview(path: string; opts: SpsOptions; maxLines, maxBytes: Positive;
    kept: var string; more: var bool): SpsPreview =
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
  more = moreBytes
  kept = move text.data

proc previewWork(path: string; opts: SpsOptions; maxLines, maxBytes: Positive;
    to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    var head = ""
    var more = false
    let preview = readPreview(path, opts, maxLines, maxBytes, head, more)
    ctx.checkCancelled()
    to.post Msg(kind: mkSurveyPreview, job: ctx.id, spsPreview: preview, spsHead: move head,
      spsMore: more)

proc reparse(state: var SurveyPreviewState; opts: SpsOptions; maxLines: Positive): bool =
  ## Replace the preview with `opts` read from the kept head: no file read. False, with
  ## the preview kept, when the choices do not parse (a job then reports why).
  var options = opts
  if state.more:
    options.layout = state.preview.get.layout
    options.forceLayout = true
  try:
    var preview = previewSps(state.head, options, maxLines)
    preview.truncated = preview.truncated or state.more
    state.preview = some(preview)
    result = true
  except CatchableError:
    result = false

proc request*(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox; path: string;
    opts: SpsOptions; maxLines, maxBytes: Positive; reread = false): JobId =
  ## Replace the current request. With the head of `path` kept for the same byte limit,
  ## parse that text again, in memory, and return the job that read it; otherwise (a new
  ## file, another limit, `reread` for a file changed on disk, or a read not yet
  ## arrived or failed) submit a read. The job reports read or column-map errors in
  ## Jobs and posts a preview only on success.
  if state.headKept and not reread and state.path == path and state.maxBytes == maxBytes and
      state.reparse(opts, maxLines):
    discard
  else:
    discard jobs.cancel(state.job)
    state.preview = none(SpsPreview)
    state.headKept = false
    state.head = ""
    state.path = path
    state.maxBytes = maxBytes
    state.job = jobs.submit(JobSpec(title: "Preview " & path.extractFilename,
      lane: jlPeeks, reads: @[path], cancellable: true),
      previewWork(path, opts, maxLines, maxBytes, inbox.poster))
  result = state.job

proc store*(state: var SurveyPreviewState; m: var Msg) =
  ## Keep the result and its head text only if the window still wants this request.
  if m.job == state.job:
    state.preview = some(move m.spsPreview)
    state.head = move m.spsHead
    state.more = m.spsMore
    state.headKept = true

func preview*(state: SurveyPreviewState): lent Option[SpsPreview] {.inline.} =
  ## The current request's result, absent while pending or when the job failed.
  state.preview
