## The jobs that fill the survey (`core/survey`): an open file's positions,
## those its trace headers give, and a survey file read on its own. Both run on the
## interactive lane, report progress, stop at a cancel, and post the layer
## they made (`mkSurvey`); what is wrong in a survey file goes to the log, a
## line each for the first `MaxProblems` problems, then a count.
##
## **SPS files** are read in chunks of `SurveyChunk` bytes, each cut after
## its last line end and read with `readSurvey` (the revision and
## the layout the first chunk shows are kept for the rest), so the text in
## memory is one chunk whatever the file's size, with progress and a cancel
## between chunks; the points and relations kept grow with the file's
## records (about 340 bytes a point: an R file of 95 MB and 1.2 million
## stations took about 410 MB). parseSEG cuts a "line" longer than 64 KiB into records and says
## so; a chunk with no line end at all is cut where it ends. A file whose
## chunks stop being SPS (`JunkChunks` in a row with binary bytes in them, or
## mostly lines that are no SPS record: a file that turns into other data)
## is read no further, and the log says from where.
##
## **SEG P1 files** are short (a record per shotpoint): one is read whole,
## up to `MaxP1Bytes`, and a larger one is refused with a message. Their
## grid coordinates are taken with no implied decimals (parseSEG's
## default); the join's own options come with it.
##
## **Text line names** (SPS 1.0, P1: "CLT4960") are made numbers as the
## import's join makes them (parseSEG's `resolveLine`): the line names the
## import maps, else, with its trailing digits on, the digits a name ends
## in; so the map's layer has the stations the join finds.
##
## **Never raises on data:** a file that is not SPS or P1 (`filekinds`), one
## that cannot be read, a named pipe, are refused with a message. A direct
## import can still match the other files. Everything else is read as far as it goes.

import std/[cpuinfo, locks, options, os, sequtils, strutils, tables, times]
from numbertext import toFloatGuarded
import parseSEG
import app/surveyrequest
import surveyread
import processSEG/qc/record
import filejobs, filekinds, filesystem, identity, inbox, jobs, join, log, mapkinds, relationcheck, session,
  signatures, stationmoves, survey, surveycrs, threads
import coordreport, coords
import records/jobqueries
from filelist import SniffBytes
from records/queries import nsOf
import records/[surveyparts, surveypoints]

const
  SurveyChunk* = 4 * 1024 * 1024 ## bytes of an SPS file parsed at a time
  ParseAtOnce* = 8
    ## at most this many workers parse an SPS file's chunks, each on a thread
    ## (one fewer than the cores, at least one)
  JunkChunks* = 4 ## chunks in a row with no SPS record end the read of a file
  MaxP1Bytes* = 64 * 1024 * 1024 ## a SEG P1 file larger than this is not read
  MaxProblems* = 20 ## problems of one file logged one by one; the rest are counted
  KeysChunk = 65_536 ## traces taken between two looks at a cancel
  Card = 80 ## bytes of a fixed card without a line end

type Problems = object
  ## A file's problems, posted as they come: the first `MaxProblems`, then
  ## a count.
  to: Poster
  job: JobId = NoJob
  name: string
  told, more: int
  attempted: set[SurveyContent] # Selected SPS record kinds before incomplete rows are skipped.
  unreadPoints, unreadRelations: int
  refusedTextName: bool

proc note(p: var Problems; severity: Severity; text: string; loc = Location()) =
  if p.told < MaxProblems:
    inc p.told
    p.to.post Msg(job: p.job, kind: mkLog, entry: LogEntry(time: getTime(),
      severity: severity, source: p.name, text: text, loc: loc))
  else: inc p.more

proc say(p: Problems; severity: Severity; text: string) =
  ## Posts `text`, past the cap.
  p.to.post Msg(job: p.job, kind: mkLog, entry: LogEntry(time: getTime(), severity: severity,
    source: p.name, text: text))

proc take(p: var Problems; diags: DiagLog; lineBase = -1) =
  ## parseSEG's problems with a part of a file whose first line is line
  ## `lineBase` (from 0) of the file: told by line, counted from 1. With no
  ## `lineBase`, the place parseSEG gives is not a line, and is left out.
  for d in diags:
    var loc = d.loc
    var text = d.msg
    if loc.record >= 0 and lineBase >= 0:
      text = "line " & $(loc.record + lineBase + 1) & ": " & text
    loc.record = -1
    p.note(d.severity, text, loc)

proc append(s: var string; part: openArray[char]) =
  let at = s.len
  s.setLen at + part.len
  if part.len > 0: copyMem(addr s[at], addr part[0], part.len)

func unreadLines*(n: int): string =
  ## How a survey import says `n` lines it did not use: "1 unread line", "3 unread lines".
  $n & (if n == 1: " unread line" else: " unread lines")

proc finish(p: var Problems) =
  if p.unreadPoints > 0:
    p.say(sevWarning, p.name & " has " & unreadLines(p.unreadPoints) &
      " missing a line, point, easting or northing.")
  if p.unreadRelations > 0:
    p.say(sevWarning, p.name & " has " & unreadLines(p.unreadRelations) &
      " missing required X/O fields.")
  if p.more > 0:
    p.say(sevInfo, $p.more & " more problems in " & p.name & " are not listed.")

func relationsIn(size: int64): int {.inline.} =
  ## About how many records an SPS file of `size` bytes holds (80 columns
  ## and a line end).
  int(size div 81)

func roleOf(k: SpsPointKind): PointRole {.inline.} =
  if k == pkSource: prSource else: prReceiver

func pointIndex(i: int): int16 {.inline.} =
  int16(clamp(i, int(low(int16)), int(high(int16))))

proc openRegular(path: string; info: FileInfo; f: var File) =
  # A named pipe would wait for a writer.
  if info.kind notin {pcFile, pcLinkToFile} or info.isSpecial:
    raise newException(IOError, "it is not a regular file (a named pipe, a device)")
  if not fs.open(f, path, fmRead): raise newException(IOError, "it cannot be read")

proc checkedOpen(path: string; f: var File): FileInfo =
  ## Opens regular file `path` to read, using its file info to rule out special files.
  result = fs.getFileInfo(path)
  openRegular(path, result, f)

proc blankBinary(text: var string; card: int; bytes: var int): int =
  ## Blanks every line of `text` (every `card` bytes, for cards without line
  ## ends; 0 for lines) that holds a byte no text holds (a NUL, a control
  ## character) or is more than a quarter bytes above 127: binary data is
  ## not read as records. The number of lines blanked; `bytes`, of bytes.
  bytes = 0
  var lo = 0
  while lo < text.len:
    var hi = lo
    var (control, high) = (false, 0)
    let last = if card > 0: min(lo + card, text.len) else: text.len
    while hi < last and (card > 0 or text[hi] notin {'\n', '\r'}):
      let c = text[hi]
      if (c < ' ' and c notin {'\t', '\f'}) or c == '\x7F': control = true
      elif c >= '\x80': inc high
      inc hi
    if control or high * 4 > hi - lo:
      for i in lo ..< hi: text[i] = ' '
      inc result
      bytes += hi - lo
    lo = if card > 0: hi else: hi + 1

func cutAt(text: string; layout: TextLayout): int =
  ## Where a chunk of a file is cut: after its last line end (a whole number
  ## of 80-byte cards for fixed cards); the whole chunk when it has none.
  if layout in {tlFixed80, tlEbcdic80}: return text.len - text.len mod Card
  result = text.rfind('\n')
  if result < 0: result = text.rfind('\r')
  result = if result < 0: text.len else: result + 1

type
  Chunk = object
    ## A chunk of an SPS file and its records, parsed on a thread of its own.
    text: string
    card: int      ## 80 for cards without line ends, else 0 (`blankBinary`)
    until: int64   ## the file's bytes read up to the end of this chunk
    part: SpsFile
    blanked, blankedBytes: int
    failed: string ## why it could not be parsed; "" when it was

  ChunkReader = object
    ## Cuts an SPS file into chunks after their last line ends.
    path: string
    f: File
    buf, carry: string
    read: int64
    layout: TextLayout
    eof, first: bool
    onBytes: proc (bytes: openArray[char])

proc parseChunk(c: var Chunk; spec: SurveyFileSpec) =
  ## Blanks the binary lines of chunk `c` and parses it (on a thread of its
  ## own, or the job's).
  try:
    {.cast(gcsafe).}:
      c.blanked = c.text.blankBinary(c.card, c.blankedBytes)
      c.part = spec.readSurvey(c.text).sps
  except CatchableError as e:
    c.failed = e.msg
  clearCycleRoots()

type
  ParserState = enum
    psIdle   ## waiting for a chunk
    psParse  ## given one
    psParsed ## done: the reader takes it
    psTaken  ## the reader has it
    psQuit   ## to end

  Parser = object
    ## A worker that parses the chunks it is given, one at a time.
    lock: Lock
    cond: Cond
    state: ParserState
    spec: SurveyFileSpec
    chunk: Chunk

proc parse(w: ptr Parser) {.thread.} =
  ## A worker's loop: parses each chunk it is given, in its place, until it
  ## is told to end. It lives as long as the read and frees the records it
  ## made itself, before it parses the next chunk: memory freed by another
  ## thread than the one that took it (a thread per chunk, or the reader
  ## freeing the records) stayed with the program, which held three times
  ## what it read.
  while true:
    withLock w.lock:
      while w.state notin {psParse, psQuit}: w.cond.wait(w.lock)
      if w.state == psQuit:
        w.chunk.part = SpsFile()
        return
    (w.chunk.part, w.chunk.failed) = (SpsFile(), "")
    parseChunk(w.chunk, w.spec)
    withLock w.lock:
      if w.state == psQuit: # (told meanwhile: the reader stopped)
        w.chunk.part = SpsFile()
        return
      w.state = psParsed
      w.cond.signal()

proc next(r: var ChunkReader; c: var Chunk): bool =
  ## The next chunk of the file, cut after its last line end (whole cards);
  ## false at the end of the file.
  if r.eof: return false
  let got = fs.readBuffer(r.f, r.path, addr r.buf[0], SurveyChunk)
  if r.onBytes != nil: r.onBytes(r.buf.toOpenArray(0, got - 1))
  r.read += got
  r.eof = got < SurveyChunk
  var text = move r.carry
  text.append r.buf.toOpenArray(0, got - 1)
  if r.first and text.len > 0:
    r.layout = detectLayout(text.toOpenArray(0, min(text.high, 4095)))
    r.first = false
  let cut = if r.eof: text.len else: cutAt(text, r.layout)
  r.carry = text[cut .. ^1]
  text.setLen cut
  c = Chunk(text: text, until: r.read - int64(r.carry.len),
    card: (if r.layout == tlLines: 0 else: Card))
  true

