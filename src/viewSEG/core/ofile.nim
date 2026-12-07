## An SPS file of receiver-domain (O) records made from the X records of the
## imported survey, on a job (`autoOWork`), for an import that brought X records and no O
## records.
##
## X records say, per shot record, which receiver stations recorded it. O
## records say the same per receiver: which source points it recorded.
## `deriveOFile` takes them from `receiverRelationsBySource` (parseSEG's
## `receiverRelations` of each source's first-listed spread; an X record
## number two sources share read as one record for each source: a shot's
## receivers are its source's) and writes them in the revision, line ending
## and H records of the X file they come from. Several X files give what one
## file of all their X records gives: each file's field records are numbered
## on after the ones before. A source listed again is not a further trace:
## with no recorded data to compare, the first-listed spread is the one
## written (D446). O records hold one trace per source and receiver station:
## the channels of a station's
## further components are not in them, and `OFileSummary` counts what that
## leaves out. A receiver gather is never cut in two: one with more traces than
## the channel columns hold is an error. The file is written through a
## temporary file beside its target, then renamed: an old file is replaced only by the whole
## new one. With no target the records are made and counted and no file is written. The X
## files are never opened for writing: the target is in the project's folder.
##
## Memory: with one X file, the job holds the O records, parseSEG's index of the
## X records by receiver line (an entry per X record) with the sources of the
## largest receiver line, and the file's text. Several files add one copy of
## their X records, merged; nothing is held per source and receiver pair.

import std/[os, sets, strutils, tables]
import parseSEG
import filesystem, jobs, relationcheck, shotlogsps

const
  OFileExt* = ".ops"
    ## The extension parseSEG gives O records: it reads such a file's records as receiver gathers.
  HeadChunk = 64 * 1024
  MergeChunk = 4096                ## X records added to a merged geometry at a time
  HeadTail = 8 * 1024              ## records read past the H records, to tell the revision
  MaxHeadBytes* = 64 * 1024 * 1024 ## the H records of an SPS file are not longer than this

type
  OFileSummary* = object
    ## What was written, and what O records cannot say of the X records.
    file*: string   ## the file written; "" until it is
    records*: int   ## O records
    receivers*: int ## gathers: one per receiver station
    sources*: int   ## distinct source points among the traces
    pairs*: int     ## source and receiver pairs written (the gathers' traces)
    revision*: SpsRevision
    headers*: int   ## H records copied from the X file
    components*: int
      ## channels of a station beyond its first, in X records that cover several per
      ## station (summed over the X files): O records have no place for them
    overlapped*: int
      ## stations of X records left out because another X record of the same field
      ## record, before them, gives their channels
    widened*: bool ## written as SPS 2.1: the numbers did not fit the X file's SPS 1.0
    error*: string ## why nothing was written; "" when the file was

func plural(n: int; one, many: string): string =
  $n & " " & (if n == 1: one else: many)

func stationWords(line, point: float64; index: int): string =
  ## "line 100, point 105", with the index when it is one of several.
  func num(x: float64): string =
    if x == round(x) and abs(x) < 1e15: $int64(x) else: formatFloat(x, ffDecimal, 2)
  result = "line " & num(line) & ", point " & num(point)
  if index > 1: result.add ", index " & $index

