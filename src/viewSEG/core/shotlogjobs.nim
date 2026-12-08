## Background jobs that read a shot log (`core/shotlog`). Nothing here writes a file:
## the file is input only, and the project keeps the shot table, not a copy.
##
## `importShotLog` reads a file through the file-system layer, refuses one
## larger than 256 MiB without reading it, and parses. A map given is used;
## otherwise a remembered map is used when `remember` is set and it fits the
## file, and a guess otherwise. A header name longer than a shot log's name,
## after trimming, does not fit. The import stages the rows as the shot
## table's merge input (`staged`), on the worker.
##
## The sink is filled when the job ends, and not when it is cancelled. Read
## it after the job is no longer running. A failed read is one sentence.
## `reparseShotLog` parses text already read, with a map the user accepted,
## and does not open the file again.

import std/[os, strutils]
import filesystem, jobs, project, shotfollow, shotlog, shotlogstore, shotmap, survey
import records/jobqueries

const
  ShotLogCap* = 256'i64 * 1024 * 1024 ## a larger file is refused, and not read
  ReadChunk = 1 shl 20

type
  ShotLogJobResult* = object
    ## What the job did. `ok` false: `reason` is a sentence for the user.
    ## A cancel does not fill this.
    ok*: bool
    reason*: string
    log*: ShotLog
    view*: ShotView
    map*: ShotLogMap
    text*: string ## the text parsed into `log`; the state does not keep another copy
    usedLast*: bool ## the project's last column map was used; a guess leaves this false
    index*: ref ShotIndex ## the view arranged for follow; nil when there is no log
    layer*: ref SurveyLayer
      ## the shots as a map layer (`core/shotmap`), its log's id not set yet; nil when the
      ## log has no positions
    staged*: ref ShotInput
      ## an import's rows as the shot table's merge input (`shotInput`); nil for the other jobs

  ShotLogSink* = ref object
    ## Filled when the job ends, except when it is cancelled. Read it after
    ## the job is no longer running.
    result*: ShotLogJobResult

proc fileName(path: string): string =
  let name = path.extractFilename
  if name.len > 0: name else: path

proc tooLarge(name: string): string =
  name & " is larger than 256 MiB and was not read."

proc cannotRead(name: string): string =
  name & " could not be read."

proc importSpec*(path: string): JobSpec =
  ## The job that reads `path` as a shot log.
  let name = path.fileName
  JobSpec(title: if name.len == 0: "Import shot log" else: "Import " & name,
    lane: jlBackground, reads: @[path])

proc remapSpec*(path: string): JobSpec =
  ## The job that parses a shot log again with another map.
  let name = path.fileName
  JobSpec(title: if name.len == 0: "Re-map shot log" else: "Re-map " & name,
    lane: jlBackground)

proc fail(sink: ShotLogSink; why: string) =
  if sink != nil: sink.result = ShotLogJobResult(ok: false, reason: why)
  raise newException(ValueError, why)

proc readCapped(ctx: JobContext; path: string; sink: ShotLogSink): string =
  ## The text of `path`, or a sentence and a raise when it is too large or
  ## cannot be read. A cancel leaves `sink` as it was.
  let name = path.fileName
  ctx.checkCancelled()
  var size = 0'i64
  try:
    size = fs.getFileSize(path)
  except OSError:
    fail(sink, cannotRead(name))
  if size > ShotLogCap: fail(sink, tooLarge(name))
  ctx.setPhase("reading")
  ctx.checkCancelled()
  var f = File(nil)
  if not fs.open(f, path, fmRead): fail(sink, cannotRead(name))
  var text = ""
  try:
    var buf = newString(ReadChunk)
    var done = 0
    while true:
      ctx.checkCancelled()
      let n = fs.readBuffer(f, path, addr buf[0], buf.len)
      if n <= 0: break
      if int64(done) + int64(n) > ShotLogCap: fail(sink, tooLarge(name))
      let at = text.len
      text.setLen(at + n)
      if n > 0: copyMem(addr text[at], addr buf[0], n)
      done += n
      discard ctx.progress(int64(done), if size > 0: size else: int64(done))
  except JobCancelledError:
    raise
  except ValueError:
    raise
  except CatchableError:
    fail(sink, cannotRead(name))
  finally:
    close(f)
  text

proc boxedIndex(view: ShotView): ref ShotIndex =
  ## The view arranged for follow. A ref so the UI thread takes it without
  ## copying the tables.
  new result
  result[] = buildShotIndex(view)

