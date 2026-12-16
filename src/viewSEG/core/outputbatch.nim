## Writes many files of one folder as SEG-Y or SEG-D, one file at a time.
## A background job (`outputBatchWork`): each source is opened the way the
## application opens it by kind, or taken from the caller when that file is
## already open, and written by the same writer as one file (`writeOutput`).
## A vibrator signature file that is not already open is decoded in memory
## (`openSignature`) and dropped after the write. A `.vib` is given the `.dat`
## of its sweep: the pair the caller passed (`BatchItem.pair`, the Files list's),
## else the pair a listing of the source folder would make. An open `.vib` whose
## controller is not known yet takes that pair for its name and a SEG-D write;
## its samples are not decoded again. A `.vib` with no `.dat` has no controller.
## The source is never modified. A file that cannot be written, or a signature file that cannot
## be decoded, is recorded and the batch goes on. A destination folder that
## is the source folder, inside it, or holding it, is refused before anything
## is written. A file already open is written as the session holds it: its
## join to the project's survey and the project's station moves are in its
## keys. A file this job opens takes the same, from `BatchAsk.project`
## (`joinOwnFile`, shared with the project's join): the join is worked out
## for that file's own traces, and the result says what was joined or moved.
## A file the survey does not cover is written with its own positions, and
## the result says so. With no `project` set, or when the window keeps the
## file's own positions, the batch wrote the file's own positions and says so.
##
## When `correlate` is on, a stored sweep is loaded once on this job's thread,
## the same way the Correlate button loads a sweep, and passed to every seismic
## file. A pilot reference is not loaded by the job: each file's records are read
## for their own pilot as that file is written, and a record without that
## auxiliary trace fails the file. A signature file in that batch is written as today, and
## the result says so. A file the correlation refuses fails alone; the batch goes on.
##
## Submit it with `outputBatchSpec`. That spec does not touch the file
## system, so the UI thread may build it. With no pattern the paths it
## lists are the strings given here. With a pattern the exclusive resource
## is the destination folder made absolute and normalised, without resolving
## links. `refuseOutputRoot` does read the file system (the destination's
## own links, and the nearest existing ancestor when it is not there yet),
## so a window calls it on a job, and this job calls it before the first
## write. When `pattern` has parts, each file's leaf is that pattern
## rendered after the open; the destination folder is then the job's
## exclusive resource, because the leaf is not known before the open. No
## parts: the names are as before.

import std/[math, options, os, sequtils, sets, strutils, tables, times]
import parseSEG
import parseSEG/model/traceindex
import edits, filejobs, filekinds, filememory, filesystem, identity, jobs,
  join, outputjobs, outputnames, outputnamevalues, references, session, signatures,
  sigtypes, stationmoves, surveyjobs, sweepinfo, sweeppairs, threads, tracerules, vendormaps
import records/[queries, storeprotocol, storethread]

const
  BatchScale = 1_000_000 ## one file's share of the job's progress
  BatchOwnPositions* = "The batch wrote the file's own positions."
    ## A file this job opened itself was not joined and took no station move.
  BatchJoinedBoth* = "The batch joined the project's survey and applied its station moves to " &
    "the file."
  BatchJoinedSurvey* = "The batch joined the project's survey to the file."
  BatchJoinedMoves* = "The batch applied the project's station moves to the file."
    ## What a file this job opened took, as an open file does.
  BatchSurveyLoading* = "The project's survey was not loaded yet, so it was not joined to " &
    "the file."
  BatchRulesOnOwnStations* = "The project's survey was not loaded yet: the project's rules " &
    "were matched on the file's own stations."
  BatchSurveyNotCovered* = "The project's survey does not cover this file: its own positions " &
    "were written."
    ## The survey matched no trace of a file this job opened.
  SignatureUncorrelated* = "A signature file is written uncorrelated."
    ## A signature file in a correlated batch is written as it is today.