proc readHead*(path: string; limit = MaxHeadBytes): SpsFile {.raises: [IOError].} =
  ## The head of the SPS file `path`, read as a file of its own: its revision, line
  ## ending and H records. It is read in chunks up to the first record that is not an
  ## H or C record, and a little further (so the revision is known from records when
  ## no H record says), never the whole file. H records past `limit` bytes are an error.
  var f: File = nil
  if not fs.open(f, path, fmRead):
    raise newException(IOError, "cannot read " & path)
  var text = ""
  var buf = newString(HeadChunk)
  var scanned = 0 # the start of the first line not looked at
  var body = -1 # the start of the first line that is not an H or C record
  var eof = false
  try:
    while not eof:
      let n = fs.readBuffer(f, path, addr buf[0], HeadChunk)
      eof = n < HeadChunk
      if n > 0: text.add buf.substr(0, n - 1)
      while body < 0:
        let nl = text.find('\n', scanned)
        if nl < 0: break
        if text[scanned] notin {'H', 'C', '\r', '\n'}: body = scanned
        else: scanned = nl + 1
      if body >= 0 and text.len - body >= HeadTail: break
      if body < 0 and text.len > limit:
        raise newException(IOError, "the H records of " & path & " run past " &
          $(limit div (1024 * 1024)) & " MiB")
  finally:
    close(f)
  if not eof:
    let cut = text.rfind('\n')
    if cut >= 0: text.setLen(cut + 1)
  try:
    result = parseSps(text, path, SpsOptions(keepRaw: false, keepNames: false))
  except CatchableError as e:
    raise newException(IOError, "cannot read the records of " & path & ": " & e.msg)

func pointKey(line, point: float64; index: int): (int64, int64, int) =
  (int64(round(line * 100)), int64(round(point * 100)), index)

proc countSources(rels: openArray[SpsRelation]): int =
  var seen = initHashSet[(int64, int64, int)]()
  for r in rels:
    let n = r.toChannel - r.fromChannel
    let step = if n > 0: (r.toReceiver - r.fromReceiver) / float64(n) else: 0.0
    for i in 0'i64 .. n:
      seen.incl pointKey(r.rcvLine, r.fromReceiver + float64(i) * step, r.rcvIndex)
  seen.len

proc xCounts(g: SurveyGeometry): tuple[stations, channels: int] =
  ## The stations of `g`'s first-listed spreads, and their channels (several
  ## per station in X records that cover a station's components). A later
  ## spread of the same source is not counted: it is not written.
  let listed = g.firstListedSpreads()
  for rec in g.records(rdSource):
    for run in g.relationRuns(rec, rdSource):
      let src = (run.fixed.line, run.fixed.point)
      if src in listed and listed[src] != rec: continue
      result.stations += run.stations
      result.channels += run.stations * run.components

proc mergedX[T: ref SurveyGeometry | ptr SurveyGeometry](gs: openArray[T]): SurveyGeometry =
  ## The X relations of every geometry of `gs` in one, as one file of all their X
  ## records gives them: each geometry's field records numbered on after the ones
  ## before (two files' records do not meet), each X record as its geometry holds
  ## it. Only a station's first component is kept (O records have no other), so
  ## geometries with and without several components per station merge alike; a
  ## record whose X records share channels is taken channel by channel, each
  ## channel's station as its own geometry decides. Added a few records at a time:
  ## nothing but the merged geometry grows with the survey.
  result = initSurveyGeometry()
  var total = 0
  for g in gs: total += g[].relationCount(rdSource)
  result.reserveRelations(total, rdSource)
  var part = SpsFile()
  template take(r: SpsRelation) =
    part.relations.add r
    if part.relations.len >= MergeChunk:
      result.addSps(part, rdSource)
      part.relations.setLen 0
  var next = 0'i64 # the number the next geometry's first record takes
  for g in gs:
    var first = 0'i64
    var started = false
    var last = next - 1
    for rec in g[].records(rdSource): # (ascending)
      if not started: (first, started) = (rec, true)
      last = rec - first + next
      if g[].relationsDisjoint(rec, rdSource):
        for run in g[].relationRuns(rec, rdSource):
          var r = initSpsRelation()
          r.fieldRecord = last
          (r.srcLine, r.srcPoint, r.srcIndex) =
            (run.fixed.line, run.fixed.point, int(run.fixed.index))
          r.fromChannel = run.fromChannel
          r.toChannel = run.fromChannel + int64(run.stations - 1) * run.channelStep
          r.channelIncrement = int(run.channelStep)
          (r.rcvLine, r.fromReceiver, r.toReceiver, r.rcvIndex) =
            (run.line, run.firstPoint, run.lastPoint, int(run.index))
          take r
      else:
        for (channel, rel) in g[].relations(rec, rdSource):
          if rel.component <= 1:
            var r = initSpsRelation()
            r.fieldRecord = last
            (r.srcLine, r.srcPoint, r.srcIndex) =
              (rel.source.line, rel.source.point, int(rel.source.index))
            (r.fromChannel, r.toChannel, r.channelIncrement) = (channel, channel, 1)
            (r.rcvLine, r.fromReceiver, r.toReceiver, r.rcvIndex) = (rel.receiver.line,
              rel.receiver.point, rel.receiver.point, int(rel.receiver.index))
            take r
    next = last + 1
  if part.relations.len > 0: result.addSps(part, rdSource)

