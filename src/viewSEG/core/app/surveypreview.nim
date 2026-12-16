## The latest SPS file preview. A peeks job reads the head and posts it to the inbox
## with its preview. An edit parses the kept text in memory while the path, byte
## limit, file size and modification time match. Invalid columns leave the head
## available for correction.

import std/[options, os, streams, strutils, times]
from parseSEG/survey/cards import skipBom
from parseSEG/survey/sps import SpsOptions, SpsPreview, TextLayout, previewSps, openLayout,
  CardWidth, tlLines, tlFixed80, tlEbcdic80

import ../[filesystem, inbox, jobs, watch]

const PreviewHeadBytes* = 256 * 1024 ## Default byte limit for the head of an SPS file.

type
  SurveyPreviewState* = object ## The selected request's job and preview, owned by the main thread.
    job: JobId = NoJob
    preview: Option[SpsPreview]
    problem: string
    serial: uint64
    options: SpsOptions
    maxLines: Positive = 200
    path: string
    maxBytes: int
    size: int64
    modified: Time
    head: string               # trimmed to whole records
    more: bool                 # the file goes on past head
    layout: TextLayout         # detected before clipping the head to whole records
    headKept: bool             # the head came from the job of this request

proc readHead(path: string; maxBytes: Positive; m: var Msg): StringStream =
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

  (m.spsSize, m.spsModified) = (info.size, info.lastWriteTime)
  m.spsMore = head.len == maxBytes and info.size > maxBytes.int64
  result = newStringStream(head)
  if m.spsMore:
    result.skipBom()
    let start = result.getPosition()
    m.spsLayout = result.openLayout()
    # A partial last record is outside this preview, even when its fields would read.
    let last = case m.spsLayout
      of tlLines: max(result.data.rfind('\n'), result.data.rfind('\r')) + 1
      of tlFixed80, tlEbcdic80: result.data.len - (result.data.len - start) mod CardWidth
    result.data.setLen(max(start, last))
    result.setPosition(0)

proc parsePreview(text: Stream; opts: SpsOptions; maxLines: Positive; more: bool;
    layout: TextLayout; problem: var string): Option[SpsPreview] =
  var options = opts
  if more:
    options.layout = layout
    options.forceLayout = true
  try:
    var preview = previewSps(text, options, maxLines)
    preview.truncated = preview.truncated or more
    result = some(preview)
    problem = ""
  except ValueError as e:
    result = none(SpsPreview)
    problem = e.msg

proc previewWork(path: string; opts: SpsOptions; maxLines, maxBytes: Positive;
    to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    var m = Msg(kind: mkSurveyPreview, job: ctx.id)
    let text = readHead(path, maxBytes, m)
    m.spsPreview = parsePreview(text, opts, maxLines, m.spsMore, m.spsLayout, m.spsProblem)
    ctx.checkCancelled()
    m.spsHead = move text.data
    to.post m

proc startRead(state: var SurveyPreviewState; jobs: Jobs; poster: Poster) =
  discard jobs.cancel(state.job)
  state.headKept = false
  state.head = ""
  state.job = jobs.submit(JobSpec(title: "Preview " & state.path.extractFilename,
    lane: jlPeeks, reads: @[state.path], cancellable: true),
    previewWork(state.path, state.options, state.maxLines, state.maxBytes, poster))

proc request*(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox;
    watch: var FolderWatch; interval: Duration; path: string;
    opts: SpsOptions; maxLines, maxBytes: Positive; reread = false): JobId =
  ## Replace the current request. For a kept head at the same path and byte limit,
  ## check size and modification time on the watch thread and return the prior
  ## read's job ID. A matching check reparses the head when the inbox is drained.
  ## A changed file, a new path or limit, or `reread`, results in a new read.
  ## Jobs reports file read errors. `problem` reports invalid column choices.
  inc state.serial
  state.options = opts
  state.maxLines = maxLines
  state.preview = none(SpsPreview)
  state.problem = ""
  if state.headKept and not reread and state.path == path and state.maxBytes == maxBytes:
    watch.checkSurveyPreview(inbox.poster, interval, path, state.serial)
  else:
    state.path = path
    state.maxBytes = maxBytes
    state.startRead(jobs, inbox.poster)
  result = state.job

proc checked(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox; m: Msg) =
  ## Answer the latest request using the metadata from the watch thread.
  if m.spsStatSerial == state.serial:
    if m.spsStatSize == state.size and m.spsStatModified == state.modified:
      state.preview = parsePreview(newStringStream(state.head), state.options, state.maxLines,
        state.more, state.layout, state.problem)
    else:
      state.startRead(jobs, inbox.poster)

proc store*(state: var SurveyPreviewState; jobs: Jobs; inbox: Inbox; m: var Msg) =
  ## Apply a read or a metadata check only if the window still wants its request.
  case m.kind
  of mkSurveyPreview:
    if m.job == state.job:
      state.preview = move m.spsPreview
      state.problem = move m.spsProblem
      state.head = move m.spsHead
      state.more = m.spsMore
      state.layout = m.spsLayout
      (state.size, state.modified) = (m.spsSize, m.spsModified)
      state.headKept = true
  of mkSurveyPreviewStat: state.checked(jobs, inbox, m)
  else: discard

func preview*(state: SurveyPreviewState): lent Option[SpsPreview] {.inline.} =
  ## Parsed lines from the current request, when available.
  result = state.preview

func problem*(state: SurveyPreviewState): lent string {.inline.} =
  ## The current request's column validation error, or an empty string.
  result = state.problem