func nameHolds(value: float64; name: string; revision: SpsRevision): bool {.inline.} =
  not value.isNaN or (revision == sps10 and name.len > 0)

func relationFits(r: SpsRelation; revision: SpsRevision): bool =
  # The required relation fields of the SPS preview and column check.
  r.fieldRecord != MissingInt and r.fromChannel != MissingInt and r.toChannel != MissingInt and
    nameHolds(r.srcLine, r.srcLineName, revision) and
    nameHolds(r.srcPoint, r.srcPointName, revision) and
    nameHolds(r.rcvLine, r.rcvLineName, revision) and
    nameHolds(r.fromReceiver, r.fromReceiverName, revision) and
    nameHolds(r.toReceiver, r.toReceiverName, revision)

func pointKind(q: SpsPoint): SurveyContent {.inline.} =
  if q.kind == pkReceiver: scReceivers else: scSources

func relationKind(r: SpsRelation; domain: RelationDomain): SurveyContent {.inline.} =
  if r.recordType == 'O' or domain == rdReceiver: scORecords else: scXRecords

proc selectRecords(part: var SpsFile; wanted: set[SurveyContent]; domain: RelationDomain;
    p: var Problems) =
  # Keep file-wide evidence before placement, line mapping or staging can lose a kind.
  if wanted != {}:
    part.points.keepIf(proc (q: SpsPoint): bool = q.pointKind in wanted)
    part.relations.keepIf(proc (r: SpsRelation): bool = r.relationKind(domain) in wanted)
  let (pointsBefore, relationsBefore) = (part.points.len, part.relations.len)
  var attempted = p.attempted
  part.points.keepIf(proc (q: SpsPoint): bool =
    attempted.incl q.pointKind
    result = not (q.easting.isNaN or q.northing.isNaN) and
      (not q.line.isNaN or q.lineName.len > 0) and (not q.point.isNaN or q.pointName.len > 0))
  let revision = part.revision
  var refusedTextName = p.refusedTextName
  part.relations.keepIf(proc (r: SpsRelation): bool =
    attempted.incl r.relationKind(domain)
    result = r.relationFits(revision)
    # Only the name rule changes in 1.0. A missing channel still fails it.
    refusedTextName = refusedTextName or (not result and r.relationFits(sps10)))
  p.refusedTextName = refusedTextName
  p.attempted = attempted
  p.unreadPoints += pointsBefore - part.points.len
  p.unreadRelations += relationsBefore - part.relations.len

proc eachSpsPart(input: SurveyFileSpec; f: File; size: int64; ctx: JobContext; p: var Problems;
    onPart: proc (part: var SpsFile); prefix = "";
    onBytes: proc (bytes: openArray[char]) = nil; database = false) =
  ## Reads the SPS file `input.path` (open as `f`, `size` bytes) a chunk at a time
  ## and hands each chunk's records to `onPart`, in the file's order, as
  ## `readSurvey` reads them (the first chunk's revision and layout
  ## kept for the rest; the text of numeric line and point fields left out,
  ## where parseSEG can); its problems go to `p` by line. Of those records it hands on
  ## only the kinds in `input.contents` (all when none are named). Points need both
  ## identifiers and both coordinates. X/O records need all required fields, with text
  ## line and point names usable in SPS 1.0 only. Skipped records count as unread.
  ## Chunks after the first are parsed by `ParseAtOnce` workers while earlier chunks
  ## are handed on: the parse is most of a read.
  var spec = input
  let domain = xRecordDomain(input.path)
  var r = ChunkReader(path: input.path, f: f, buf: newString(SurveyChunk), first: true,
    carry: prefix, read: prefix.len, onBytes: onBytes)
  var (lineBase, junk, binary) = (0, 0, 0)
  var stopped = -1'i64
  proc take(c: var Chunk; ctx: JobContext; p: var Problems): bool =
    # Hands chunk `c` on; false once the file turns into other data.
    if c.failed.len > 0: raise newException(IOError, "it cannot be read (" & c.failed & ")")
    result = true
    if c.text.len > 0:
      binary += c.blanked
      c.part.selectRecords(input.contents, domain, p)
      onPart(c.part)
      p.take(c.part.log, lineBase)
      lineBase += c.part.order.len
      # Mostly binary lines (or bytes: a chunk of binary data with no line
      # end is one line, but many records to parseSEG), or lines that are no
      # SPS record: not SPS.
      var unknown = 0
      for o in c.part.others:
        if not o.isEmptyOrWhitespace: inc unknown
      if (c.blanked + unknown) * 2 > c.part.order.len or c.blankedBytes * 2 > c.text.len:
        inc junk
      else: junk = 0
      if junk >= JunkChunks:
        stopped = c.until
        result = false
    ctx.surveyProgress(c.until, size)
  # The first chunk alone: its revision and layout are read for the rest.
  var c: Chunk
  var going = r.next(c)
  if going:
    parseChunk(c, spec)
    if c.text.len > 0:
      spec.afterFirstChunk(c.part)
    going = c.take(ctx, p)
    c = Chunk()
  # Then each next chunk parsed by one of the workers while those before it
  # are handed on, in order: chunk i by worker i mod `parsers`.
  let parsers = clamp(countProcessors() - 1, 1, ParseAtOnce)
  var workers: array[ParseAtOnce, Parser]
  var threads: array[ParseAtOnce, Thread[ptr Parser]]
  var started = 0
  try:
    for w in workers.mitems:
      initLock w.lock
      initCond w.cond
    var given = 0 # chunks given to the workers
    proc give(w: var Parser): bool =
      # The next chunk's text to worker `w` (the text is this thread's to
      # free, the records the worker's).
      var c: Chunk
      result = r.next(c)
      if result:
        withLock w.lock:
          (w.chunk.text, w.chunk.until, w.chunk.card) = (move c.text, c.until, c.card)
          w.state = psParse
          w.cond.signal()
        inc given
    while started < parsers and going and workers[started].give():
      workers[started].spec = spec
      createThread(threads[started], parse, addr workers[started])
      inc started
    var taken = 0
    while going and taken < given:
      let k = taken mod parsers
      template w: untyped = workers[k]
      withLock w.lock:
        while w.state != psParsed: w.cond.wait(w.lock)
        w.state = psTaken
      inc taken
      going = w.chunk.take(ctx, p) # read where it is: its records stay the worker's
      w.chunk.text = ""
      if going: discard w.give()
  finally:
    # No `withLock` here: Nim 2.4 runs a `finally` it judges unable to raise with the
    # exception still flagged, so a `try` nested in it (as `withLock` holds) leaves it after
    # the first worker, and the workers were freed while their threads still ran.
    for i in 0 ..< started:
      acquire workers[i].lock
      workers[i].state = psQuit
      workers[i].cond.signal()
      release workers[i].lock
    for i in 0 ..< started: joinThread(threads[i])
    for w in workers.mitems:
      deinitCond w.cond
      deinitLock w.lock
  # A database import counts blanked lines with the other unread lines in its outcome.
  if binary > 0 and not database:
    p.say(sevWarning, (if binary == 1: "1 line of " & p.name & " holds" else: $binary &
      " lines of " & p.name & " hold") & " binary data (bytes no text holds), passed by.")
  if stopped >= 0:
    if database:
      raise newException(IOError, p.name & " turns into other data at byte " & $stopped)
    p.say(sevWarning, p.name & " turns into other data (" &
      $(JunkChunks * SurveyChunk div (1024 * 1024)) & " MiB with no SPS records), so it " &
      "was read up to byte " & $stopped & " only.")

func lineNaming*(opts: JoinOptions): seq[(string, float64)] =
  ## The import's line names, as a survey file's layer is read with them.
  for ln in opts.lineNames: result.add (ln.name, ln.line)

proc builderFor(path: string; kind: FileKind; info: FileInfo;
    lines: JoinOptions): SurveyFileBuilder =
  initSurveyFileBuilder(path, kind, info.size, info.lastWriteTime, lines.lineNaming,
    lines.trailingDigits)

proc startOfFile(path: string; info: FileInfo): tuple[text: string; whole: bool] =
  var f: File
  openRegular(path, info, f)
  var head = newString(int(min(info.size, HeadBytes)))
  var got = 0
  try:
    if head.len > 0: got = fs.readBuffer(f, path, addr head[0], head.len)
  finally:
    close(f)
  head.setLen got
  result = (head, got >= info.size)

proc startOfFile*(path: string): tuple[text: string; whole: bool] =
  ## The first `HeadBytes` of the file at `path` (fewer for a smaller file), and whether
  ## that is all of it.
  startOfFile(path, fs.getFileInfo(path))

func placeAt(places: openArray[FilePlace]; i: int; name: string): FilePlace =
  ## The place for file `i`, named `name`; a missing one draws the file as it is.
  if i < places.len: result = places[i]
  result.name = name

func anglesOnly*(file: P1File): bool =
  ## Whether the records give latitude and longitude and no record gives grid coordinates.
  result = false
  for lf in file.files:
    if lf.format == pfP1:
      for r in lf.records:
        if r.hasGridPair: return false
        if not (r.longitude.isNaN or r.latitude.isNaN): result = true

proc applyHead(fp: FilePlace; kind: JoinFileKind; head: string; whole,
    anglesInRecords: bool): FilePlace =
  result = fp
  result.headUnit = headUnitOf(head, kind, whole)
  result.latLon = fp.latLon or anglesInRecords or
    (kind == jkSps and latLonOf(head, kind, whole))
  let hc = headCrsOf(head, kind, whole)
  result.headCrs = hc
  if result.source.isNone:
    let code = if hc.epsg != 0: hc.epsg elif result.latLon: hc.datumEpsg else: 0
    if code != 0:
      result.source = some(SourceCrs(def: CrsDef(code: "EPSG:" & $code), origin: coHeader,
        said: hc.said.join("; ")))
    else:
      (result.headDatum, result.headDatumEpsg) = (hc.datum, hc.datumEpsg)
  if result.latLon and result.source.isNone and result.target.isSome:
    raise newException(CoordError, noDatumWords([fp.name]))