proc oFileOf(g: SurveyGeometry; head: SpsFile; stations, channels: int):
    tuple[file: SpsFile; summary: OFileSummary] =
  ## `deriveOFile` of `g`, whose X files have `stations` stations in their X
  ## records and `channels` channels.
  let rev = if head.revision == spsAuto: sps21 else: head.revision
  var file = SpsFile(name: head.name, revision: rev,
    revisionDeclared: head.revisionDeclared, crlf: head.crlf, headers: head.headers,
    relations: g.receiverRelationsBySource(1, 'O'), finalNewline: true)
  var s = OFileSummary(records: file.relations.len, revision: rev,
    headers: head.headers.len, components: channels - stations)
  var gathers = initHashSet[int64]()
  for r in file.relations:
    gathers.incl r.fieldRecord
    s.pairs += int(r.toChannel - r.fromChannel + 1)
  s.receivers = gathers.len
  s.sources = file.relations.countSources
  s.overlapped = max(stations - s.pairs, 0)
  (file, s)

proc deriveOFile*(g: SurveyGeometry; head: SpsFile):
    tuple[file: SpsFile; summary: OFileSummary] =
  ## The O records of `g`'s X relations, in a file that has `head`'s revision,
  ## line ending and H records, and what they leave out.
  let c = xCounts(g)
  oFileOf(g, head, c.stations, c.channels)

proc keptCounts[T: ref SurveyGeometry | ptr SurveyGeometry](gs: openArray[T]):
    tuple[stations, channels: int] =
  ## Stations and channels of each source's first-listed spread, the earlier
  ## file's when several files list it. A later listing is not written, so it
  ## is not an overlap and its components are not left out of the O file.
  var seen = initHashSet[(float64, float64)]()
  for g in gs:
    let listed = g[].firstListedSpreads()
    var here = initHashSet[(float64, float64)]()
    for rec in g[].records(rdSource):
      for run in g[].relationRuns(rec, rdSource):
        let src = (run.fixed.line, run.fixed.point)
        if src in listed and listed[src] != rec: continue
        if src in seen: continue
        result.stations += run.stations
        result.channels += run.stations * run.components
        here.incl src
    for src in here: seen.incl src

proc deriveOFile*[T: ref SurveyGeometry | ptr SurveyGeometry](gs: openArray[T];
    head: SpsFile):
    tuple[file: SpsFile; summary: OFileSummary] =
  ## `deriveOFile` of the X relations of every geometry of `gs`, as of one file
  ## that holds all their X records, one geometry's after the other's.
  let c = keptCounts(gs)
  if gs.len == 1: oFileOf(gs[0][], head, c.stations, c.channels)
  else: oFileOf(mergedX(gs), head, c.stations, c.channels)

const
  MaxChannel = [sps10: 9999'i64, sps21: 99999'i64] ## traces of a gather the columns hold
  SizeError = "an O record does not fit the SPS "