type
  BatchItem* = object
    ## One file of the folder.
    source*: string
      ## absolute path
    relative*: string
      ## path relative to the source root, sub folders kept
    pair*: SignaturePair
      ## The `.dat` of this `.vib`, as the Files list knows it. Empty: the batch pairs the
      ## source folder itself, by the same rule. A `.dat` and any other file ignore it.

  BatchOutcome* = enum
    ## What happened to one file. `$` is the word.
    boWritten = "written"
    boSkipped = "skipped"
    boFailed = "failed"

  BatchItemResult* = object
    ## One file's outcome.
    relative*: string
    destination*: string
    outcome*: BatchOutcome
    writtenTraces*: int
    droppedTraces*: int
    lines*: seq[string] ## the writer's diagnostics, and notes about saved edits
    why*: string        ## a sentence when this file was not written; "" when it was

  BatchProject* = object
    ## What a file this job opens takes, as an open file does. `survey` is the
    ## project's geometry, kept alive by the caller until the job ends (nil:
    ## no survey); `moves` the project's station moves.
    survey*: ptr SurveyGeometry
    options*: JoinOptions
    moves*: StationMoves
    tableOnly*: bool
      ## the survey is CSV tables: joined by the table alone, as the session does
    loading*: bool
      ## the project has a survey that was not ready when the batch began

  BatchAsk* = object
    ## What to write. `options` is the one set every file is written with,
    ## the same `OutputOptions` `outputWork` takes, including `processing`.
    root*: string
    items*: seq[BatchItem]
    destRoot*: string
    options*: OutputOptions
    mirrorFolders*: bool
      ## true: `destRoot / relative` with the new extension, creating sub
      ## folders. false: every file in `destRoot`; a second file that would
      ## take a name already used is a failure of that file, not an overwrite.
    project*: BatchProject
      ## The project's survey join and station moves for files opened here.
      ## Not used with `options.writeSessionPositions` off.
    pattern*: OutputPattern
      ## How each file is named. No parts: today's names, including a kept
      ## source extension when signature files would share one name.
    correlate*: BatchCorrelate
      ## Off unless the window asked to correlate. A stored sweep is loaded
      ## once and passed to every seismic file; a pilot reference is read
      ## from each file's records as that file is written.

  BatchCorrelate* = object
    ## A reference the job loads once. `on` false: every file is written as today.
    ## An archive sweep, loaded once, or a pilot rule: a trace of each record,
    ## found in each file written.
    on*: bool
    name*: string
      ## The reference's name for the run summary and the SEG-Y text header. "" when `on` is false.
    path*: string
      ## The archive sweep's SEG-Y.
    pilot*: Option[PilotRule]
      ## Set: no sweep is loaded; each file's records take their own pilot.
    why*: string
      ## Set when the reference is already known to be unusable.
    projectMarks*: seq[AuxMarkEntry]
      ## The project's auxiliary positions marked for correlation; each file's own
      ## marks (its saved edits) win over them.

  BatchResult* = object
    ## What the batch did. `reason` is set when the batch itself was refused,
    ## before any file was written. Read it after the job is no longer running.
    items*: seq[BatchItemResult]
    written*: int
    skipped*: int
    failed*: int
    writtenTraces*: int
    droppedTraces*: int
    cancelled*: bool
    reason*: string
    correlatedWith*: string
      ## The reference's name when this batch was asked to correlate; "" otherwise.
    referenceLoads*: int
      ## How many times this batch loaded the reference. One when correlating.

  BatchSinkObj* {.acyclic.} = object of RootObj
    ## Filled when the job ends, including when it fails or is cancelled, on the job
    ## thread through its address: the submitter keeps the sink alive until that job's
    ## work is back (`holdRef`), and the work holds no `ref` of it. It holds no `ref`, so
    ## it is `{.acyclic.}`: ORC never walks one while the job writes it.
    result*: BatchResult
  BatchSink* = ref BatchSinkObj

  OpenFile* = tuple[path: string; file: ptr SeismicFile; edits: FileEdits;
    signature: SignatureFacts]
    ## A file already open in the program: its path, the open file, the edits
    ## to write, and its signature facts (empty for any other file). Used only
    ## when `path` is that item's `source`.

  Plan = object
    dest: string
    why: string
    note: string

func extOf(format: OutputFormat): string =
  if format == ofSegy: ".sgy" else: ".sgd"

func withSep(path: string): string =
  result = newStringOfCap(path.len)
  for c in path:
    if c == AltSep: result.add DirSep
    else: result.add c

func destKey(path: string): string =
  when defined(windows): path.toLowerAscii
  else: path

func stringInside(path, folder: string): bool =
  ## Whether `path` lies inside `folder`, by the strings only.
  if folder.len == 0: return false
  let prefix = if folder.endsWith(DirSep): folder else: folder & DirSep
  when defined(windows): path.toLowerAscii.startsWith(prefix.toLowerAscii)
  else: path.startsWith(prefix)

proc planDest(destRoot, relative: string; mirror: bool; format: OutputFormat;
    keepExt = false): Plan =
  ## The destination of one relative path, or why it cannot be written.
  ## Strings only: no file system. `keepExt` appends the output extension
  ## and leaves the source extension in the name.
  if relative.len == 0: return Plan(why: "No relative path was given.")
  if isAbsolute(relative): return Plan(why: "The relative path is absolute.")
  let rel = withSep(relative)
  for part in rel.split({DirSep}):
    if part == "..":
      return Plan(why: "The relative path leaves the destination folder.")
  let leaf = if mirror: rel else: rel.extractFilename
  let name = leaf.extractFilename
  if name.len == 0 or name == "." or name == "..":
    return Plan(why: "The relative path leaves the destination folder.")
  if destRoot.len == 0: return Plan(why: "No destination folder was given.")
  let dest = if keepExt: destRoot / (leaf & extOf(format))
             else: changeFileExt(destRoot / leaf, extOf(format))
  if not stringInside(normalizedPath(dest), normalizedPath(destRoot)):
    return Plan(why: "The relative path leaves the destination folder.")
  Plan(dest: dest)

func isSignature(kinds: openArray[FileKind]; i: int): bool =
  ## Whether item `i` is a signature file. A missing kind is not one.
  i < kinds.len and kinds[i] in SignatureFileKinds

func patternOn(ask: BatchAsk): bool {.inline.} =
  ## A chosen pattern. No parts keeps today's names.
  ask.pattern.parts.len > 0