proc resolvedPlace(path: string; kind: JoinFileKind; fp: FilePlace;
    anglesInRecords: bool): FilePlace =
  ## `fp` with what the file's own first bytes add to it. See `headPlace`: the same rules,
  ## read from the file.
  let (head, whole) = startOfFile(path)
  applyHead(fp, kind, head, whole, anglesInRecords)

type SpsPlacement = object
  started: bool
  fp: FilePlace
  placing: Placing

proc place(p: var SpsPlacement; part: var SpsFile; path: string; choice: FilePlace) =
  # The prefix can contain only relations. Wait for a point that survived selection.
  if part.points.len > 0:
    if not p.started:
      p.fp = resolvedPlace(path, jkSps, choice, false)
      p.placing = newPlacing(p.fp)
      p.started = true
    p.placing.place(part)

proc wantsCrs(spec: SurveyFileSpec; kind: JoinFileKind; fp: FilePlace; anglesInRecords: bool;
    ctx: JobContext): bool =
  ## After a refusal, check for other files that need the same choice. Only parse SPS
  ## records when the header would require a datum and the file might have points.
  let path = spec.path
  try:
    discard resolvedPlace(path, kind, fp, anglesInRecords)
    result = false
  except CoordError as e:
    if not refusedForCrs(e.msg, fp.name): raise
    if kind == jkP1:
      result = true
    else:
      var f: File
      let info = checkedOpen(path, f)
      defer: close(f)
      var quiet = Problems(name: fp.name, told: MaxProblems)
      var found = false
      eachSpsPart(spec, f, info.size, ctx, quiet, proc (part: var SpsFile) =
        found = found or part.points.len > 0)
      result = found

proc headPlace*(fp: FilePlace; kind: JoinFileKind; head: string; whole,
    anglesInRecords: bool): FilePlace =
  ## `fp` with what header text `head` adds, as `resolvedPlace` does from a file's first
  ## bytes: the unit its headers say, whether it gives angles (SPS: the text; P1:
  ## `anglesInRecords`), and, when `fp` names no source, the system the text states. A
  ## choice in `fp` is never replaced. No file is read. A file of angles that no choice and
  ## no header gives a datum is refused with `CoordError` when there is a target to place it
  ## into; with none it is drawn as it is.
  applyHead(fp, kind, head, whole, anglesInRecords)

proc keepHeadCrs*(l: var SurveyLayer; fp: FilePlace) =
  ## Keeps on the layer what the file's headers said, for the chooser's proposals.
  l.headCrs = fp.headCrs
  l.headUnit = fp.headUnit.unit
  l.headLatLon = fp.latLon

proc keepHeadOf*(l: var SurveyLayer; path: string; kind: JoinFileKind; angles = false) =
  ## Keeps on layer `l` what the first bytes of the file at `path` say of its system and
  ## unit (as `keepHeadCrs` does for a file read to be placed); `angles`: its records give
  ## latitude and longitude. For job threads. A file that cannot be read keeps nothing.
  try:
    let (head, whole) = startOfFile(path)
    l.headCrs = headCrsOf(head, kind, whole)
    l.headUnit = headUnitOf(head, kind, whole).unit
    l.headLatLon = angles or (kind == jkSps and latLonOf(head, kind, whole))
  except CatchableError:
    discard

func headerText*(headers: openArray[SpsHeader]): string =
  ## The H records as text, as a store kept them (a raw line, or the fields rebuilt), so a
  ## header read can use them without the file.
  for h in headers:
    result.add (if h.raw.len > 0: h.raw
      else: "H" & alignLeft(h.code, 3) & alignLeft(h.description, 28) & h.data) & "\n"

proc keepHeadOf*(l: var SurveyLayer; headers: openArray[SpsHeader]) =
  ## Keeps on SPS layer `l` what the H records `headers` (as a store kept them) say of its
  ## system and unit, with no file read (a project's layers are made from its store).
  let text = headerText(headers)
  l.headCrs = headCrsOf(text, jkSps, whole = true)
  l.headUnit = headUnitOf(text, jkSps, whole = true).unit
  l.headLatLon = latLonOf(text, jkSps, whole = true)

proc refuseLoad*(to: Poster; job: JobId; path, error: string) =
  ## Posts the reason a job left out one survey file, with its full path.
  to.post Msg(job: job, kind: mkLog, entry: LogEntry(time: getTime(), severity: sevError,
    source: path.extractFilename, text: cannotLoadWords(path, error)))

proc finishSps(b: var SurveyFileBuilder): SurveyLayer =
  result = b.finish()
  var letters = ""
  for content in result.contents: letters.add $content
  result.kind = heldKind(result.path, letters)

proc readSpsLayer(spec: SurveyFileSpec; ctx: JobContext; p: var Problems;
    lines: JoinOptions; place: FilePlace): SurveyLayer =
  let (path, kind) = (spec.path, spec.kind)
  var f: File
  let info = checkedOpen(path, f)
  var b = builderFor(path, kind, info, lines)
  var first = true
  var placement = SpsPlacement()
  try:
    eachSpsPart(spec, f, info.size, ctx, p, proc (part: var SpsFile) =
      placement.place(part, path, place)
      if first:
        first = false
        if part.relations.len * 2 > part.order.len: # an X file: room for its records
          b.reserveRelations(relationsIn(info.size), xRecordDomain(path))
      for q in part.points:
        b.addPoint(roleOf(q.kind), b.lineOf(q.lineName, q.line), q.point,
          pointIndex(q.index), q.easting, q.northing, q.elevation, q.code)
      b.addRelations(part))
  finally:
    close(f)
  p.take(b.relationsLog)
  result = b.finishSps()
  result.spsChoices = spec.choices
  if placement.started:
    result.placed = placement.placing.finish()
    result.keepHeadCrs(placement.fp)

proc readWhole(path: string; ctx: JobContext; what: string): (FileInfo, string) =
  ## The text of the file at `path`, read whole up to `MaxP1Bytes` (a SEG P1
  ## file: `what`), with progress and a cancel between pieces.
  var f: File
  let info = checkedOpen(path, f)
  var text: string
  try:
    if info.size > MaxP1Bytes:
      raise newException(IOError, "it is " & $(info.size div (1024 * 1024)) & " MiB, and " &
        what & " of more than " & $(MaxP1Bytes div (1024 * 1024)) & " MiB are not read")
    var piece = newString(1024 * 1024)
    while true:
      let got = fs.readBuffer(f, path, addr piece[0], piece.len)
      text.append piece.toOpenArray(0, got - 1)
      if text.len > MaxP1Bytes: raise newException(IOError, "it grew past " &
        $(MaxP1Bytes div (1024 * 1024)) & " MiB while it was read")
      if not ctx.progress(text.len, max(info.size, text.len)):
        raise newException(JobCancelledError, "cancelled")
      if got < piece.len: break
  finally:
    close(f)
  (info, text)

func p1Number*(lineName: string): float64 =
  ## A P1 record's line field as a number; NaN for a text name.
  result = NaN
  if not lineName.isEmptyOrWhitespace:
    try: result = toFloatGuarded(lineName.strip)
    except ValueError: discard

func p1Index*(reshoot: char; blank = 1'i16): int16 {.inline.} =
  ## The point index of a P1 record with reshoot code `reshoot`, as parseSEG's join reads
  ## it: `A` is 2, `B` 3 and so on. A blank code gives `blank`: by default 1, the index an
  ## SPS file gives a station that names none, so a P1 shot and an S station are one held
  ## source row; 0 (any index, as the join matches it) for a record drawn from its file.
  if reshoot in {'A'..'Z'}: int16(ord(reshoot) - ord('A') + 2) else: blank

proc p1Layer(path: string; kind: FileKind; info: FileInfo; file: P1File;
    lines: JoinOptions): SurveyLayer =
  ## The layer of SEG P1 file `path`, read as `file`.
  var b = builderFor(path, kind, info, lines)
  for lf in file.files:
    if lf.format == pfP1:
      for r in lf.records:
        if r.lineName.len > 0 or not r.point.isNaN: # (else a record kept raw)
          # As parseSEG's join: a text line name mapped, or its trailing digits.
          let line = b.lineOf(r.lineName, p1Number(r.lineName))
          b.addPoint(prSource, line, r.point, p1Index(r.reshoot, 0), r.easting, r.northing, NaN)
  result = b.finish()

proc readP1Layer(spec: SurveyFileSpec; ctx: JobContext; p: var Problems;
    lines: JoinOptions; place: FilePlace): SurveyLayer =
  let (path, kind) = (spec.path, spec.kind)
  let (info, text) = readWhole(path, ctx, "SEG P1 files")
  var file = spec.readSurvey(text).p1
  p.take(file.log, 0)
  let fp = resolvedPlace(path, jkP1, place, file.anglesOnly)
  var placing = newPlacing(fp)
  placing.place(file)
  if fp.latLon and fp.target.isNone: # drawn as the file gives them: degrees
    for lf in file.files.mitems:
      for r in lf.records.mitems:
        r.easting = r.longitude
        r.northing = r.latitude
  result = p1Layer(path, kind, info, file, lines)
  result.placed = placing.finish()
  result.keepHeadCrs fp

func hasSpsOverride(choices: SpsChoices): bool =
  choices.pointColumns.isSome or choices.relationColumns.isSome or
    choices.readAs != sraLetter

func withSpsOverride(kind: FileKind; choices: SpsChoices): FileKind =
  if not kind.isSurvey and choices.hasSpsOverride: fkSps else: kind

proc readSurveyFile*(spec: SurveyFileSpec; ctx: JobContext; to: Poster;
    lines = JoinOptions(); place = FilePlace()): SurveyLayer =
  ## Reads survey file `spec.path` on a job. The prefix and name identify the format.
  ## Explicit SPS columns or a record kind let the SPS reader handle an unrecognised prefix.
  ## The layer label uses the name and retained records. As in a join, `lines` maps
  ## text line names to numbers by name or trailing digits. Incomplete SPS points and
  ## X/O records count as unread. Problems go to the log. Raises `IOError` for a
  ## file that is not a survey file or cannot be read, `JobCancelledError`
  ## at a cancel. Worker-only.
  ##
  ## The points are placed into `place.target` (none: left as the file gives them), from the
  ## first point kept on: relations before it, whole chunks of them too, need no system. The
  ## file's system is `place.source` (a choice of the user's); when that is none, the
  ## system its headers state (`resolvedPlace`), else the target's is taken. A file of
  ## latitude and longitude with no datum from either is refused with `CoordError`, in
  ## words that say what to choose, when there is a target; with none it is drawn as it is. `SurveyLayer.placed` says what was done. The file is
  ## never written.
  assertWorkerThread()
  let path = spec.path
  var info: FileInfo
  try: info = fs.getFileInfo(path)
  except OSError: raise newException(IOError, "there is no such file")
  if info.kind notin {pcFile, pcLinkToFile} or info.isSpecial:
    raise newException(IOError, "it is not a regular file (a named pipe, a device)")
  var opened = true
  let kind = sniff(path, opened).withSpsOverride(spec.choices)
  if not opened: raise newException(IOError, "it cannot be read")
  if not kind.isSurvey:
    raise newException(IOError, "it is not an SPS or SEG P1 file")
  var p = Problems(to: to, job: ctx.id, name: path.extractFilename)
  ctx.setPhase "reading the survey file"
  {.cast(gcsafe).}:
    var fp = place
    if fp.name.len == 0: fp.name = path.extractFilename
    result = if kind == fkP1: readP1Layer(spec.forMap(kind), ctx, p, lines, fp)
             else: readSpsLayer(spec.forMap(kind), ctx, p, lines, fp)
  p.finish()

proc surveyWork*(spec: SurveyFileSpec; to: Poster; lines = JoinOptions();
    place = FilePlace()): JobWork {.jobMaker.} =
  ## The work of a job that loads survey file `spec.path` as its door describes it
  ## (`readSurveyFile`, its line names as `lines` says, its points placed as `place`
  ## says) and posts its layer (`mkSurvey`).
  result = proc (ctx: JobContext) {.gcsafe.} =
    var layer = readSurveyFile(spec, ctx, to, lines, place)
    layer.placed.discardFlaggedInput()
    ctx.setPhase "preparing the map"
    layer.withLevels()
    discard ctx.progress(1, 1)
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkSurvey, layer: move layer)