func mostTraces(rels: openArray[SpsRelation]): tuple[traces: int64; at: int] =
  ## The traces of the receiver gather that has most (traces are numbered from 1 in
  ## each gather), and the index in `rels` of an O record of it; -1 for none.
  result = (0'i64, -1)
  for i, r in rels:
    if r.toChannel > result.traces: result = (r.toChannel, i)

proc firstError(log: DiagLog; rev: SpsRevision): string =
  ## The first problem of the writer, naming the O record (not the X record the
  ## writer's words are for).
  for d in log:
    if d.severity in {sevError, sevFatal}:
      let what = if d.msg.startsWith("X."): d.msg[2 .. ^1] else: d.msg
      return SizeError & $rev & " columns (line " & $(d.loc.record + 1) & "): " & what

proc renderOFile*(file: SpsFile; s: var OFileSummary): string =
  ## The text of `file`'s O records in the revision of `s`, or, when its numbers do
  ## not fit SPS 1.0, in SPS 2.1. Updates `s`. "" when they do not fit SPS 2.1
  ## either: `s.error` then names the receiver with more traces than a gather
  ## holds, or the O record that does not fit.
  let most = mostTraces(file.relations)
  if most.traces > MaxChannel[sps21]:
    let r = file.relations[most.at]
    s.error = "the receiver at " & stationWords(r.srcLine, r.srcPoint, r.srcIndex) &
      " recorded " & $most.traces & " traces, and an SPS 2.1 gather holds at most " &
      $MaxChannel[sps21]
    return ""
  let first = s.revision
  for rev in [first, sps21]:
    if most.traces <= MaxChannel[rev]:
      let t = spsText(file, SpsWriteOptions(revision: rev))
      if not t.log.hasErrors:
        s.widened = rev != first
        s.revision = rev
        s.error = ""
        return t.text
      s.error = firstError(t.log, rev)
    if first == sps21: break
  ""

proc renderFromX(ctx: JobContext; gs: seq[ptr SurveyGeometry]; first: string):
    tuple[text: string; s: OFileSummary] {.raises: [CatchableError].} =
  ## The text of the O file of the X relations `gs` (the file `first` gives the layout).
  ## `s.error` is set when there is none.
  ctx.setPhase("Reading the X file's headers")
  let head = if first.len > 0: readHead(first) else: SpsFile()
  ctx.checkCancelled()
  ctx.setPhase("Deriving the O records")
  let made = deriveOFile(gs, head)
  result.s = made.summary
  ctx.checkCancelled()
  ctx.setPhase("Writing")
  if made.file.relations.len > 0: result.text = renderOFile(made.file, result.s)
  if result.s.error.len == 0 and result.text.len == 0:
    result.s.error = "the survey has no X records to take O records from"

# ------------------------------------------------------- made on import --

type
  AutoOKind* = enum
    ## How the O file of an import came to be.
    aoNone = "not settled"
    aoMade = "made"
    aoReplaced = "replaced"
    aoCurrent = "already current"
    aoMemory = "not written"
    aoFailed = "not made"

  AutoOSink* = ref AutoOSinkObj
  AutoOSinkObj* = object of RootObj
    ## What `autoOWork` is given and finds; read it once the job has ended.
    sources*: seq[string] ## the X files, in the order of the survey
    targets*: seq[string] ## where the file may go, the first choice first
    kind*: AutoOKind
    path*: string         ## the file written or already there; "" when there is none
    summary*: OFileSummary
    why*: string          ## why nothing was written, or why the first choice was not used

proc sameBytes(path, text: string): bool =
  ## Whether the file `path` holds exactly `text`.
  try:
    fs.fileExists(path) and fs.getFileSize(path) == int64(text.len) and fs.readFile(path) == text
  except CatchableError:
    false

proc autoOSpec*(name: string; exclusive: seq[string]): JobSpec =
  ## The job `autoOWork` runs as: background, needing the places it may write to itself.
  JobSpec(title: "Make the O file for " & name, lane: jlBackground, exclusive: exclusive, ordered: true)

proc folderProblem*(folders: openArray[string]): string =
  ## Why no file may be written in or removed from the last of `folders`, each in the one before
  ## it inside the project: one of them is a link or not a folder (one not there is none), as
  ## `ownCopy` looks at the copies' folders; "" when none is.
  for folder in folders:
    var kind = pcDir
    var there = true
    try:
      kind = fs.getFileInfo(folder, followSymlink = false).kind
    except OSError:
      there = false
    if there and kind != pcDir:
      return folder.extractFilename & " in the project is " &
        (if kind in {pcLinkToDir, pcLinkToFile}: "a link" else: "not a folder")

proc autoOWork*(gs: seq[ptr SurveyGeometry]; sink: ptr AutoOSinkObj): JobWork =
  ## Makes the O file of the X relations `gs` (of the files `sink.sources`) on a job thread
  ## and writes it to the first of `sink.targets` that can be written to, replacing a file
  ## there (`aoReplaced`; `aoMade` when there was none). The job is given the addresses of
  ## the geometries and of the sink, so that it shares no `ref` with the UI thread: the caller
  ## keeps both alive until the job has ended (`holdGeometry`, `holdRef`). A target in or
  ## behind a link, or the same file as an X file, is not written. When no target can be
  ## written to the kind is `aoMemory`, and when no O file can be made `aoFailed`; `why`
  ## says. A cancel leaves every file as it was.
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      sink.kind = aoNone
      try:
        let made = renderFromX(ctx, gs, sink.sources[0])
        sink.summary = made.s
        if made.s.error.len > 0:
          sink.kind = aoFailed
          sink.why = made.s.error
        else:
          sink.kind = aoMemory
          for target in sink.targets:
            if sink.kind == aoMemory:
              ctx.checkCancelled()
              var why = folderProblem([target.parentDir.parentDir, target.parentDir])
              for x in sink.sources:
                try:
                  if why.len == 0 and fs.fileExists(target) and fs.sameFile(x, target):
                    why = target.extractFilename & " is one of the X files"
                except OSError:
                  discard
              let existed = fs.fileExists(target)
              if why.len > 0:
                if sink.why.len == 0: sink.why = why
              elif sameBytes(target, made.text):
                sink.kind = aoCurrent
                sink.path = target
              else:
                let err = writeBeside(target, made.text, replace = true)
                if err.len == 0:
                  sink.kind = if existed: aoReplaced else: aoMade
                  sink.path = target
                  sink.summary.file = target
                elif sink.why.len == 0:
                  sink.why = err
      except JobCancelledError:
        raise
      except CatchableError as e:
        sink.kind = aoFailed
        sink.why = if e.msg.len > 0: e.msg else: "the O file could not be made"

func autoOSentences*(sink: AutoOSink; sources: openArray[string]; replaces = ""): string =
  ## What `autoOWork` did, in sentences: the Messages line. `sources` are the X files' names;
  ## `replaces` the O file of the survey the new one replaces.
  let name = if sink.path.len > 0: sink.path.extractFilename else: ""
  let x = sources.join(", ")
  let s = sink.summary
  case sink.kind
  of aoMade, aoReplaced, aoCurrent:
    result = case sink.kind
      of aoMade: "Made the project's O file " & name & " from the X records of " & x & ": "
      of aoReplaced: "The project's O file " & name & " was replaced by the O records made " &
        "from the X records of " & x & ": "
      else: "The project's O file " & name & " already holds the O records made from the X " &
        "records of " & x & " (it is already current, not written again): "
    result.add plural(s.records, "O record", "O records") & ", " &
      plural(s.receivers, "receiver", "receivers") & ", " &
      plural(s.sources, "source point", "source points") & ", in " & sink.path & "."
    if s.components > 0:
      result.add " O records have no component: " & plural(s.components, "channel", "channels") &
        " beyond each station's first are not in the file."
    if s.overlapped > 0:
      result.add " " & plural(s.overlapped, "station", "stations") &
        " of X records are left out: an X record of the same field record before them gives " &
        "their channels."
    if s.widened:
      result.add " It is written as SPS 2.1: the numbers do not fit SPS 1.0."
    if replaces.len > 0:
      result.add " It replaces the O file " & replaces & " of the survey (there is one O " &
        "file per survey, made from its X file)."
  of aoMemory:
    result = "The O file was not written: " & sink.why & ". No O file is made: the receivers' " &
      "planned shots are made from the X records."
  of aoFailed:
    result = "The O file was not made: " & sink.why & "."
  of aoNone:
    result = "The O file was not settled."
