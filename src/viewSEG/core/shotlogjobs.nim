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

import std/[options, os, strutils]
import filesystem, jobs, project, shotlog, shotlogstore
import records/jobqueries

const
  ShotLogCap* = 256'i64 * 1024 * 1024 ## a larger file is refused, and not read
  ReadChunk = 1 shl 20

type
  TimedProblem* = object
    ## A problem the reader found, with the time of the row it is on: none for a row
    ## without a readable time, or a problem of no row.
    time*: Option[int64]
    problem*: ShotProblem

  ShotLogJobResult* = object
    ## What the job did. `ok` false: `reason` is a sentence for the user.
    ## A cancel does not fill this.
    ok*: bool
    reason*: string
    log*: ShotLog
    map*: ShotLogMap
    text*: string ## the text parsed into `log`; the state does not keep another copy
    usedLast*: bool ## the project's last column map was used; a guess leaves this false
    staged*: ref ShotInput
      ## an import's rows as the shot table's merge input (`shotInput`); nil for the other jobs
    found*: seq[TimedProblem] ## the reader's first `ProblemCap` problems, by time
    foundCount*: int ## the reader's problems in all

  ShotLogSinkObj* {.acyclic.} = object of RootObj
    ## Filled when the job ends, except when it is cancelled, through its address.
    ## The submitter keeps the sink alive until that job's work is back (`holdRef`);
    ## `importShotLog` holds no `ref` of it. Read it after the job is no longer
    ## running.
    ## It can hold no cycle (every `ref` it reaches is of a type that holds none), so it
    ## is `{.acyclic.}`: ORC never lists it as a possible cycle root nor walks into it,
    ## and a collection on the UI thread reads nothing the job writes.
    result*: ShotLogJobResult
  ShotLogSink* = ref ShotLogSinkObj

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

proc fail(sink: ptr ShotLogSinkObj; why: string) =
  if sink != nil: sink.result = ShotLogJobResult(ok: false, reason: why)
  raise newException(ValueError, why)

proc readCapped(ctx: JobContext; path: string; sink: ptr ShotLogSinkObj): string =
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

proc fill(sink: ptr ShotLogSinkObj; log: ShotLog; map: ShotLogMap; text: string;
    staged: ref ShotInput; found: seq[TimedProblem]; count: int; usedLast = false) =
  if sink != nil:
    sink.result = ShotLogJobResult(ok: true, log: log, map: map, text: text,
      usedLast: usedLast, staged: staged, found: found, foundCount: count)

proc stagedInput(log: ShotLog; map: ShotLogMap; found: var seq[TimedProblem];
    count: var int): ref ShotInput =
  ## The rows of `log` read with `map`, as the shot table's merge input; the reader's
  ## problems go to `found`, each with its row's time, and their number to `count`.
  let view = shots(log, map)
  new result
  result[] = shotInput(view, map, columnNames(log, map, log.width))
  count = view.problems.count
  for p in view.problems.items:
    let time = if p.row in 0 ..< result.rows.len: result.rows[p.row].timeUtcUs
               else: none(int64)
    found.add TimedProblem(time: time, problem: p)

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

proc importShotLog*(path: string; map: ShotLogMap; given: bool; sink: ptr ShotLogSinkObj;
    remembered: ShotLogMap; remember: bool; headers: seq[string]): JobWork {.jobMaker.} =
  ## The work of a job that reads `path` (`importSpec` is the spec to submit
  ## it with). `given`: use `map`. Otherwise, when `remember` is set and
  ## `remembered` fits the file (same column count, and the same header names
  ## when there is a header; a header name longer than a shot log's name does
  ## not fit), use that; else guess one. `headers` are the
  ## names beside `remembered`. Worker-only. `sink` is that address: the work
  ## holds no `ref` of it, and the submitter keeps it alive until the work is
  ## back. A cancel raises `JobCancelledError` and leaves `sink` as it was.
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    let text = readCapped(ctx, path, into)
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
    var found: seq[TimedProblem] = @[]
    var count = 0
    let staged = stagedInput(log, used, found, count)
    ctx.checkCancelled()
    fill(into, log, used, text, staged, found, count, usedLast = usedLast)

proc importShotLog*(path: string; map: ShotLogMap; given: bool;
    sink: ptr ShotLogSinkObj): JobWork {.jobMaker.} =
  ## `importShotLog` that guesses a map when `given` is false.
  importShotLog(path, map, given, sink, ShotLogMap(), false, newSeq[string]())

proc reparseShotLog*(text: string; map: ShotLogMap;
    sink: ptr ShotLogSinkObj): JobWork {.jobMaker.} =
  ## Parses `text`, already read, with `map`, and stages the rows for the shot
  ## table, into `sink`. The file is not opened. Worker-only. `sink` is that
  ## address: the work holds no `ref` of it, and the submitter keeps it alive
  ## until the work is back (`holdRef`). A cancel leaves `sink` as it was.
  let into = sink
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    var parsed = text
    let log = parseShotLog(parsed, map)
    ctx.checkCancelled()
    if log == nil: fail(into, "The shot log could not be read.")
    var found: seq[TimedProblem] = @[]
    var count = 0
    let staged = stagedInput(log, map, found, count)
    ctx.checkCancelled()
    fill(into, log, map, text, staged, found, count)