proc surveyHeadWork*(file: JoinFile; previous: SurveyHead; to: Poster): JobWork {.jobMaker.} =
  ## Post the unit, CRS, kind and disk stamp after reading the file's first bytes.
  ## An unchanged successful read needs no new bytes or reply. A failure posts its reason.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var h = SurveyHead(file: file, done: true)
    try:
      let info = fs.getFileInfo(file.path)
      h.size = info.size
      h.modified = info.lastWriteTime
      if h.size == previous.size and h.modified == previous.modified and
          previous.problem.len == 0:
        return
      let (head, whole) = startOfFile(file.path, info)
      h.kind = sniff(file.path, head.toOpenArrayByte(0, head.high))
      h.file.kind = h.kind.joinKind
      {.cast(gcsafe).}:
        h.head = headUnitOf(head, h.file.kind, whole)
        h.crs = headCrsOf(head, h.file.kind, whole)
    except CatchableError as e:
      h.problem = "its headers cannot be read (" & e.msg.splitLines()[0] & ")"
    discard ctx.progress(1, 1)
    to.post Msg(job: ctx.id, kind: mkSurveyHead, surveyHead: h)

proc openFileWork*(path: string; to: Poster; cache = "";
    cacheBudget = DefaultIndexCacheBudget; whole = false;
    choice = OpenChoice(); pair = SignaturePair()): JobWork {.jobMaker.} =
  ## The work of a job that opens what the user named: a survey file is
  ## handed back to the UI for admission (`mkOpenSurvey`), a
  ## vibrator controller's signature file decoded in memory (`signatures`:
  ## nothing is written, no cache), anything else opened as a seismic file
  ## (`openWork`, `mkOpened`) with the options `choice`. A file no kind claims
  ## that has words of its own (empty, a `.vib` of another kind) is refused
  ## in them.
  let open = openWork(path, to, cache, cacheBudget, whole, choice)
  let signature = openSignatureWork(path, to, choice.signature, pair)
  result = proc (ctx: JobContext) {.gcsafe.} =
    let kind = sniff(path)
    if kind in SignatureFileKinds:
      signature(ctx) # (whatever the choice says: a signature file is not read as SEG-Y or SEG-D)
    elif choice.standard != scDetect:
      open(ctx)
    elif kind.isSurvey: to.post Msg(job: ctx.id, kind: mkOpenSurvey)
    elif kind == fkUnknown:
      let why = refusalOf(path)
      if why.len > 0: raise newException(SignatureError, why)
      open(ctx)
    else: open(ctx)

proc checkWork*(file: ptr SeismicFile; session: SessionId; gathers: seq[Slice[int]];
    relations: ptr SurveyGeometry; against: string; layer: SurveyLayerId;
    to: Poster; traceMatch = tmAuto; kinds: seq[GatherKind] = @[];
    receivers: ptr SurveyGeometry = nil): JobWork {.jobMaker.} =
  ## The work of a job that checks each of `gathers` of open file `session`
  ## (`file`) against the relation records of a loaded relation file, or of the
  ## survey files it was joined with (`relations`, of layer `layer`,
  ## `NoSurveyLayer` for a join's; named `against`), posted as the stations
  ## each record's relation record plans, those with no trace in it, the
  ## traces at stations it does not list and the stations recorded twice
  ## (`mkChecked`). A gather is a shot or a receiver's, told from its stations
  ## (`gatherSides`, `kinds` the gathers' kinds when known): a shot is checked
  ## against the X record at its source station (`shotCheck`), a receiver
  ## gather against the O records at its receiver station, together (the O
  ## records derived from the X records when none are loaded, once, by
  ## `deriveReceiversWork`; `receivers` is the loaded or derived O records when `relations`
  ## has none). A gather that
  ## cannot be matched by station is not checked (-1): a record number never
  ## finds a relation record. Traces are matched as `traceMatch` says.
  ## Submitted with the file in `reads`; `relations` is read where it is, never
  ## copied, and the caller keeps it alive and unchanged until the job has
  ## finished.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "checking the records"
    var planned, missing, unlisted, duplicates = newSeq[int](gathers.len)
    var revision = 0
    {.cast(gcsafe).}:
      revision = file[].keysRevision
      let keyed = file[].index.keys.len == file[].len
      let sides = if keyed: gatherSides(file[].index.keys, gathers, kinds) else: @[]
      for i, g in gathers:
        (planned[i], missing[i], unlisted[i], duplicates[i]) = (-1, -1, -1, -1)
        if g.len > 0 and keyed:
          case sides[i]
          of sdShot:
            let (c, why) = relations[].shotCheck(file[].rowsOf(g), ctx, traceMatch)
            if why.len == 0:
              (planned[i], missing[i], unlisted[i], duplicates[i]) = (c.expected, c.missing,
                c.unlisted, c.duplicates)
          of sdReceiver, sdOpen:
            let (found, rcv) = file[].index.keys.gatherReceiver(g)
            if found and file[].index.keys.namesSource(g):
              # the O records: the relation file's own, else the loaded O file's or the ones
              # derived from its X records (`deriveReceiversWork`), made once
              let o = if relations[].relationCount(rdReceiver) > 0: relations else: receivers
              if not o.isNil and o[].relationCount(rdReceiver) > 0:
                let (records, why) = o[].receiverRecords(rcv)
                if why.len == 0:
                  var hits: array[MapFilter, FilterHits]
                  hits.placeTraces(file[].index.keys, 0, g, o[], records, rdReceiver, rcv)
                  (planned[i], missing[i], unlisted[i], duplicates[i]) =
                    (o[].calledOf(records, rcv).len, hits[mfMissing].count,
                      hits[mfUnlisted].count, hits[mfDuplicate].count)
          of sdNeither: discard
        if i mod 64 == 0 and not ctx.progress(i, gathers.len):
          raise newException(JobCancelledError, "cancelled")
    discard ctx.progress(1, 1)
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkChecked, checkedSession: session, against: against,
      againstLayer: layer, keysRevision: revision, planned: planned, plannedMissing: missing,
      unlisted: unlisted, duplicates: duplicates)

proc derivedReceiverRecords*(relations: SurveyGeometry): SurveyGeometry =
  ## The O records (a receiver's shots) derived from the X records of `relations`, as a
  ## geometry of their own: what `deriveReceiversWork` posts, and what a scan that is given
  ## no O records derives for itself.
  result = initSurveyGeometry()
  result.addSps(SpsFile(relations: relations.receiverRelationsBySource()), rdReceiver)

proc deriveReceiversWork*(relations: ptr SurveyGeometry; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job that derives the O records (a receiver's shots) from the X
  ## records of `relations` once, for every check of a receiver gather against
  ## them (`checkWork`'s `receivers`), and posts them (`mkDerived`). `relations` is
  ## read where it is: the caller keeps it alive and unchanged until the job ends.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "deriving the receivers' shots"
    var made = new SurveyGeometry
    {.cast(gcsafe).}:
      ctx.checkCancelled()
      made[] = derivedReceiverRecords(relations[])
      ctx.checkCancelled()
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkDerived, derived: made)

proc traceLayer(file: ptr SeismicFile; path: string; kind: FileKind; session: SessionId;
    base: int; taken: ptr RecordedPositions; ctx: JobContext; committed: bool): SurveyLayer =
  ## The traces layer of open file `session` (`file`, at `path`), whose trace 0 is survey-wide
  ## trace `base`: the stations its keys name and the positions its trace headers give. The
  ## positions are `taken`'s when given (an earlier layer's); else the keys', while no join or
  ## station move has changed them; else the file's headers are read again. `committed`: the
  ## job is in a step that must finish, so a stop asked for meanwhile does not end it (only
  ## with `taken`, which reads no file).
  ctx.setPhase "reading the positions"
  let n = file[].len
  let reread = taken.isNil and file[].index.joined
  var b = initTraceLayerBuilder(path, kind, session, base, n, file[].keysRevision)
  var own = newSeq[TraceKeys](if reread: min(n, KeysChunk) else: 0)
  var t = 0
  while t < n:
    let last = min(t + KeysChunk, n) - 1
    if not taken.isNil: b.addLinks(toOpenArray(file[].index.keys, t, last), taken[])
    elif reread:
      {.cast(gcsafe).}:
        readOwnKeys(file[], path, t..last, own.toOpenArray(0, last - t))
      for i in 0 .. last - t:
        template linked: untyped = file[].index.keys[t + i]
        (own[i].srcLine, own[i].srcPoint, own[i].srcIndex) =
          (linked.srcLine, linked.srcPoint, linked.srcIndex)
        (own[i].rcvLine, own[i].rcvPoint, own[i].rcvIndex) =
          (linked.rcvLine, linked.rcvPoint, linked.rcvIndex)
      b.add(own.toOpenArray(0, last - t))
    else: b.add(toOpenArray(file[].index.keys, t, last))
    t = last + 1
    if not ctx.progress(t, n) and not committed:
      raise newException(JobCancelledError, "cancelled")
  ctx.setPhase "indexing the positions"
  result = b.finish()
  ctx.setPhase "preparing the map"
  result.withLevels()
  discard ctx.progress(1, 1)

proc positionsWork*(file: ptr SeismicFile; path: string; kind: FileKind; session: SessionId;
    base: int; to: Poster): JobWork {.jobMaker.} =
  ## The work of a job that makes the traces layer (`mkSurvey`) of open file `session` (`file`,
  ## at `path`): the positions its trace headers give and the stations its keys name, both
  ## from the keys in memory as the file is opened. For a file left without a layer whose keys
  ## a join or a station move has changed since, the headers are read for the positions.
  ## Submitted with the file in `reads`, so the file stays open while it runs.
  result = proc (ctx: JobContext) {.gcsafe.} =
    var layer = traceLayer(file, path, kind, session, base, nil, ctx, committed = false)
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkSurvey, layer: move layer)

