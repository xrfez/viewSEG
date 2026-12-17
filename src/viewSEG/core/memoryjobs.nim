## The jobs of what is remembered about files (the records database, `core/records`): each
## reads off the UI thread, through `fs` and the store thread (`ask`), and posts what it
## found.
##
## - `identifyWork` (interactive lane, a few milliseconds): an opened file's quick identity
##   and modification time (its stamp), and the records database's lookup of that stamp.
## - `lookUpSources` (called by a receiver gather's job, `core/receivergather`): what the
##   records database holds of the stamps of all the gather's source files, in one request.
## - `fullHashWork` (the lane of hashes): the hash of every byte of the file,
##   which confirms the identity or tells the files apart.
## - `listMemoryWork`: the contents the records database keeps edits or a choice for, for
##   the File memory window; then `lookWork`: whether each file is where it was last seen,
##   folder by folder (a folder whose drive does not answer holds only its
##   own entries).
## - `exportEditsWork`: a file's list, with each edited trace's record and
##   channel from the open file's keys, as NIF or CSV text.
## - `importEditsWork`: a file's list the user imports, read and taken
##   apart here (a CSV of a million rows is half a second's work), so the UI
##   thread only adds its edits.
## - `treatWork` (interactive lane; the lane of hashes when the hash of every
##   byte is needed): which content keeps what the user forced for a file, made when none does.
##
## None of them is given the file in `reads`: they open it themselves (or
## read only the keys in memory), so a close or a step to another file
## never waits for a hash of a large file.

import std/[options, os, strutils, tables, times]
import parseSEG
import filememory, filesystem, identity, inbox, jobs, nif, threads, treatas
import app/gathersources
import records/[queries, storeprotocol, storethread]

proc identifyWork*(path: string; access: RecordsAccess; to: Poster;
    lookUp = true): JobWork {.jobMaker.} =
  ## Posts `mkIdentified`: the quick identity and modification time of the file at `path`,
  ## and, with `lookUp`, the records database's lookup of that stamp (`lookup`; without it
  ## `identAnswer` is empty and the database is not waited for). Raises `IOError` or
  ## `OSError` when the file cannot be read.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading its first and last bytes"
    var modified: Time
    let id = quickIdentity(path, modified)
    var msg = Msg(job: ctx.id, kind: mkIdentified, identPath: path, identity: id,
      identModified: modified)
    if lookUp:
      ctx.setPhase "looking up what is remembered"
      msg.identAnswer = access.link.ask(lookupRequest(access.store,
        @[LookupItem(path: path, stamp: stampOf(id, modified))]), jobAskMs)
    clearCycleRoots()
    to.post move msg

proc lookUpSources*(looks: var seq[SourceLook]; access: RecordsAccess) =
  ## What the records database holds of the stamp of each of `looks` whose first and last
  ## bytes were read (`SourceLook.take`), asked in ONE request, so under one read snapshot
  ## (`lookup`), on the calling job's thread. Without a database (`access` none) nothing is
  ## asked and they stay not looked up, with no why; a failed or late answer is the why of
  ## each.
  if access.isNone: return
  var items: seq[LookupItem] = @[]
  var at: seq[int] = @[]
  for i, look in looks:
    if look.standing == ssNotLooked:
      items.add LookupItem(path: look.path, stamp: stampOf(look.identity, look.modified))
      at.add i
  if items.len == 0: return
  let itemCount = items.len
  let found = access.link.ask(lookupRequest(access.store, items), jobAskMs)
  if found.kind == akOk and found.lookups.len == itemCount:
    for j, i in at: looks[i].take(found.lookups[j])
  else:
    let why = case found.kind
      of akOk: "the records database gave no answer"
      of akTimeout: "the records database did not answer in time"
      else: (if found.why.len > 0: found.why else: "the records database cannot be reached")
    for i in at: looks[i].why = why