proc planned(ask: BatchAsk; kinds: openArray[FileKind]): seq[Plan] =
  ## Each item's destination. A second item that lands on a name already
  ## taken fails with a sentence; the first keeps the name. When two or more
  ## signature files would land on one name, those files keep the source
  ## extension, so they are not written as one file. A file that is not a
  ## signature file keeps the replaced extension. `kinds[i]` is item i's
  ## kind, told from its first bytes; a shorter `kinds` means the kind is
  ## not known yet (no file is read here). The sentence is attached only
  ## when that item's name actually changed. Strings only.
  result = newSeq[Plan](ask.items.len)
  var byDest = initTable[string, seq[int]]()
  for i, item in ask.items:
    let plan = planDest(ask.destRoot, item.relative, ask.mirrorFolders,
      ask.options.format)
    result[i] = plan
    if plan.why.len > 0 or plan.dest.len == 0:
      if result[i].why.len == 0: result[i].why = "No destination was given."
    else:
      let key = destKey(plan.dest)
      var row = byDest.getOrDefault(key)
      row.add i
      byDest[key] = row
  if not patternOn(ask):
    for _, idxs in byDest.pairs:
      var sigs = 0
      for i in idxs:
        if isSignature(kinds, i): inc sigs
      if sigs >= 2:
        for i in idxs:
          if isSignature(kinds, i):
            let before = result[i].dest
            var plan = planDest(ask.destRoot, ask.items[i].relative,
              ask.mirrorFolders, ask.options.format, keepExt = true)
            if plan.why.len == 0 and plan.dest.len > 0:
              if plan.dest != before:
                plan.note = "The source extension was kept in the name so two " &
                  "signature files are not written as one file."
            elif plan.why.len == 0:
              plan.why = "No destination was given."
            result[i] = plan
    var owner = initTable[string, string]()
    for i, item in ask.items:
      if result[i].why.len == 0 and result[i].dest.len > 0:
        let key = destKey(result[i].dest)
        if owner.hasKey(key):
          result[i] = Plan(dest: result[i].dest, why: result[i].dest.extractFilename &
            " is already the output of " & owner[key] & ".")
        else:
          owner[key] = item.relative

proc exclusiveFolder(path: string): string =
  ## The folder a patterned job locks: `absolutePath` then `normalizedPath`,
  ## so a trailing separator and `.` are not a second lock. Does not resolve
  ## links and does not touch the disk.
  if path.len == 0: return ""
  try:
    absolutePath(path).normalizedPath
  except OSError, ValueError:
    path.normalizedPath

proc outputBatchSpec*(ask: BatchAsk): JobSpec =
  ## The job that writes `ask`: background, reading each source, needing
  ## each planned destination to itself. Does not touch the file system,
  ## so no kind is known and a kept extension is not in these names; the
  ## job plans again from each file's first bytes. An open file passed to
  ## the job must use that item's `source` as its path, so `reads` keeps a
  ## close from taking it. When a pattern is set, the rendered leaf is not
  ## known until the file is opened, so the exclusive resource is the
  ## destination folder as an absolute, normalised path (no link resolution,
  ## no disk read). A taken or existing leaf is still refused before that
  ## file is written.
  var reads: seq[string] = @[]
  var exclusive: seq[string] = @[]
  for item in ask.items:
    if item.source.len > 0: reads.add item.source
  if patternOn(ask):
    let folder = exclusiveFolder(ask.destRoot)
    if folder.len > 0: exclusive.add folder
  else:
    var seen = initHashSet[string]()
    let plans = planned(ask, [])
    for i in 0 ..< ask.items.len:
      if i < plans.len and plans[i].why.len == 0 and plans[i].dest.len > 0:
        let key = destKey(plans[i].dest)
        if key notin seen:
          seen.incl key
          exclusive.add plans[i].dest
  let name = ask.destRoot.extractFilename
  JobSpec(title: if name.len == 0: "Write files" else: "Write files to " & name,
    lane: jlBackground, reads: reads, exclusive: exclusive, userWrite: true)

proc resolvedRoot(path: string): string =
  ## Absolute path, with this path's own links resolved: the whole path when
  ## it exists, otherwise its longest existing prefix with the missing parts
  ## joined (see `resolveByExisting`). Reads the file system: not for the UI
  ## thread.
  if path.len == 0: return ""
  resolveByExisting(path).path

proc refuseOutputRoot*(sourceRoot, destRoot: string): string =
  ## "" when `destRoot` may receive files from `sourceRoot`. The destination
  ## is resolved first (its own links, not only its parent's): equal to the
  ## source folder, inside it, or holding it, one sentence, and nothing
  ## should be written. Reads the file system: not for the UI thread.
  if destRoot.len == 0: return "No destination folder was given."
  if sourceRoot.len == 0: return "No source folder was given."
  let (src, srcBack) = resolveByExisting(sourceRoot)
  let (dest, destBack) = resolveByExisting(destRoot)
  if srcBack or destBack: return StepsBackRefusal
  if pathsEqual(src, dest): return "The destination folder is the source folder."
  if pathInside(dest, src):
    return "The destination folder is inside the source folder."
  if pathInside(src, dest):
    return "The source folder is inside the destination folder."

proc failBatch(sink: ptr BatchSinkObj; why: string) =
  if sink != nil:
    if sink.result.items.len == 0: sink.result.items = @[]
    sink.result.reason = why
  raise newException(ValueError, why)

proc note(sink: ptr BatchSinkObj; relative, dest: string; outcome: BatchOutcome;
    written, dropped: int; lines: seq[string]; why: string) =
  if sink == nil: return
  sink.result.items.add BatchItemResult(relative: relative, destination: dest,
    outcome: outcome, writtenTraces: written, droppedTraces: dropped, lines: lines,
    why: why)
  case outcome
  of boWritten:
    inc sink.result.written
    sink.result.writtenTraces += written
    sink.result.droppedTraces += dropped
  of boSkipped: inc sink.result.skipped
  of boFailed: inc sink.result.failed