# ------------------------------------------------------------------ join --

proc supplyStations*(data: var SurveyPreplot; kind: FileKind) =
  ## A recognized R or S file supplies that kind even when it contains only headers.
  case kind
  of fkSpsReceiver: data.supplied.incl ppReceiver
  of fkSpsSource: data.supplied.incl ppSource
  else: discard

proc addStations*(data: var SurveyPreplot; part: SpsFile; g: SurveyGeometry; ordinal: var int) =
  ## Append the SPS keys and the positions supplied by the restore. Derived job
  ## rows use the resolved line and require a numeric point. `ordinal` counts all
  ## station records in the file.
  func number(value: float64): Option[float64] {.nimcall.} =
    if value.isNaN: none(float64) else: some(value)
  for q in part.points:
    inc ordinal
    let kind = if q.kind == pkReceiver: ppReceiver else: ppSource
    data.supplied.incl kind
    let line = g.resolveLine(q.lineName, q.line)
    let record = SurveyPoint(lineName: q.lineName, pointName: q.pointName,
      line: number(q.line), point: number(q.point), idx: q.index, code: q.code, n: ordinal,
      easting: number(q.easting), northing: number(q.northing), elevation: number(q.elevation))
    var row = PreplotStation(line: line.get(NaN), point: q.point, ordinal: ordinal,
      record: some(record), fileName: part.name)
    if line.isSome and not q.point.isNaN:
      row.easting = record.easting
      row.northing = record.northing
      row.elevation = record.elevation
    data.stations[kind].add row

proc lineNamesOf(part: SpsFile; g: SurveyGeometry; names: var seq[string];
    records: var int) =
  ## The line names of `part` that are not numbers and that `g` cannot make
  ## numbers (no mapping, no trailing digits): the first few, and how many
  ## records name one.
  template check(name: string; value: float64) =
    if value.isNaN and not name.isEmptyOrWhitespace and g.resolveLine(name, NaN).isNone:
      inc records
      if names.len < 5 and name.strip notin names: names.add name.strip
  for q in part.points: check(q.lineName, q.line)
  for r in part.relations:
    check(r.srcLineName, r.srcLine)
    check(r.rcvLineName, r.rcvLine)

const NotedHeaders = ["12", "13", "14", "17", "18", "19", "20", "201"]
  ## the SPS header records said for the join: datum, projection, units

func headOf(text: string): string {.inline.} =
  ## The start of a file's text read whole: what its headers are read from.
  text[0 ..< min(text.len, HeadBytes)]

proc newRelations(opts: JoinOptions): ref SurveyGeometry =
  ## An empty geometry for the relation records of an import's files, with
  ## its line names, trailing digits and components.
  result = new SurveyGeometry
  {.cast(gcsafe).}:
    result[] = initSurveyGeometry()
    result.trailingDigits = opts.trailingDigits
    result.multiComponent = opts.multiComponent
    for ln in opts.lineNames: result[].mapLine(ln.name, ln.line)

proc reserveIn(g: var SurveyGeometry; records: int; domain: RelationDomain) {.inline.} =
  ## Room for `records` more relation records in `g`, where parseSEG can.
  when compiles(g.reserveRelations(records, domain)): g.reserveRelations(records, domain)

proc relationsOnly(g: var SurveyGeometry; part: var SpsFile; domain: RelationDomain) =
  ## `addSps` of `part`'s relation records alone (its points are out of it
  ## meanwhile, not copied).
  var points = move part.points
  try: g.addSps(part, domain)
  finally: part.points = move points

proc pointsOnly(g: var SurveyGeometry; part: var SpsFile) =
  ## `addSps` of `part`'s points (and headers) alone.
  var relations = move part.relations
  try: g.addSps(part)
  finally: part.relations = move relations

type
  ParsedSurveyFile* = object                          ## One original file parsed for a project import.
    draft*: SurveyFileDraft                           ## Original identity, headers and record sets.
    points*: array[SurveyPointKind, seq[SurveyPoint]] ## Points in file order, before placement.
    unread*: int                                      ## Lines without readable survey data.

func readNumber(value: float64): Option[float64] {.inline.} =
  if value.isNaN: none(float64) else: some(value)

func heldPoint(q: SpsPoint; ordinal: int): SurveyPoint {.inline.} =
  SurveyPoint(lineName: q.lineName, pointName: q.pointName, line: readNumber(q.line),
    point: readNumber(q.point), idx: q.index, code: q.code, n: ordinal,
    easting: readNumber(q.easting), northing: readNumber(q.northing),
    elevation: readNumber(q.elevation))

const RelationFields = "a field record, source, channel range and receiver range"

func noLineFits(name, fields: string; unread: int): string =
  name & " has no line with " & fields & " (" & unreadLines(unread) &
    ", nothing imported). You can set its columns in Import survey."

func fitWords(c: SpsChoices): string =
  # The values a line needs to fit the chosen layout.
  if c.readAs == sraRelation:
    result = RelationFields
  else:
    var needs: seq[string] = @[]
    if c.pointColumns.isSome or c.readAs != sraLetter:
      needs.add "a line, a point, an easting and northing"
    if c.relationColumns.isSome: needs.add RelationFields
    result = needs.join(" or ")

proc stageP1(parsed: var ParsedSurveyFile; file: P1File;
    stage: proc (part: sink SurveyPart; relations: openArray[SpsRelation])): int =
  # Stages `file`'s P1 parts and holds its named shots; returns how many P1 records name no
  # shot (counted unread only by an Overwrite's check).
  result = 0
  let angles = file.anglesOnly
  parsed.draft.format = sfP1
  parsed.draft.revision = if angles: "angles" else: "grid"
  parsed.draft.contents = "S"
  var ordinal = 0
  for lf in file.files:
    if lf.format == pfP1:
      for r in lf.records:
        inc ordinal
        if r.namedShot:
          var point = SurveyPoint(lineName: r.lineName, pointName: r.pointName,
            line: readNumber(p1Number(r.lineName)), point: readNumber(r.point),
            idx: int(p1Index(r.reshoot)), n: ordinal)
          if angles:
            point.easting = readNumber(r.longitude)
            point.northing = readNumber(r.latitude)
          elif r.hasGridPair:
            point.easting = some(r.easting)
            point.northing = some(r.northing)
          parsed.points[spSource].add point
        else:
          inc result
      for start in countup(0, lf.records.high, PartRecords):
        let stop = min(start + PartRecords, lf.records.len)
        stage(packP1Info(lf.records.toOpenArray(start, stop - 1)), [])

proc readImportPrefix(f: File; path: string; size: int64; prefix: var string): FileKind =
  prefix = newString(min(size, SniffBytes))
  if prefix.len > 0:
    prefix.setLen fs.readBuffer(f, path, addr prefix[0], prefix.len)
  result = sniff(path, prefix.toOpenArrayByte(0, prefix.high))

proc refuseNonSurvey(name: string; empty = false) {.noinline, noreturn.} =
  let reason = if empty: " is empty (0 unread lines)" else: " is not an SPS or SEG P1 file"
  raise newException(IOError, name & reason)

proc precheckImportFile*(spec: SurveyFileSpec) =
  ## Checks that a project import can open the original and recognise its prefix.
  ## Explicit SPS columns or record kinds let the reader decide if the rows fit.
  ## Raises on an unreadable original or an unrecognised format. Reports empty files
  ## with zero unread lines. Run on the worker.
  assertWorkerThread()
  var f: File
  let info = checkedOpen(spec.path, f)
  defer: close(f)
  var prefix: string
  let kind = readImportPrefix(f, spec.path, info.size, prefix)
  if not kind.withSpsOverride(spec.choices).isSurvey:
    refuseNonSurvey(spec.path.extractFilename, info.size == 0)