proc fill(sink: ShotLogSink; log: ShotLog; view: ShotView; map: ShotLogMap; text: string;
    usedLast = false) =
  if sink != nil:
    var index: ref ShotIndex = nil
    var layer: ref SurveyLayer = nil
    if log != nil:
      index = boxedIndex(view)
      layer = shotLayer(view, map)
    sink.result = ShotLogJobResult(ok: true, log: log, view: view, map: map, text: text,
      usedLast: usedLast, index: index, layer: layer)

proc clippedHeader(name: string): string =
  ## `name` as a remembered header is compared: ends trimmed, capitals ignored.
  name.strip().toLowerAscii

proc sameHeader(a, b: string): bool =
  clippedHeader(a) == clippedHeader(b)

proc rememberedFits(log: ShotLog; map: ShotLogMap; headers: openArray[string]): bool =
  ## The remembered map fits when the column count is the same and, when
  ## there is a header, the header names are the same. A file with any header
  ## name longer than a shot log's name, after trimming, does not fit.
  if log == nil or log.width != map.roles.len: return false
  if not map.hasHeader: return true
  if headers.len != log.width: return false
  for col in 0 ..< log.width:
    let name = log.columnName(col)
    if name.len > MaxShotLogName: return false
    if not sameHeader(name, headers[col]): return false
  true

proc importShotLog*(path: string; map: ShotLogMap; given: bool; sink: ShotLogSink;
    remembered: ShotLogMap; remember: bool; headers: seq[string]): JobWork =
  ## The work of a job that reads `path` (`importSpec` is the spec to submit
  ## it with). `given`: use `map`. Otherwise, when `remember` is set and
  ## `remembered` fits the file (same column count, and the same header names
  ## when there is a header; a header name longer than a shot log's name does
  ## not fit), use that; else guess one. `headers` are the
  ## names beside `remembered`. Worker-only. A cancel raises
  ## `JobCancelledError` and leaves `sink` as it was.
  result = proc (ctx: JobContext) {.gcsafe.} =
    let text = readCapped(ctx, path, sink)
    ctx.checkCancelled()
    var used = map
    var usedLast = false
    var log: ShotLog = nil
    if given:
      var parsed = text
      log = parseShotLog(parsed, map)
    elif remember:
      var first = text
      let tried = parseShotLog(first, remembered)
      if rememberedFits(tried, remembered, headers):
        log = tried
        used = remembered
        usedLast = true
      else:
        used = guessMap(text)
        var again = text
        log = parseShotLog(again, used)
    else:
      used = guessMap(text)
      var parsed = text
      log = parseShotLog(parsed, used)
    ctx.checkCancelled()
    let view = shots(log, used)
    ctx.checkCancelled()
    var staged: ref ShotInput = nil
    new staged
    staged[] = shotInput(view, used, columnNames(log, used, log.width))
    ctx.checkCancelled()
    fill(sink, log, view, used, text, usedLast = usedLast)
    if sink != nil: sink.result.staged = staged

proc importShotLog*(path: string; map: ShotLogMap; given: bool; sink: ShotLogSink): JobWork =
  ## `importShotLog` that guesses a map when `given` is false.
  importShotLog(path, map, given, sink, ShotLogMap(), false, newSeq[string]())

proc reparseShotLog*(text: string; map: ShotLogMap; sink: ShotLogSink): JobWork =
  ## Parses `text`, already read, with `map`, and stages the rows for the shot
  ## table. The file is not opened. Worker-only. A cancel leaves `sink` as it was.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    var parsed = text
    let log = parseShotLog(parsed, map)
    ctx.checkCancelled()
    if log == nil: fail(sink, "The shot log could not be read.")
    let view = shots(log, map)
    ctx.checkCancelled()
    var staged: ref ShotInput = nil
    new staged
    staged[] = shotInput(view, map, columnNames(log, map, log.width))
    ctx.checkCancelled()
    fill(sink, log, view, map, text)
    if sink != nil: sink.result.staged = staged

proc remapShotLog*(log: ShotLog; map: ShotLogMap; sink: ShotLogSink): JobWork =
  ## The work of a job that parses `log`'s own text, read this run, with `map`.
  ## Worker-only. A cancel leaves `sink` as it was.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase("reading")
    ctx.checkCancelled()
    if log == nil: fail(sink, "The shot log could not be read.")
    let text = log.text
    let parsed = parseShotLog(text, map)
    ctx.checkCancelled()
    let view = shots(parsed, map)
    ctx.checkCancelled()
    fill(sink, parsed, view, map, text)