proc skipFrom(sink: ptr BatchSinkObj; ask: BatchAsk; plans: seq[Plan]; frm: int) =
  for j in frm ..< ask.items.len:
    let dest = if j < plans.len: plans[j].dest else: ""
    note(sink, ask.items[j].relative, dest, boSkipped, 0, 0, @[], "Cancelled.")

proc stopBatch(sink: ptr BatchSinkObj; ask: BatchAsk; plans: seq[Plan]; frm: int) =
  skipFrom(sink, ask, plans, frm)
  if sink != nil: sink.result.cancelled = true
  raise newException(JobCancelledError, "Cancelled.")

func shareOf(done, total: int64): int64 =
  ## `done` of `total` as a share of one file's progress, never a whole file.
  if total <= 0 or done <= 0: return 0
  if done >= total: return BatchScale - 1
  let scaled = int64(float64(done) / float64(total) * float64(BatchScale))
  if scaled >= BatchScale: BatchScale - 1 else: scaled

proc filePhase(i, n: int; relative: string): string =
  "file " & $(i + 1) & " of " & $n & ": " & relative.extractFilename

proc passed(openFiles: seq[OpenFile]; source: string): int =
  ## The open file whose path is `source`, or -1. A nil file is not open.
  result = -1
  if source.len == 0: return
  let want = canonPath(source)
  for i, o in openFiles:
    if o.file == nil or o.path.len == 0: continue
    if pathsEqual(o.path, source) or pathsEqual(canonPath(o.path), want): return i

proc fileStill(path: string; id: FileIdentity; modified: Time): bool =
  ## Whether `path` still has quick identity `id` and time `modified`.
  var now: Time
  let got = quickIdentity(path, now)
  got.size == id.size and got.quick == id.quick and now == modified

proc contentHash(ctx: JobContext; path: string; id: FileIdentity; modified: Time;
    doneFiles, count: int): uint64 =
  ## The hash of every byte, the proc a session uses, on this job's thread.
  ## A cancel stops the read (`IOError`, "stopped"). A file that changed
  ## before or during the read raises `IOError`.
  if not fileStill(path, id, modified):
    raise newException(IOError, "it changed since it was opened")
  let progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
    if ctx.cancelled: return false
    ctx.progress(int64(doneFiles) * BatchScale + shareOf(done, total),
      int64(count) * BatchScale)
  result = fullHash(path, progress)
  if not fileStill(path, id, modified):
    raise newException(IOError, "it changed while it was read")

proc savedEdits(ctx: JobContext; access: RecordsAccess; path: string; modified: Time;
    lines: var seq[string]; doneFiles, count: int): FileEdits =
  ## The edits a session would bring back: those of the content the file's stamp (size,
  ## first and last 64 KiB, modification time `modified`) confirms in the records database,
  ## else of the one whose hash of every byte is the file's (taken here only when contents of
  ## its size and ends are remembered). Edits set apart and those of a content no hash tells
  ## are not applied. Exactly one line says what was applied, that none was found, or why
  ## edits were left out. A database that cannot be read is a note, not a failure.
  if access.isNone or path.len == 0:
    lines.add "no saved edits were found for this file"
    return
  var seen: Time
  var id: FileIdentity
  try:
    id = quickIdentity(path, seen)
  except IOError, OSError:
    lines.add "Saved edits were not read (" & getCurrentExceptionMsg() & ")."
    return
  if seen != modified:
    lines.add "The file changed while it was opened; saved edits were not applied."
    return
  let found = access.link.ask(lookupRequest(access.store,
    @[LookupItem(path: path, stamp: stampOf(id, seen))]), jobAskMs)
  if found.kind != akOk or found.lookups.len != 1:
    lines.add "Saved edits were not read (" & found.why & ")."
    return
  let l = found.lookups[0]
  var hit = -1
  let mine = confirmedOf(l)
  for i, c in l.contents:
    if mine.isSome and c.id == mine.get: hit = i
  var hashMiss = false
  if hit < 0 and l.contents.len > 0 and l.contents.anyIt(it.full.isSome and it.edits.isSome):
    var full: uint64
    try:
      full = contentHash(ctx, path, id, modified, doneFiles, count)
    except IOError as e:
      if e.msg == "stopped" or ctx.cancelled:
        raise newException(JobCancelledError, "Cancelled.")
      if "changed" in e.msg:
        lines.add "The file changed while it was opened; saved edits were not applied."
      else:
        lines.add "Saved edits were not read (" & e.msg & ")."
      return
    except OSError as e:
      lines.add "Saved edits were not read (" & e.msg & ")."
      return
    for i, c in l.contents:
      if c.full.isSome and c.full.get == full: hit = i
    hashMiss = hit < 0
  var applied: EditLists
  if hit >= 0 and l.contents[hit].edits.isSome:
    var problems: seq[string] = @[]
    var outside = 0
    applied = l.contents[hit].edits.get.toEditLists(problems, high(int), outside)
    for p in problems: lines.add p
  if not applied.isEmpty:
    result.remembered(applied)
    lines.add "applied this file's saved edits: " & keptWords(applied)
  elif hit >= 0:
    lines.add "no saved edits were found for this file"
  elif hashMiss:
    lines.add "saved edits belong to a file with other content: not applied"
  elif l.offers.anyIt(it.kind == okApart):
    lines.add "Saved edits were left unconfirmed, so they were not applied."
  elif l.contents.anyIt(it.edits.isSome):
    lines.add "Saved edits were not applied: none match this file's time."
  else:
    lines.add "no saved edits were found for this file"