proc readImportFile*(spec: SurveyFileSpec; ctx: JobContext; to: Poster;
    stage: proc (part: sink SurveyPart; relations: openArray[SpsRelation]);
    overwrite = false): ParsedSurveyFile =
  ## Reads one regular SPS or P1 file in order on a worker. Delivers packed parts
  ## to `stage` as they are parsed and returns the original identities and points,
  ## including each named P1 shot, even when it has no position in the file's system.
  ## Raises on a failed or incomplete read, or if chosen columns or a forced kind fit no data line.
  ## SPS points need both identifiers and both coordinates. With `overwrite`, each selected
  ## kind present in the file must yield a record under the same rules as Merge. A P1 file
  ## must name a shot. An Overwrite refusal counts P1 records that name no shot as unread.
  ## Incomplete SPS points and X/O records count as unread. With `spec.contents`,
  ## only those kinds of an SPS file are read: the others are passed over, not unread.
  ## A default X/O file with only incomplete relations raises an error naming the required
  ## fields. It mentions SPS 1.0 only if a text name alone disqualified a record.
  ## The caller owns rollback of staged parts.
  assertWorkerThread()
  let path = spec.path
  let name = path.extractFilename
  var f: File
  let info = checkedOpen(path, f)
  defer: close(f)
  var full = initHasher()
  var quick = initHasher()
  var offset = 0'i64
  let front = min(info.size, QuickSpan)
  let back = max(front, info.size - QuickSpan)
  proc hashBytes(bytes: openArray[char]) =
    let last = offset + bytes.len
    if bytes.len > 0:
      template data: untyped = bytes.toOpenArrayByte(0, bytes.high)
      full.update(data)
      if offset < front: quick.update(data.toOpenArray(0, int(min(last, front) - offset) - 1))
      if last > back: quick.update(data.toOpenArray(int(max(back - offset, 0)), data.high))
    offset = last
  var prefix: string
  let kind = readImportPrefix(f, path, info.size, prefix)
  hashBytes(prefix)
  let selected = spec.choices.hasSpsOverride
  var parsed = ParsedSurveyFile(draft: SurveyFileDraft(name: name, path: path,
    size: some(info.size), modified: some(nsOf(info.lastWriteTime)), importedAt: nsOf(getTime())))
  var problems = Problems(to: to, job: ctx.id, name: name, told: MaxProblems)
  var contents: set[SurveyContent] = {}
  var notShots = 0
  ctx.setPhase "Reading " & name
  if kind == fkP1:
    if info.size > MaxP1Bytes:
      raise newException(IOError, name & " exceeds the limit for SEG P1 files")
    prefix.setLen info.size
    let remaining = prefix.len - int(offset)
    if remaining > 0:
      let got = fs.readBuffer(f, path, addr prefix[offset.int], remaining)
      hashBytes(prefix.toOpenArray(offset.int, offset.int + got - 1))
    if offset == info.size:
      let p1 = spec.forCopy(kind).readSurvey(prefix).p1
      parsed.draft.head = prefix.headOf
      notShots = parsed.stageP1(p1, stage)
      if parsed.points[spSource].len > 0: contents.incl scSources
  elif kind in SpsKinds or selected:
    let domain = xRecordDomain(path)
    parsed.draft.domain = some(domain)
    var ordinal = 0
    proc takePart(part: var SpsFile) =
      parsed.draft.revision = $part.revision
      parsed.draft.headers.add part.headers
      parsed.unread += part.others.len
      for q in part.points:
        inc ordinal
        let role = if q.kind == pkReceiver: spReceiver else: spSource
        contents.incl q.pointKind
        parsed.points[role].add heldPoint(q, ordinal)
      if part.relations.len > 0:
        var start = 0
        while start < part.relations.len:
          let section = if part.relations[start].recordType == 'O': rdReceiver else: domain
          var stop = start + 1
          while stop < min(start + PartRecords, part.relations.len) and
              (if part.relations[stop].recordType == 'O': rdReceiver else: domain) == section:
            inc stop
          contents.incl(if section == rdSource: scXRecords else: scORecords)
          template records: untyped = part.relations.toOpenArray(start, stop - 1)
          stage(packRelations(records, section), records)
          start = stop
    let input = spec.forCopy(if kind in SpsKinds: kind else: fkSps)
    eachSpsPart(input, f, info.size, ctx, problems, takePart, prefix, hashBytes, database = true)
    parsed.unread += problems.unreadPoints + problems.unreadRelations
    if selected and contents == {}:
      raise newException(IOError, noLineFits(name, fitWords(spec.choices), parsed.unread))
    else:
      if contents == {} and parsed.draft.headers.len > 0:
        let named = namedKind(name)
        if named == fkSpsReceiver: parsed.draft.contents = "R"
        elif named == fkSpsSource: parsed.draft.contents = "S"
      for content in contents: parsed.draft.contents.add $content
      if parsed.draft.contents.len == 0:
        if problems.unreadRelations > 0:
          var message = noLineFits(name, RelationFields, parsed.unread)
          if problems.refusedTextName:
            message.add " Text line and point names count only in SPS 1.0."
          raise newException(IOError, message)
        else:
          raise newException(IOError, name & " has no survey records (" &
            unreadLines(parsed.unread) & ")")
  else:
    refuseNonSurvey(name, info.size == 0)
  let after = fs.getFileInfo(path)
  if offset != info.size or after.id != info.id or after.size != info.size or
      after.lastWriteTime != info.lastWriteTime:
    raise newException(IOError, name & " changed while it was read")
  let missing = problems.attempted - contents
  if overwrite and (contents == {} or missing != {}):
    let records = if missing == {}: "records" else: missing.kindsText & " records"
    raise newException(IOError, name & " has no usable " & records & " (" &
      unreadLines(parsed.unread + notShots) & "). Nothing imported.")
  parsed.draft.full = some(full.digest)
  parsed.draft.quick = some(quick.digest)
  result = parsed

proc noteHeaders(part: SpsFile; path: string; heads: var seq[SurveyHead];
    notes: var seq[string]) =
  ## What the header records of an SPS file (its first chunk, `part`) say of
  ## its unit, and of the survey's datum and projection.
  heads.add SurveyHead(file: JoinFile(path: path, kind: jkSps), done: true,
    head: headUnitOf(part.gridUnit))
  for h in part.headers:
    let data = h.data.strip.strip(leading = false, chars = {';'}).strip
    if h.code in NotedHeaders and data.len > 0 and data != "N/A":
      let note = "H" & h.code & " " & h.description.strip & ": " & data
      if note notin notes: notes.add note # (every file of a survey says it)

proc readHead(spec: SurveyFileSpec): SpsFile =
  ## The records of the first `HeadBytes` of SPS file `spec.path` (its header
  ## records), up to its last line end there.
  let path = spec.path
  var f: File
  let info = checkedOpen(path, f)
  var head = newString(int(min(info.size, HeadBytes)))
  var got = 0
  try:
    if head.len > 0: got = fs.readBuffer(f, path, addr head[0], head.len)
  finally:
    close(f)
  head.setLen got
  if got < info.size: head.setLen cutAt(head, tlLines)
  {.cast(gcsafe).}:
    result = spec.forHead.readSurvey(head).sps

proc postLayer(layer: sink SurveyLayer; ctx: JobContext; to: Poster) =
  ## A survey file's layer made by the import, with its map's levels, posted.
  var l = layer
  l.placed.discardFlaggedInput()
  l.withLevels()
  clearCycleRoots()
  to.post Msg(job: ctx.id, kind: mkSurvey, layer: move l)

proc checkX(first: var string; path: string; supplied: bool) =
  let problem = first.noteX(path, supplied)
  if problem.len > 0:
    # endJoin reports this once. A per-file retry would accept half the request.
    raise newException(RefusedJobError, problem)

type
  ReusedRelations* = object
    ## A map layer's relations borrowed for a rematch. The caller keeps the layer's
    ## geometry alive until the job ends.
    geometry*: ptr SurveyGeometry
    suppliesX*: bool ## Whether the layer supplied X records before line mapping.