proc fullHashWork*(path: string; id: FileIdentity; modified: Time;
    to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkHashed`: `id` (the quick identity of the file at `path`, read when its
  ## modification time was `modified`) with the hash of every byte; or, when the file is not
  ## as it was identified, before or after the read (another size, other ends or another
  ## modification time: `identity`'s documentation says what that does and does not see),
  ## `hashChanged`. Raises `IOError` when the file cannot be read; stops at a cancel.
  result = proc (ctx: JobContext) {.gcsafe.} =
    proc same(path: string; id: FileIdentity; modified: Time): bool =
      var now: Time
      quickIdentity(path, now) == id and now == modified
    var msg = Msg(job: ctx.id, kind: mkHashed, hashedPath: path, hashed: id)
    if not same(path, id, modified): # changed since it was opened
      msg.hashChanged = true
    else:
      ctx.setPhase "reading every byte"
      var full = id
      full.full = fullHash(path, proc (done, total: int64): bool =
        ctx.progress(done, total))
      full.fullKnown = true
      if not same(path, id, modified): # changed while it was read
        msg.hashChanged = true
      else: msg.hashed = full
    to.post move msg

const MaxListed* = 100_000 ## the most contents File memory lists

proc listMemoryWork*(access: RecordsAccess; to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkMemoryList`: the contents the records database keeps edits or a choice for, the
  ## most recently seen first, each with where it was seen last (`FileRecord.doc` is its key,
  ## `recordKey`).
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading what is remembered"
    var msg = Msg(job: ctx.id, kind: mkMemoryList)
    let page = access.link.ask(pageRequest(access.store, MaxListed, 0), jobAskMs)
    if page.kind != akOk:
      msg.listProblems.add "what is remembered cannot be read: " & page.why
    else:
      var rows: seq[ContentRow] = @[]
      for r in page.rows:
        if (r.edits.isSome and r.edits.get.lists.len > 0) or r.treatOf.isSet:
          rows.add r
      var ids: seq[ContentId] = @[]
      for r in rows: ids.add r.id
      ctx.checkCancelled()
      let seen = if ids.len > 0: access.link.ask(sightingsRequest(access.store, ids), jobAskMs)
        else: Answer(kind: akOk)
      var latest = initTable[int64, Sighting]()
      for s in seen.sightings:
        if int64(s.contentId) notin latest or latest[int64(s.contentId)].seenAt < s.seenAt:
          latest[int64(s.contentId)] = s
      for i, r in rows:
        if not ctx.progress(i, rows.len): raise newException(JobCancelledError, "cancelled")
        var rec = FileRecord(identity: FileIdentity(size: r.size, quick: r.quick,
          full: r.full.get(0), fullKnown: r.full.isSome), doc: recordKey(r.id),
          traces: int(r.traces), treat: r.treatOf,
          opened: timeOfNs(r.lastOpened.get(r.lastSeen)), looking: true)
        if int64(r.id) in latest:
          let s = latest[int64(r.id)]
          (rec.name, rec.path, rec.modified) = (s.name, s.path, timeOfNs(s.modified))
        else:
          rec.looking = false
        if r.edits.isSome:
          var problems: seq[string] = @[]
          var outside = 0
          rec.edits = r.edits.get.toEditLists(problems, high(int), outside)
          for p in problems: msg.listProblems.add rec.name & ": " & p
          rec.damaged = problems.len > 0
        msg.records.add rec
    clearCycleRoots()
    to.post move msg

type
  LookFolder* = tuple
    folder: string
    files: seq[tuple[doc, path: string; size: int64]]

proc lookWork*(folders: seq[LookFolder]; to: Poster): JobWork {.jobMaker.} =
  ## Posts an `mkMemoryLooked` for each of `folders` in turn: whether each
  ## file remembered there is where it was last seen (`placeOf`). Before
  ## each folder it reports its place in `folders` as its progress (done of
  ## total), so that the one a drive holds is known (`notAnsweringFor`).
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "looking for the files"
    for i, f in folders:
      if not ctx.progress(i, folders.len): raise newException(JobCancelledError, "cancelled")
      var msg = Msg(job: ctx.id, kind: mkMemoryLooked, lookedFolder: f.folder)
      for x in f.files:
        let (gone, unreached) = placeOf(x.path, x.size)
        msg.looked.add (x.doc, gone, unreached)
      to.post move msg

proc exportEditsWork*(file: ptr SeismicFile; r: FileRecord; dest: string;
    to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkEditsList`: `r`'s edits as the text of `dest` (NIF when its
  ## name ends in `.nif`, else CSV), with each CSV trace's field record
  ## number and channel from `file`'s keys (in memory). Submitted with the
  ## file in `reads`, so no close takes it away meanwhile.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "writing the list"
    var text = ""
    if dest.toLowerAscii.endsWith(MemorySuffix):
      text = memoryDocument(r)
    else:
      let rows = csvRows(r.edits)
      var records, channels = newSeq[float64](rows.len)
      var keys = newSeq[TraceKeys](min(rows.len, 4096))
      var i = 0
      while i < rows.len:
        let n = min(keys.len, rows.len - i)
        {.cast(gcsafe).}:
          file[].traceKeysInto(rows.toOpenArray(i, i + n - 1), keys.toOpenArray(0, n - 1))
        for j in 0 ..< n:
          (records[i + j], channels[i + j]) = (keys[j].record, keys[j].channel)
        i += n
        if not ctx.progress(i, rows.len): raise newException(JobCancelledError, "cancelled")
      text = editsCsv(r.edits, records, channels, r.name)
    clearCycleRoots()
    to.post Msg(job: ctx.id, kind: mkEditsList, listText: move text, listDest: dest,
      listName: r.name)

proc importEditsWork*(path, target: string; traces: int; to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkEditsRead`: the edits of the list at `path` (a NIF document
  ## when its name ends in `.nif`, else a CSV table: `readEdits`) on the
  ## first `traces` traces (`importOutside` counts those past them, left
  ## out before any run is expanded), its problems (including a CSV file
  ## name that differs from `target`), or why none of it could be used.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading the list"
    var msg = Msg(job: ctx.id, kind: mkEditsRead, importedList: path)
    try:
      let size = fs.getFileSize(path)
      if not fs.fileExists(path): # a named pipe would hold this thread until written to
        msg.importFailure = "it is not a regular file"
      elif size > MaxMemoryBytes:
        msg.importFailure = "it is larger than " & $(MaxMemoryBytes shr 20) & " MB"
      else:
        let text = fs.readFile(path)
        let name = path.extractFilename
        var doc: seq[NifNode]
        var docError = ""
        if name.toLowerAscii.endsWith(MemorySuffix):
          try: doc = parseNif(text, name, MaxMemoryBytes)
          except NifError as e: docError = e.msg
        # cut at the file's last trace before a run is expanded: a list
        # from elsewhere may name billions
        msg.importedEdits = readEdits(text, name, doc, docError, traces, msg.importProblems,
          msg.importIdentity, msg.importHasIdentity, msg.importOutside, target)
    except ValueError as e: # a NifError too
      msg.importFailure = e.msg
    except IOError, OSError:
      msg.importFailure = getCurrentExceptionMsg()
      if msg.importFailure.len == 0: msg.importFailure = "it cannot be read"
    clearCycleRoots()
    to.post move msg

type ContentFound* = object
  ## Which content of the records database a file is (`findContent`).
  content*: Option[ContentId] ## none when none is confirmed, found or made
  identity*: FileIdentity     ## the file's quick identity, and its full hash when taken
  modified*: Time
  needsHash*: bool            ## contents of its size and ends are remembered; no hash taken
  failure*: string            ## why the records database could not be read or written

proc findContent*(ctx: JobContext; access: RecordsAccess; path: string;
    hashing: bool): ContentFound =
  ## The content the file at `path` is, on a worker: the one its stamp confirms, else the
  ## one its hash of every byte is, else a new one, made here; a found one is marked seen at
  ## `path`. The hash is taken only with `hashing`, and only when contents of the file's
  ## size and ends are remembered and none is confirmed by the stamp; without `hashing`
  ## nothing is made then and `needsHash` says so. Raises `IOError` or `OSError` when the
  ## file cannot be read.
  result = ContentFound(content: none(ContentId))
  var id = quickIdentity(path, result.modified)
  let stamp = stampOf(id, result.modified)
  result.identity = id
  let found = access.link.ask(lookupRequest(access.store,
    @[LookupItem(path: path, stamp: stamp)]), jobAskMs)
  if found.kind != akOk:
    result.failure = "what is remembered cannot be read (" & found.why & ")"
    return
  let l = found.lookups[0]
  var content = confirmedOf(l)
  var make = content.isNone
  if content.isNone and l.contents.len > 0:
    if not hashing:
      result.needsHash = true
      make = false
    else:
      ctx.setPhase "reading every byte"
      id.full = fullHash(path, proc (done, total: int64): bool = ctx.progress(done, total))
      id.fullKnown = true
      result.identity = id
      for c in l.contents:
        if c.full.isSome and c.full.get == id.full: content = some(c.id)
      make = content.isNone
  let now = nsOf(getTime())
  var ops: seq[WriteOp] = @[]
  if make:
    ops.add makeOp(id.size, id.quick, (if id.fullKnown: some(id.full) else:
      none(uint64)), 0, now, path, path.extractFilename, stamp.modified)
  elif content.isSome:
    ops.add sightingOp(content.get, path, path.extractFilename, stamp.modified, now)
  if ops.len > 0:
    let w = access.link.ask(writeRequest(access.store, ops), jobAskMs)
    if w.kind != akOk or w.results.len == 0:
      result.failure = "what is remembered cannot be written (" & w.why & ")"
    elif w.results[0].failed.len > 0:
      result.failure = "what is remembered cannot be written (" & w.results[0].failed & ")"
    elif make:
      content = some(w.results[0].id)
  result.content = content

proc treatWork*(path: string; access: RecordsAccess; hashing: bool;
    to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkTreated`: the content of the records database that keeps what the user forces
  ## for the file at `path` (`findContent`): the one its stamp confirms, else the one its hash
  ## of every byte is, else a new one, seen at `path` (made here). The hash is taken only with
  ## `hashing` (the lane of hashes), and only when contents of the file's size and ends are
  ## remembered and none is confirmed by the stamp; without `hashing` the message then asks
  ## for it (`treatHash`). The treat parts themselves are written by the UI thread.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "looking up what is remembered"
    var msg = Msg(job: ctx.id, kind: mkTreated, treatPath: path)
    try:
      let found = findContent(ctx, access, path, hashing)
      msg.treatModified = found.modified
      msg.treatFailure = found.failure
      msg.treatHash = found.needsHash
      if found.content.isSome: msg.treatContent = found.content.get
      msg.treatIdentity = found.identity
    except IOError, OSError:
      msg.treatFailure = getCurrentExceptionMsg()
    clearCycleRoots()
    to.post move msg