proc newDirs(dest, destRoot: string): seq[string] =
  ## Folders from `dest`'s parent up to, not including, `destRoot` that do
  ## not exist yet, shallowest first.
  result = @[]
  if dest.len == 0 or destRoot.len == 0: return
  let root = canonPath(destRoot)
  var chain: seq[string] = @[]
  var dir = dest.parentDir
  var guard = 0
  while dir.len > 0 and guard < 64:
    inc guard
    let here = canonPath(dir)
    if pathsEqual(here, root) or not pathInside(here, root): break
    chain.add dir
    let parent = dir.parentDir
    if parent == dir or parent.len == 0: break
    dir = parent
  for i in countdown(chain.high, 0):
    if not fs.dirExists(chain[i]): result.add chain[i]

proc dropEmpty(dirs: seq[string]) =
  ## Removes `dirs` deepest first, and only when empty. Never a folder that
  ## still holds a file.
  for i in countdown(dirs.high, 0):
    if fs.dirExists(dirs[i]): discard fs.tryRemoveDir(dirs[i])

proc ensureRoot(sink: ptr BatchSinkObj; destRoot: string) =
  if fs.fileExists(destRoot) and not fs.dirExists(destRoot):
    failBatch(sink, "The destination is a file.")
  if not fs.dirExists(destRoot):
    try:
      fs.createDir(destRoot)
    except OSError, IOError:
      failBatch(sink, "The destination folder could not be created (" &
        getCurrentExceptionMsg() & ").")

proc cancelWhy(outSink: OutputSink): string =
  if outSink != nil and outSink.result.reason.len > 0: outSink.result.reason
  else: "Cancelled."

proc positionsJoined(file: SeismicFile): bool =
  ## Whether a join or a move changed this file's keys.
  if not file.hasKeys: return false
  if file.index.joined: return true
  for groups in file.index.joinedTraces:
    if groups.card > 0: return true
  false

proc openOwnKeys(file: SeismicFile; source: string): SeismicFile =
  ## The file's own header keys. A join has replaced the keys the session
  ## holds, and the writer is not exported, so a name that keeps those
  ## positions reads them again the same way: a file in memory is copied,
  ## a disk file is read through `fs` first.
  let opts = OpenOptions(vendors: currentVendors())
  if file.inMemory:
    let n = file.mappedSize
    if n < 0 or n > int64(high(int)):
      raise newException(ValueError, "The file is too large to read its own positions.")
    var bytes = file.copyBytes(0, int(n))
    result = openSeismicBytes(bytes, source, keys = false, opts = opts)
  else:
    fs.refuseDbFile(source)
    fs.mappedRead(source)
    result = openSeismic(source, keys = false, opts = opts)

proc renderedLeaf(ask: BatchAsk; plan: Plan; file: SeismicFile; source: string;
    facts: SignatureFacts; fileEdits: FileEdits; own, ruleKeys: ptr SeismicFile): string =
  ## The planned parent with the pattern's leaf. Raises `ValueError` with
  ## the sentence when the file cannot be named, or the path would leave
  ## the destination folder. The first and last trace written are those of the
  ## effective edits: the project's rules count as the file's own kills (matched on
  ## `ruleKeys`' keys when not nil, see `writeOutput`).
  var wanted: set[NamePartKind] = {}
  for part in ask.pattern.parts: wanted.incl part.kind
  let edits = if ruleKeys != nil: foldedEdits(ask.options.rules, ruleKeys[], fileEdits).edits
              else: foldedEdits(ask.options.rules, file, fileEdits).edits
  let values = nameValuesOf(file, source, facts, edits, ask.options.dropKilled, own, wanted,
    currentVendors())
  let named = render(ask.pattern, values, extOf(ask.options.format),
    vendorValuesOf(file, facts, edits, ask.options.dropKilled, vendorFieldsOf(ask.pattern),
      currentVendors()))
  if named.problem.len > 0:
    raise newException(ValueError, named.problem)
  if named.name.len == 0:
    raise newException(ValueError, "The name pattern has no parts.")
  let dest = plan.dest.parentDir / named.name
  if not stringInside(normalizedPath(dest), normalizedPath(ask.destRoot)):
    raise newException(ValueError, "The relative path leaves the destination folder.")
  dest

proc takeReference(corr: BatchCorrelate): tuple[samples: seq[float32]; dtMs: float64] =
  ## The sweep the Correlate button's loader reads. Raises a sentence when it
  ## cannot. Called once, on the worker: `readReferenceFile` asserts that.
  assertWorkerThread()
  if corr.why.len > 0:
    raise newException(ValueError, corr.why)
  let read = readReferenceFile(corr.path)
  if read.samples.len == 0:
    raise newException(ValueError, "the reference file has no sample.")
  let dt = if read.intervalUs > 0 and read.intervalUs < Inf: read.intervalUs / 1000.0
           else: 0.0
  (read.samples, dt)