proc joinReadWork*(file: ptr SeismicFile; session: SessionId; files: seq[JoinFile];
    request: SurveyRequest; opts: JoinOptions; to: Poster; layers: seq[bool] = @[];
    reuse: seq[ReusedRelations] = @[]; places: seq[FilePlace] = @[];
    direct = true): JobWork {.jobMaker.} =
  ## The work of the first job of a join: reads `files`, each as `request`'s
  ## description in the same place says (SPS with parseSEG's
  ## `addSps` a chunk at a time, SEG P1 with `addP1`) into one geometry with
  ## `opts`' line names, trailing digits and
  ## components, skipping incomplete SPS points and X/O records and logging each file's
  ## problems. It works out what
  ## joining it to open file `session` (`file`) does (`planJoin`), and posts
  ## both (`mkJoining`). It reads the file's keys only: submitted with the
  ## file in `reads`, while readers go on reading it. Progress and a cancel
  ## between chunks.
  ##
  ## Each point file is placed into `places` (one `FilePlace` a file, as a map
  ## load's; a shorter list draws the rest as stored) before its points are added,
  ## through the same seam (`resolvedPlace`, `newPlacing`, `place`, `finish`). A
  ## latitude and longitude file that names no datum is refused then, before a trace is
  ## matched: the files after it are only checked for the same, every refused one is
  ## posted (`mkWantsCrs`) and one refusal names them all, so that one system is chosen
  ## for all of them (`noDatumWords`). SPS placement starts at the first retained point,
  ## so a file of relations alone needs no conversion. A direct import
  ## (`direct`) formats the flagged-station tables before posting the result and
  ## leaves unreadable files out of the match, each posted when its check or read fails
  ## (`mkUnreadSurvey`). File formats are checked before reading records. Explicit SPS columns
  ## or a record kind let the SPS reader handle an unrecognised prefix. A rematch
  ## still needs the whole set. A second file supplying X records, including
  ## reused or unmapped records, fails the whole import as soon as the first
  ## conflicting part is read, before its layer is built.
  ## The posted reports keep the short names and any formatted table.
  ##
  ## A failed read can leave part of a file in the geometry. In that case the
  ## remaining files are matched from scratch. The file whose `layers` entry is
  ## true has its map layer made from the same records and posted
  ## (`mkSurvey`) as soon as it is read, so the map shows the points while
  ## the rest is read. With `SharedRelations` (and one component a station)
  ## the relation records are kept apart from the stations: those of a
  ## relation file the map has loaded already (`reuse`, its layer's, read
  ## where they are and kept alive by the caller until the join ends) are
  ## not read again, and those read here are its new layer's own, posted
  ## with the plan (`mkJoining.relations`, after the layer): one copy in
  ## memory, which the map and the join share. Two relation files are read
  ## once more into one geometry for the join.
  proc readSelected(ctx: JobContext; selected: seq[int]; reading: var int) {.gcsafe.} =
    var g = new SurveyGeometry
    var names, unresolved, notes: seq[string] = @[]
    var heads: seq[SurveyHead] = @[] # what each file says of its unit, read here
    var unresolvedRecords = 0
    var plan: JoinPlan
    let share = SharedRelations and not opts.multiComponent
    # Where the relation records are, per file that has some (with `share`):
    # a loaded layer's (`held`), or those read here (`own`, the new layer's
    # when it makes one: `layer` is then its index in `kept`).
    type Source = tuple[file: int; held: ptr SurveyGeometry; own: ref SurveyGeometry;
      layer: int]
    var xPath = ""
    var sources: seq[Source] = @[]
    var kept: seq[SurveyLayer] = @[] # layers whose relations may be the join's: posted last
    var keptFor: seq[int] = @[]
    var rel: ref SurveyGeometry = nil # the join's relation records, when kept apart
    var relHeld: ptr SurveyGeometry = nil
    var reusedAt = -1
    var reports: seq[tuple[name, path: string; report: CoordReport]] = @[]
    {.cast(gcsafe).}:
      g[] = initSurveyGeometry()
      g.trailingDigits = opts.trailingDigits
      g.multiComponent = opts.multiComponent
      for ln in opts.lineNames: g[].mapLine(ln.name, ln.line)
      var taken = 0 # of `g.log`: what parseSEG's join said, file by file
      var needCrs: seq[string] = @[] # the files refused for want of a system, every one
      template sayJoin(p: var Problems; said: DiagLog; start: int) =
        # parseSEG's join's own words, but for the text line names, said once
        # for all (`whyUnmatched`)
        var told: DiagLog
        for k in start ..< said.len:
          if "has no mapping" notin said[k].msg: told.add said[k]
        p.take(told)
      # Check every path and survey format before parsing any of the selected files.
      var kinds = newSeq[FileKind](files.len)
      for i in selected:
        reading = i
        let jf = files[i]
        var info: FileInfo
        try: info = fs.getFileInfo(jf.path)
        except OSError: raise newException(IOError, "there is no file " & jf.path)
        if info.kind notin {pcFile, pcLinkToFile} or info.isSpecial:
          raise newException(IOError, jf.path.extractFilename &
            " is not a regular file (a named pipe, a device)")
        var opened: bool
        kinds[i] = sniff(jf.path, opened).withSpsOverride(request.files[i].choices)
        let name = jf.path.extractFilename
        if not opened: raise newException(IOError, name & " cannot be read")
        if not kinds[i].isSurvey: refuseNonSurvey(name)
      for i in selected:
        reading = i
        let jf = files[i]
        let spec = request.files[i]
        let name = jf.path.extractFilename
        names.add name
        let wantLayer = i < layers.len and layers[i]
        var p = Problems(to: to, job: ctx.id, name: name)
        ctx.setPhase "reading " & name & (if files.len > 1: " (" & $(i + 1) & " of " &
          $files.len & ")" else: "")
        let sniffed = kinds[i]
        let kind = sniffed.joinKind
        if needCrs.len > 0:
          # A file wants a system: the rest are only checked for the same, so that one system
          # is chosen for all of them; nothing more is read into the join.
          let input = spec.forMap(sniffed)
          let angles = kind == jkP1 and
            input.readSurvey(readWhole(jf.path, ctx, "SEG P1 files")[1]).p1.anglesOnly
          if wantsCrs(input, kind, placeAt(places, i, name), angles, ctx):
            needCrs.add jf.path
        else:
          try:
            case kind
            of jkSps:
              if share and i < reuse.len and not reuse[i].geometry.isNil:
                # On the map already, as it is now: its relations are used where
                # they are, its headers read for their unit.
                readHead(spec).noteHeaders(jf.path, heads, notes)
                xPath.checkX(jf.path, reuse[i].suppliesX)
                sources.add (i, reuse[i].geometry, nil, -1)
              else:
                let fp = placeAt(places, i, name)
                var placement = SpsPlacement()
                var f: File
                let info = checkedOpen(jf.path, f)
                let domain = xRecordDomain(jf.path)
                var b = builderFor(jf.path, sniffed, info, opts)
                var own: ref SurveyGeometry = nil # the relations read here, with `share`
                var first = true
                try:
                  eachSpsPart(spec.forMap(sniffed), f, info.size, ctx, p, proc (part: var SpsFile) =
                    xPath.checkX(jf.path, part.suppliesX(domain))
                    placement.place(part, jf.path, fp)
                    if first:
                      first = false
                      part.noteHeaders(jf.path, heads, notes)
                      if part.relations.len * 2 > part.order.len: # an X file: room for its records
                        let n = relationsIn(info.size)
                        if wantLayer: b.reserveRelations(n, domain)
                        if not share: g[].reserveIn(n, domain)
                        elif not wantLayer:
                          own = newRelations(opts)
                          own[].reserveIn(n, domain)
                    lineNamesOf(part, g[], unresolved, unresolvedRecords)
                    if wantLayer:
                      for q in part.points:
                        b.addPoint(roleOf(q.kind), b.lineOf(q.lineName, q.line), q.point,
                          pointIndex(q.index), q.easting, q.northing, q.elevation, q.code)
                    if not share:
                      if wantLayer: b.addRelations(part)
                      g[].addSps(part, domain)
                    else:
                      g[].pointsOnly(part)
                      if part.relations.len > 0:
                        if wantLayer: b.addRelations(part)
                        else:
                          if own.isNil: own = newRelations(opts)
                          own[].relationsOnly(part, domain))
                finally:
                  close(f)
                var report = CoordReport()
                if placement.started:
                  report = placement.placing.finish()
                  reports.add (name, jf.path, report)
                if wantLayer:
                  p.sayJoin(b.relationsLog, 0)
                  var layer = b.finishSps()
                  layer.spsChoices = spec.choices
                  if placement.started:
                    layer.placed = report
                    layer.keepHeadCrs(placement.fp)
                  else:
                    layer.keepHeadOf(jf.path, jkSps)
                  if share and layer.relationRuns > 0:
                    sources.add (i, nil, layer.relations, kept.len)
                    kept.add move layer
                    keptFor.add i
                  else:
                    ctx.setPhase "preparing the map: " & name
                    postLayer(move layer, ctx, to)
                elif not own.isNil:
                  p.sayJoin(own[].log, 0)
                  sources.add (i, nil, own, -1)
            of jkP1:
              let (info, text) = readWhole(jf.path, ctx, "SEG P1 files")
              heads.add SurveyHead(file: JoinFile(path: jf.path, kind: jkP1), done: true,
                head: headUnitOf(text.headOf, jkP1, whole = text.len <= HeadBytes))
              var fp = placeAt(places, i, name)
              var pf = spec.forMap(fkP1).readSurvey(text).p1
              p.take(pf.log, 0)
              fp = resolvedPlace(jf.path, jkP1, fp, pf.anglesOnly)
              var placing = newPlacing(fp)
              placing.place(pf)
              if fp.latLon and fp.target.isNone: # drawn as the file gives them: degrees
                for lf in pf.files.mitems:
                  for r in lf.records.mitems:
                    r.easting = r.longitude
                    r.northing = r.latitude
              for lf in pf.files:
                for r in lf.records:
                  let numeric = p1Number(r.lineName)
                  if not r.lineName.isEmptyOrWhitespace and numeric.isNaN and
                      g[].resolveLine(r.lineName, NaN).isNone:
                    inc unresolvedRecords
                    if unresolved.len < 5 and r.lineName.strip notin unresolved:
                      unresolved.add r.lineName.strip
              g[].addP1(pf)
              let report = placing.finish()
              reports.add (name, jf.path, report)
              if wantLayer:
                ctx.setPhase "preparing the map: " & name
                var layer = p1Layer(jf.path, sniffed, info, pf, opts)
                layer.placed = report
                layer.keepHeadCrs fp
                postLayer(move layer, ctx, to)
          except CoordError as e:
            if not refusedForCrs(e.msg, name): raise
            needCrs.add jf.path
        p.sayJoin(g[].log, taken)
        taken = g[].log.len
        p.finish()
      reading = -1
      if needCrs.len > 0:
        var names: seq[string] = @[]
        for path in needCrs: names.add path.extractFilename
        to.post Msg(job: ctx.id, kind: mkWantsCrs, wantsCrs: needCrs)
        raise newException(CoordError, noDatumWords(names, joined = true))
      # The stations given with several point codes, said once for the join.
      var codes = Problems(to: to, job: ctx.id, name: "point codes")
      codes.take(g[].pointCodeWarnings)
      codes.finish()
      # The join's relations: the one file's where they are, or every
      # relation file's read once more into one geometry.
      if sources.len == 1:
        if sources[0].held.isNil: rel = sources[0].own
        else: (relHeld, reusedAt) = (sources[0].held, sources[0].file)
      elif sources.len > 1:
        rel = newRelations(opts)
        for s in sources:
          reading = s.file
          let path = files[s.file].path
          ctx.setPhase "reading the relations of " & path.extractFilename & " again"
          var f: File
          let info = checkedOpen(path, f)
          var quiet = Problems(to: to, job: ctx.id, name: path.extractFilename,
            told: MaxProblems) # (said already)
          try:
            let spec = request.files[s.file].forMap(fkSps)
            eachSpsPart(spec, f, info.size, ctx, quiet, proc (part: var SpsFile) =
              rel[].relationsOnly(part, xRecordDomain(path)))
          finally:
            close(f)
        reading = -1
      let relations = if not relHeld.isNil: relHeld elif not rel.isNil: addr rel[] else: addr g[]
      ctx.setPhase "matching the traces"
      plan = planJoin(file, g[], relations[], opts, proc (done, total: int): bool =
        ctx.progress(done, total))
    if plan.traces != file[].len: raise newException(JobCancelledError, "cancelled")
    var survey = if relHeld.isNil and rel.isNil: surveyOf(g[], names)
                 elif relHeld.isNil: surveyOf(g[], names, addr rel[])
                 else: surveyOf(g[], names, relHeld)
    (survey.unresolved, survey.unresolvedRecords, survey.notes) =
      (unresolved, unresolvedRecords, notes)
    survey.heads = move heads
    for c in reports.mitems:
      if direct: c.report.buildFlaggedStationTable(c.path.extractFilename)
      c.report.discardFlaggedInput()
    survey.coords = move reports
    # The layers that hold the join's relations go with it, the last thing
    # this job does with them (the UI thread shares them from here on).
    for k in 0 ..< kept.len:
      ctx.setPhase "preparing the map: " & files[keptFor[k]].path.extractFilename
      postLayer(move kept[k], ctx, to)
    discard ctx.progress(1, 1)
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkJoining, planSession: session, geometry: move g,
      relations: move rel, reusedAt: reusedAt, plan: move plan, joinSurvey: move survey)

  result = proc (ctx: JobContext) {.gcsafe.} =
    var selected = newSeq[int](files.len)
    for i in 0 ..< files.len: selected[i] = i
    while true:
      var reading = -1
      try:
        readSelected(ctx, selected, reading)
        return
      except IOError, OSError:
        # Only an individual survey read can be left out of a direct import. It is
        # posted now, so that the import learns of it whatever ends the job later
        # (a placement refused, a cancel). The last file is left out too: raising
        # would end the job before the import could take that file's older layer off
        # the map.
        if not direct or reading < 0: raise
        let path = files[reading].path
        let reason = getCurrentExceptionMsg()
        to.refuseLoad(ctx.id, path, reason)
        to.post Msg(job: ctx.id, kind: mkUnreadSurvey,
          unreadSurvey: SurveyReadProblem(path: path, reason: reason))
        selected.delete(selected.find(reading))
        if selected.len == 0:
          clearCycleRoots()
          to.post Msg(job: ctx.id, kind: mkJoining, planSession: session, reusedAt: -1)
          return
        ctx.checkCancelled()