proc joinedOwn(ctx: JobContext; file: ptr SeismicFile; signature: SignatureFacts;
    ask: BatchAsk): seq[string] =
  ## Joins the project's survey and moves to a file this job opened, as an open
  ## file holds them, for its own traces; the notes for the result, chosen by
  ## what was applied.
  let pr = ask.project
  if signature.isSignature or not ask.options.writeSessionPositions or
      (pr.survey.isNil and pr.moves.len == 0) or file == nil or not file[].isOpen:
    return @[BatchOwnPositions]
  if not file[].hasKeys:
    if not file[].inMemory: fs.mappedRead(file[].path, headers = true)
    file[].ensureKeys()
  let progress = proc (done, total: int): bool {.gcsafe, raises: [].} = not ctx.cancelled
  var did: OwnJoin
  {.cast(gcsafe).}:
    did = joinOwnFile(file, pr.survey, pr.options, pr.moves, pr.tableOnly, progress)
  if did.changed > 0 and did.moved > 0: result.add BatchJoinedBoth
  elif did.changed > 0: result.add BatchJoinedSurvey
  elif did.moved > 0: result.add BatchJoinedMoves
  elif not pr.survey.isNil and did.matched == 0: result.add BatchSurveyNotCovered
  else: result.add BatchOwnPositions

func rulesNeedJoin(ask: BatchAsk; signature: SignatureFacts): bool =
  ## Whether a file this job opened needs a copy of its keys with the project's survey and
  ## moves joined for the project's rules alone: its own positions are written (so its keys
  ## are not joined), and there are rules and a survey or moves.
  ask.options.rules.len > 0 and not signature.isSignature and
    not ask.options.writeSessionPositions and
    (not ask.project.survey.isNil or ask.project.moves.len > 0)

proc joinForRules(ctx: JobContext; copy: ptr SeismicFile; source: string; ask: BatchAsk) =
  ## Joins the project's survey and moves to `copy` (a file this job opened again from
  ## `source`), as an open file holds them: the positions the project's rules are matched on.
  let pr = ask.project
  if not copy[].inMemory: fs.mappedRead(source, headers = true)
  copy[].ensureKeys()
  let progress = proc (done, total: int): bool {.gcsafe, raises: [].} = not ctx.cancelled
  {.cast(gcsafe).}:
    discard joinOwnFile(copy, pr.survey, pr.options, pr.moves, pr.tableOnly, progress)

func withController(facts: SignatureFacts; pair: SignaturePair): SignatureFacts =
  ## `facts` with `pair` recorded the way a decode given that pair records it, when this is a
  ## `.vib` whose controller is not known yet. An open session's samples stay as they are.
  if pair.path.len == 0 or facts.kind != sgVib or facts.info.serialFrom != sfNone:
    return facts
  result = facts
  result.pair = pair.path
  result.pairTriggerNs = pair.triggerNs
  result.pairFileNumber = pair.fileNumber
  result.pairQc = pair.qc
  result.info.controller = pair.controller
  result.info.serialFrom = sfPair
  result.info.vibrator = pair.vibrator

proc needsController(kinds: openArray[FileKind]; i: int; item: BatchItem;
    openFiles: seq[OpenFile]): bool =
  ## Whether item `i` is a `.vib` whose controller the batch must still find.
  if item.pair.path.len > 0: return false
  if not isSignature(kinds, i) or kinds[i] != fkVib: return false
  let at = passed(openFiles, item.source)
  if at < 0: return true
  let sig = openFiles[at].signature
  sig.kind == sgVib and sig.info.serialFrom == sfNone

proc sweepPairsIn(root: string; stop: proc (): bool {.gcsafe, raises: [].}):
    Table[string, SignaturePair] =
  ## The `.dat` of each paired `.vib` under `root`, by the listing's rule (`pairSweeps`).
  ## Keys are normalised paths. A folder that cannot be read gives none.
  if root.len == 0 or not fs.dirExists(root): return
  var capped = false
  var paths: seq[string] = @[]
  try:
    paths = listedNames(@[root], true, capped,
      proc (found: int): bool {.gcsafe, raises: [].} = not stop())
  except OSError:
    return
  if stop(): return
  var keys: seq[PairKey] = @[]
  var dats = initTable[string, SweepInfo]()
  for path in paths:
    if stop(): return
    let kind = sniff(path).sweepKindOf
    if kind == sgNone: continue
    var size: int64 = 0
    try: size = fs.getFileSize(path)
    except OSError: continue
    let info = readSweepInfo(path, kind, size)
    if info.problem.len > 0: continue
    keys.add pairKeyOf(path, info)
    if kind == sgDat: dats[normalizedPath(path)] = info
  let paired = pairSweeps(keys)
  for vib, dat in paired.pairs:
    let datKey = normalizedPath(dat)
    if datKey notin dats: continue
    let pair = signaturePairOf(dat, dats[datKey])
    if pair.path.len > 0: result[normalizedPath(vib)] = pair

proc pairRoots(ask: BatchAsk; kinds: openArray[FileKind];
    openFiles: seq[OpenFile]): seq[string] =
  ## The folders a `.vib` that still needs a controller is paired in: the source folder, and
  ## a file's own folder when it is not under that.
  if ask.root.len > 0 and fs.dirExists(ask.root):
    result.add normalizedPath(ask.root)
  for i, item in ask.items:
    if not needsController(kinds, i, item, openFiles): continue
    let folder = item.source.parentDir
    if folder.len == 0 or not fs.dirExists(folder): continue
    let norm = normalizedPath(folder)
    var covered = false
    for r in result:
      if pathInside(norm, r) or pathInside(item.source, r):
        covered = true
        break
    if not covered: result.add norm