proc applyJoin*(file: ptr SeismicFile; g, relations: ptr SurveyGeometry; replace: bool;
    moves: StationMoves; bases: seq[ReceiverBase]; stats: var JoinStats;
    posted: var seq[ReceiverBase]): tuple[changed, moved: int] =
  ## Joins `g` (its relation records those of `relations` when given) to
  ## `file`'s keys in memory, replacing the headers' coordinates when
  ## `replace`, then applies `moves` over that. `bases` are put back first.
  ## With `g` nil only the moves apply.
  ## `posted` gets the receiver fields the moves replaced. The one step the
  ## join's job (`joinApplyWork`) and a batch write (`joinOwnFile`) share;
  ## it never writes the file.
  if bases.len > 0:
    var scratch: seq[ReceiverBase] = bases
    result.moved = file[].applyFileMoves(StationMoves(), scratch)
  result.changed = if g.isNil: 0
                   elif relations.isNil: file[].applySurvey(g[], stats, replace)
                   else:
                     when SharedRelations: file[].applySurvey(g[], relations[], stats, replace)
                     else: file[].applySurvey(g[], stats, replace)
  if moves.len > 0:
    var next: seq[ReceiverBase] = @[]
    result.moved = file[].applyFileMoves(moves, next)
    posted = next

type OwnJoin* = object
  ## What `joinOwnFile` did to one file.
  traces*: int              ## traces in the file
  matched*: int             ## seismic traces the survey placed (source and receiver both)
  changed*: int             ## traces the survey changed
  moved*: int               ## traces the station moves changed
  bases*: seq[ReceiverBase] ## the receiver fields the moves replaced, by trace

proc joinOwnFile*(file: ptr SeismicFile; g: ptr SurveyGeometry; opts: JoinOptions;
    moves: StationMoves; progress: proc (done, total: int): bool): OwnJoin =
  ## Joins the project's survey `g` (nil: none) to `file`, which this thread
  ## holds alone, as the project's own join does for an open file (`planJoin`
  ## for what to replace, then `applyJoin`), and applies `moves`; the join is
  ## worked out for this file's own traces. A file the survey does not match
  ## keeps its own positions (`matched` is 0). Keys are read first when the
  ## file has none. Never writes the file.
  result.traces = file[].len
  var replace = false
  if not g.isNil:
    let plan = planJoin(file, g[], opts, progress)
    if plan.traces != result.traces: raise newException(JobCancelledError, "cancelled")
    result.matched = plan.matched
    replace = plan.replace
    if plan.changes == 0 and moves.len == 0: return
  elif moves.len == 0: return
  var stats: JoinStats
  (result.changed, result.moved) = file.applyJoin(g, nil, replace, moves, @[], stats,
    result.bases)

proc joinApplyWork*(file: ptr SeismicFile; path: string; session: SessionId;
    g: ptr SurveyGeometry; replace: bool; holds: HoldRelease; to: Poster;
    relations: ptr SurveyGeometry = nil; moves: StationMoves = StationMoves();
    bases: seq[ReceiverBase] = @[]; base: int; kind: FileKind;
    taken: ptr RecordedPositions): JobWork {.jobMaker.} =
  ## The work of the second job of a join: joins `g` (its relation records
  ## those of `relations` when given: `SharedRelations`) to open file
  ## `session` (`file`, at `path`) in memory with parseSEG's `applySurvey`,
  ## replacing the headers' coordinates when `replace`, then applies `moves`
  ## over that (`applyFileMoves`), and posts what it did (`mkJoined`).
  ## `bases` are receiver fields a previous move replaced; they are put back
  ## before the survey is applied, so the survey writes over the header
  ## position and the moves win after it. Submitted with the file in
  ## `exclusive`, so it starts only once no job reads the file and no reader
  ## holds it; it says how many holds it found (none), and refuses to join
  ## when there are any. A cancel that comes before it joins stops it; the
  ## join itself is one step, which no cancel stops (`commit`): a join
  ## abandoned halfway would be said cancelled while it still changed the keys.
  ## The file's traces layer (of kind `kind`, its trace 0 survey-wide trace `base`) changes in
  ## that step too and rides in `mkJoined`: made again when the join changed which stations
  ## the traces name (`stationLinks`), with the header positions of `taken`, the layer the
  ## file has, kept alive by the caller until the job ends. Without `taken` (the file has no
  ## layer) the positions are those of the keys before the join, while nothing has changed
  ## them since the open. The step reads no file: a file without a layer whose keys were
  ## changed before is posted none.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    let held = holds.held(path)
    if held > 0:
      raise newException(IOError, "a reader still reads the file, so its traces were not " &
        "matched")
    var first = SurveyLayer() # of a file without a layer, for the positions its keys still hold
    if taken.isNil and not file[].index.joined:
      first = traceLayer(file, path, kind, session, base, nil, ctx, committed = false)
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    ctx.setPhase "matching" # the step: `g` and the file's keys are read and changed from here
    var stats: JoinStats
    var (changed, revision) = (0, 0)
    var moveChanged = 0
    let before = stationLinks(file[].index.keys)
    var postedBases: seq[ReceiverBase] = @[]
    {.cast(gcsafe).}:
      (changed, moveChanged) = file.applyJoin(g, relations, replace, moves, bases,
        stats, postedBases)
      revision = file[].keysRevision
    let positions = if first.recorded.isNil: taken else: addr first.recorded[]
    var layer = SurveyLayer()
    if not positions.isNil and (taken.isNil or before != stationLinks(file[].index.keys)):
      layer = traceLayer(file, path, kind, session, base, positions, ctx, committed = true)
    discard ctx.progress(1, 1)
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkJoined, joinedSession: session, stats: stats,
      changed: changed, joinedRevision: revision, joinedLayer: move layer, heldAtJoin: held,
      joinedBases: postedBases,
      joinedMoves: moveChanged)

proc movesApplyWork*(file: ptr SeismicFile; path: string; session: SessionId;
    moves: StationMoves; bases: seq[ReceiverBase]; holds: HoldRelease; to: Poster;
    offsetScale: seq[float64] = @[]): JobWork {.jobMaker.} =
  ## Applies `moves` to open file `session` (`file`, at `path`) in memory and
  ## posts what changed (`mkMoves`). `bases` are the receiver fields a
  ## previous apply replaced; they are put back first, so a move taken out of
  ## the list restores the header position. Submitted with the file in
  ## `exclusive`. Never writes the file. A cancel before it applies stops it;
  ## once committed, the apply is one step. `offsetScale` is `applyFileMoves`'.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.checkCancelled()
    let held = holds.held(path)
    if held > 0:
      raise newException(IOError, "a reader still reads the file, so its station moves were not " &
        "applied")
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    ctx.setPhase "applying station moves"
    var changed = 0
    var revision = 0
    var posted: seq[ReceiverBase] = @[]
    {.cast(gcsafe).}:
      var kept: seq[ReceiverBase] = bases
      changed = file[].applyFileMoves(moves, kept, offsetScale)
      revision = file[].keysRevision
      posted = kept
    discard ctx.progress(1, 1)
    to.post Msg(job: ctx.id, kind: mkMoves, movedSession: session, movedCount: changed,
      movedRevision: revision, movedBases: posted)

proc readGeometry*(request: SurveyRequest; places: openArray[FilePlace];
    ctx: JobContext; to: Poster): SurveyGeometry =
  ## Rereads the survey files into one parseSEG geometry on a job, using each file's
  ## SPS choices in `request`. Explicit SPS columns or a record kind let the SPS
  ## reader handle an unrecognised prefix. Incomplete SPS points and X/O records are skipped.
  ## SPS is read a chunk at a time with `addSps`, each file's X records in the
  ## domain its name gives. SEG P1 is read whole with `addP1`. Each file is placed into the
  ## project's system through `places` (one `FilePlace` a file, as a map load's;
  ## a shorter list draws the rest as stored). A file that cannot be placed is
  ## left out, with what was read of it before its first point, and refused in the map
  ## load's words; the others are read.
  ## Quietly: they were loaded, and what is wrong with them was said then. A
  ## file that is no longer a survey file, or cannot be read, raises `IOError`;
  ## `JobCancelledError` at a cancel. Worker-only.
  assertWorkerThread()
  result = initSurveyGeometry()
  var remaining = toSeq(0..<request.files.len)
  var at = 0
  while at < remaining.len:
    let i = remaining[at]
    let input = request.files[i]
    let path = input.path
    # Quiet: told as many problems as are told, so none is posted again.
    var p = Problems(to: to, job: ctx.id, name: path.extractFilename, told: MaxProblems)
    ctx.setPhase "reading " & p.name
    let kind = sniff(path).withSpsOverride(input.choices)
    var fp = if i < places.len: places[i] else: FilePlace()
    if fp.name.len == 0: fp.name = p.name
    try:
      {.cast(gcsafe).}:
        if kind == fkP1:
          let (_, text) = readWhole(path, ctx, "SEG P1 files")
          var file = input.forMap(kind).readSurvey(text).p1
          let resolved = resolvedPlace(path, jkP1, fp, file.anglesOnly)
          var placing = newPlacing(resolved)
          placing.place(file)
          if resolved.latLon and resolved.target.isNone:
            for lf in file.files.mitems:
              for r in lf.records.mitems:
                r.easting = r.longitude
                r.northing = r.latitude
          discard placing.finish()
          result.addP1(file)
        elif kind.isSurvey:
          var f: File
          let info = checkedOpen(path, f)
          let domain = xRecordDomain(path)
          var g = addr result
          var placement = SpsPlacement()
          try:
            eachSpsPart(input.forMap(kind), f, info.size, ctx, p, proc (part: var SpsFile) =
              placement.place(part, path, fp)
              g[].addSps(part, domain))
            if placement.started: discard placement.placing.finish()
          finally:
            close(f)
        else:
          raise newException(IOError, p.name & " is no longer an SPS or SEG P1 file")
      inc at
    except CoordError as e:
      refuseLoad(to, ctx.id, path, e.msg)
      # Earlier chunks of this file may already have contributed relations. Rebuild
      # without the refused file, keeping the order and the original placement indices.
      remaining.delete(at)
      result = initSurveyGeometry()
      at = 0