proc scannedPairs(ctx: JobContext; ask: BatchAsk; kinds: openArray[FileKind];
    openFiles: seq[OpenFile]): Table[string, SignaturePair] =
  ## Pairs the `.vib` files this batch still has no controller for. The caller's pair wins
  ## and is not looked up here.
  let stop = proc (): bool {.gcsafe, raises: [].} = ctx.cancelled
  for root in pairRoots(ask, kinds, openFiles):
    if ctx.cancelled: return
    for vib, pair in sweepPairsIn(root, stop):
      if vib notin result: result[vib] = pair

func controllerOf(item: BatchItem; scanned: Table[string, SignaturePair]): SignaturePair =
  ## The `.dat` of `item`: the one the caller passed, else the one a listing of the source
  ## folder made. Empty when neither knows one.
  if item.pair.path.len > 0: return item.pair
  let key = normalizedPath(item.source)
  if key in scanned: return scanned[key]
  scanned.getOrDefault(item.source)

proc runBatch(ctx: JobContext; ask: BatchAsk; access: RecordsAccess; openFiles: seq[OpenFile];
    sink: ptr BatchSinkObj) =
  if sink != nil: sink.result = BatchResult(items: @[])
  if ask.correlate.on and sink != nil:
    sink.result.correlatedWith = ask.correlate.name
  let refused = refuseOutputRoot(ask.root, ask.destRoot)
  if refused.len > 0: failBatch(sink, refused)
  var writing = ask
  writing.destRoot = resolvedRoot(ask.destRoot)
  let count = writing.items.len
  if count == 0: return
  var kinds = newSeq[FileKind](count)
  for i, item in writing.items:
    if item.source.len > 0:
      kinds[i] = sniff(item.source)
  let plans = planned(writing, kinds)
  if ctx.cancelled: stopBatch(sink, writing, plans, 0)
  var willWrite = false
  for p in plans:
    if p.why.len == 0: willWrite = true
  if willWrite: ensureRoot(sink, writing.destRoot)
  var guard: seq[string] = @[]
  for o in openFiles:
    if o.path.len > 0: guard.add o.path
  for item in writing.items:
    if item.source.len > 0: guard.add item.source
  var doneFiles = 0
  var taken = initTable[string, string]()
  var refSamples: seq[float32] = @[]
  var refDt = 0.0
  if writing.correlate.on and writing.correlate.pilot.isNone:
    try:
      let got = takeReference(writing.correlate)
      refSamples = got.samples
      refDt = got.dtMs
      if sink != nil: inc sink.result.referenceLoads
    except CatchableError as e:
      let why = if e.msg.len > 0: e.msg else: "the reference could not be read."
      failBatch(sink, why)
  var scanned = initTable[string, SignaturePair]()
  var wantScan = false
  for i, item in writing.items:
    if needsController(kinds, i, item, openFiles): wantScan = true
  if wantScan: scanned = scannedPairs(ctx, writing, kinds, openFiles)
  if ctx.cancelled: stopBatch(sink, writing, plans, 0)
  for i, item in writing.items:
    ctx.setPhase(filePhase(i, count, item.relative))
    if ctx.cancelled: stopBatch(sink, writing, plans, i)
    discard ctx.progress(int64(doneFiles) * BatchScale, int64(count) * BatchScale)
    if plans[i].why.len > 0:
      note(sink, item.relative, plans[i].dest, boFailed, 0, 0, @[], plans[i].why)
      inc doneFiles
      discard ctx.progress(int64(doneFiles) * BatchScale, int64(count) * BatchScale)
      continue
    var dest = plans[i].dest
    var made: seq[string] = @[]
    var s: Session = nil
    var outSink: OutputSink = nil
    var itemLines: seq[string] = @[]
    var ownFile: SeismicFile
    var openedOwn = false
    var ruleFile: SeismicFile ## the keys the rules are matched on (`rulesNeedJoin`)
    var openedRules = false
    try:
      for d in newDirs(plans[i].dest, writing.destRoot):
        fs.createDir(d)
        made.add d
      var file: ptr SeismicFile = nil
      var edits: FileEdits
      var signature = SignatureFacts()
      let pair = controllerOf(item, scanned)
      let at = passed(openFiles, item.source)
      if at >= 0:
        file = openFiles[at].file
        edits = openFiles[at].edits
        signature = withController(openFiles[at].signature, pair)
      else:
        let progress = proc (done, total: int64): bool {.gcsafe, raises: [].} =
          ctx.progress(int64(doneFiles) * BatchScale + shareOf(done, total),
            int64(count) * BatchScale)
        let kind = kinds[i]
        if kind in SignatureFileKinds:
          s = openSignature(item.source, pair = pair)
        elif kind == fkUnknown:
          let why = refusalOf(item.source)
          if why.len > 0: raise newException(SignatureError, why)
          s = openSession(item.source, progress)
        else:
          s = openSession(item.source, progress)
        file = s.filePtr
        edits = savedEdits(ctx, access, item.source, s.modified, itemLines, doneFiles, count)
        if s != nil: signature = s.signature
        var notes = joinedOwn(ctx, file, signature, writing)
        if writing.project.loading and writing.options.writeSessionPositions and
            not signature.isSignature:
          if notes == @[BatchOwnPositions]: notes = @[]
          notes.add BatchSurveyLoading
        elif writing.project.loading and writing.options.rules.len > 0 and
            not writing.options.writeSessionPositions and not signature.isSignature:
          notes.add BatchRulesOnOwnStations
        itemLines.add notes
        if file != nil and file[].isOpen and rulesNeedJoin(writing, signature):
          ruleFile = openOwnKeys(file[], item.source)
          openedRules = true
          joinForRules(ctx, addr ruleFile, item.source, writing)
      let ruleKeys = if openedRules: addr ruleFile else: nil
      if plans[i].note.len > 0: itemLines.add plans[i].note
      if ctx.cancelled: raise newException(JobCancelledError, "Cancelled.")
      if patternOn(writing):
        if file == nil or not file[].isOpen:
          raise newException(ValueError, "The source file is not open.")
        if not signature.isSignature and not writing.options.writeSessionPositions and
            positionsJoined(file[]):
          ownFile = openOwnKeys(file[], item.source)
          openedOwn = true
          if ownFile.len != file[].len:
            raise newException(ValueError, "The file's own positions could not be read.")
        let own = if openedOwn: addr ownFile else: nil
        dest = renderedLeaf(writing, plans[i], file[], item.source, signature, edits, own,
          ruleKeys)
        let key = destKey(dest)
        if taken.hasKey(key):
          raise newException(ValueError, dest.extractFilename &
            " is already the output of " & taken[key] & ".")
        taken[key] = item.relative
      outSink = OutputSink()
      var opts = writing.options
      if writing.correlate.on:
        if signature.isSignature or isSignature(kinds, i):
          itemLines.add SignatureUncorrelated
        elif file != nil:
          if not file[].hasKeys:
            if not file[].inMemory: fs.mappedRead(item.source, headers = true)
            file[].ensureKeys()
          let refName = if writing.correlate.name.len > 0: writing.correlate.name
            else: writing.correlate.path.extractFilename
          opts.correlation = some(OutputCorrelation(reference: refSamples,
            referenceDtMs: refDt, referenceName: refName,
            projectMarks: writing.correlate.projectMarks,
            pilot: writing.correlate.pilot))
      let report = proc (done, total: int): bool {.gcsafe.} =
        ctx.progress(int64(doneFiles) * BatchScale + shareOf(int64(done), int64(total)),
          int64(count) * BatchScale)
      {.cast(gcsafe).}:
        writeOutput(ctx, file, item.source, dest, opts, edits, guard,
          addr outSink[], report, signature, ruleKeys)
      var lines = itemLines
      for x in outSink.result.lines: lines.add x
      note(sink, item.relative, dest, boWritten, outSink.result.written,
        outSink.result.dropped, lines, "")
    except JobCancelledError:
      dropEmpty(made)
      note(sink, item.relative, dest, boSkipped, 0, 0, itemLines, cancelWhy(outSink))
      stopBatch(sink, writing, plans, i + 1)
    except SegCancelledError:
      dropEmpty(made)
      note(sink, item.relative, dest, boSkipped, 0, 0, itemLines, "Cancelled.")
      stopBatch(sink, writing, plans, i + 1)
    except CatchableError as e:
      if ctx.cancelled:
        dropEmpty(made)
        note(sink, item.relative, dest, boSkipped, 0, 0, itemLines,
          cancelWhy(outSink))
        stopBatch(sink, writing, plans, i + 1)
      dropEmpty(made)
      var lines = itemLines
      var why = if e.msg.len > 0: e.msg else: $e.name
      if outSink != nil and outSink.result.reason.len > 0:
        why = outSink.result.reason
        for x in outSink.result.lines: lines.add x
      note(sink, item.relative, dest, boFailed, 0, 0, lines, why)
    finally:
      if openedOwn: ownFile.close()
      if openedRules: ruleFile.close()
      s = nil
      clearCycleRoots()
    inc doneFiles
    discard ctx.progress(int64(doneFiles) * BatchScale, int64(count) * BatchScale)

proc outputBatchWork*(ask: BatchAsk; access: RecordsAccess; openFiles: seq[OpenFile];
    sink: ptr BatchSinkObj): JobWork {.jobMaker.} =
  ## Writes each of `ask.items` in order, on a job thread (`outputBatchSpec`).
  ## A file in `openFiles` whose path is that item's source is written as it
  ## stands, edits included, and is not closed here; every other file is
  ## opened and closed here (a signature file through `openSignature`, with
  ## the default choice and the `.dat` of a `.vib`'s sweep), and its saved edits are those a session would
  ## bring back (`savedEdits`: the content its stamp or its hash of every byte
  ## is, in the records database). One file is open at a time. One file failing, including a
  ## signature file that cannot be decoded, does
  ## not stop the batch. A cancel stops before the first file, between files
  ## and inside a file, and every file not written is listed as skipped. It
  ## removes the current part file, leaves finished files, and says how many
  ## were written. `sink.result` is set before the job returns, fails or is
  ## cancelled. `sink` is an address: the work holds no `ref` of it, and the submitter
  ## keeps it alive until the work is back (`holdRef`).
  result = proc (ctx: JobContext) {.gcsafe.} =
    {.cast(gcsafe).}:
      runBatch(ctx, ask, access, openFiles, sink)
