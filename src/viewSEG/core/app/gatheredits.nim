## Edits on receiver and CMP gathers are made in each trace's source file (`gathersources`
## binds the gather to its files), as one step of that file's history, kept in the records
## database in one request for all the files.
##
## An edit asked on a gather (`ask`) is made at once, or refused, naming the file, when a file
## it touches is being checked (its edits wait), is not known to be the content whose edits are
## remembered, or could not be read. A file not open is stored for the content identity the
## gather read: it shows when that file is next opened and only if its content still matches; a
## file changed on disk since the gather read it does not take it. Held in memory by its path
## until then, the edits leave the file when it is seen holding other content (`seen`: opened in
## this run, or gathered again), parked for the content they were made for: it opens, and a
## gather shows it, clean, as at the next start. A write of them still in flight does not bind
## the path when it comes back, and a refusal is taken back in the parked edits. One content of
## a file not open is held at a time, the one it was read holding last (by a gather, or its
## open): an edit on an older gather still open that read other content of it is refused, the
## whole edit, naming the file, before anything changes. A file open in a panel takes the edit
## in memory too, so its own later writes carry it. The edit is one step marked with the gather
## step's tag (`noteStep`): Undo and Redo on the gather take it back and make it again in every
## file, refused, naming the file, when a file has a newer step (`newestUndoIs`,
## `newestRedoIs`). The step's kept edits go to the store in ONE request
## (`writeOps`, `Request.whole`): another program's write to any of the files first refuses the
## whole edit, nothing written, and the step is taken back in every file (`taken`), a file
## whose edits are for this session only included. A file that has no content in the records
## database yet gets one in the same request. An agent's edit is written from level keep up and not
## at change, as an agent's edit of one file is (`state.stores`). With the records database
## unavailable, the edits are kept for this session only, as for a file edited alone.
##
## Reverse polarity of all traces on a gather reverses every gathered trace in its own file
## (a trace's own reversal, so that it shows reversed whatever its file's reverse-all); Clear all
## edits takes the edits of the gathered traces off in their files, and nothing else.

import std/[options, os, sets, tables, times]
import ../[command, edits, identity, processing, session]
import ../records/[queries, storeprotocol]
import ./gathersources

const AgentSessionEdit* = "below agent level keep an agent's change is not remembered"
  ## why a trace edit just made is for this session only, as a message of it says

type
  SourceFacts* = object
    ## What the program knows of one source file of a gather beyond what the gather read, when
    ## an edit is asked: given by the caller, the state of the files open in this run.
    opened*: bool ## the file is open in this run, or was
    same*: bool ## `opened`: it holds what the gather read (`showsOpen`)
    wait*: string ## `opened`: why its edits wait (its check); "" when they do not

  OpenedKind* = enum
    ## How the edits of a source file open in this run are written.
    okSession ## for this session only: nothing is written
    okBound   ## to its content's edits row (`OpenedWrite.content`)
    okNew     ## no content is its own yet: made with its edits
    okApart
      ## written apart by its own writes, not the gather's: its edits are for this session
      ## only, or a write of its own is under way

  OpenedWrite* = object
    ## How the edits of a source file open in this run are written: given by the caller.
    kind*: OpenedKind
    content*: ContentId ## `okBound`
    revision*: int64    ## `okBound`: its edits row's revision as last known (0: no row)
    extra*: string      ## `okBound`: what a later version wrote in its row
    savedRev*: int      ## `okBound`: the `keptRevision` the row holds; -1: to be written

  Act = enum
    gaEdit ## an edit made
    gaUndo ## a step taken back
    gaRedo ## a step made again

  GatherStep = object
    tag: int
    paths: seq[string] ## the source files it changed
    said: string       ## what it did, in words

  History = object
    undos, redos: seq[GatherStep] ## the newest last

  Held = object
    ## A source file not open in this run whose edits a gather made, held by its path.
    key: string            ## its key in the edits
    identity: FileIdentity ## its quick identity as the gather read it
    content: ContentId     ## the content its edits are for; 0: none yet

  SourceBind = object
    ## A source file not open in this run, as this run last wrote its edits.
    content: ContentId
    revision: int64
    extra: string
    savedRev: int ## the `keptRevision` last written

  WriteEntry* = object
    ## One file of a gather step's write.
    path*: string
    key*: string     ## its key in the edits
    opened*: bool    ## open in this run: what it came to is taken as its own write's
    make*: bool      ## its content is made in the same write
    content*: ContentId
    sent*: EditLists ## the kept edits written
    sentRev*: int    ## the `keptRevision` they were taken at

  GatherWrite = object
    gather, source: string
    tag: int
    act: Act
    keep: bool             ## kept with the files; a step not kept is not written
    files: seq[WriteEntry] ## every file of the step, written or not
    entries: seq[WriteEntry]

  Written* = object
    ## What a gather step's write came to (`taken`).
    source: string
    entries*: seq[WriteEntry] ## the files written, in the order of `results`
    results*: seq[WriteResult]
    refused*: bool            ## nothing written: the step is taken back in every file
    failed*: string           ## the request failed: why

  GatherEdits* = object
    ## The edits made on the gathers open: their history by the gather's key, and the
    ## write under way.
    history: Table[string, History]
    contentRevision: int
    binds: Table[string, SourceBind] ## by path: source files not open, as last written
    held: Table[string, Held] ## by path: source files not open whose edits a gather made
    departed: Table[string, ContentId]
      ## A path whose edits left while a write of them was in flight: the content they were
      ## parked under (0: dropped). `taken` does not bind the path, and a refusal is taken back
      ## in those parked edits.
    looked: Table[string, FileIdentity]
      ## By path: the content each source file was last read holding (a gather's look, or its
      ## open). An edit on a gather that read other content of a file not open is refused.
    exams: int ## path probes of the last undo or redo (one per source; a seq would scan)
    writes: Table[uint64, GatherWrite] ## by request id
    nextTag: int
    sent: int ## gather write requests handed over
    made: GatherWrite ## the step `ask` made, undid or made again last (its write to be sent)

func source*(w: Written): lent string {.inline.} =
  ## The gather kind for Messages, even after the gather closes.
  w.source

func editSource*(s: Session): string {.inline.} =
  ## Names the kind of gather edited, for the message and its source.
  if s.isCmpGather: "CMP gather" else: "receiver gather"

func busy*(ge: GatherEdits): string =
  ## Why no edit can be made on a gather now: one is being written; "" when none is.
  result = ""
  for write in ge.writes.values:
    return "the last edit made on a " & write.source & " is being written"

func undoText*(ge: GatherEdits; gather: string): string =
  ## What Undo on the gather of key `gather` takes back, in words; "" for nothing.
  if gather in ge.history and ge.history[gather].undos.len > 0:
    ge.history[gather].undos[^1].said
  else: ""

func redoText*(ge: GatherEdits; gather: string): string =
  ## What Redo on the gather of key `gather` makes again, in words; "" for nothing.
  if gather in ge.history and ge.history[gather].redos.len > 0:
    ge.history[gather].redos[^1].said
  else: ""

func reads(h: Held; id: FileIdentity): bool {.inline.} =
  ## Whether `id` is the content the gather read of the file `h` holds.
  id.size == h.identity.size and id.quick == h.identity.quick

func holds*(ge: GatherEdits; look: SourceLook): bool =
  ## Whether the edits a gather made on `look`'s file, not open in this run, are for the
  ## content `look` read (or it has none held).
  look.path notin ge.held or ge.held[look.path].reads(look.identity)

func current(ge: GatherEdits; look: SourceLook): bool =
  ## Whether `look` read the content `look`'s file was last read holding, and the edits held
  ## for it, not open, are for that content: an older gather's look of a rewritten file is not.
  let id = ge.looked.getOrDefault(look.path, look.identity)
  id.size == look.identity.size and id.quick == look.identity.quick and ge.holds(look)

func contentRevision*(ge: GatherEdits): int {.inline.} =
  ## Changes when a source identity, held edit or write answer can change `contentFor`.
  ge.contentRevision

func contentFor*(ge: GatherEdits; look: SourceLook): Option[ContentId] =
  ## The content of a source that is not open. A newer look at different content gives
  ## none. A current source with no binding, held content or confirmed look gives zero.
  if not ge.current(look): return none(ContentId)
  var content = ge.binds.getOrDefault(look.path).content
  if int64(content) == 0: content = ge.held.getOrDefault(look.path).content
  if int64(content) == 0 and look.standing == ssRemembered: content = look.content
  result = some(content)

proc flight(ge: GatherEdits): HashSet[string] =
  ## Paths of gather writes still in flight. One set, so a regather does not scan the step per
  ## source.
  for w in ge.writes.values:
    for e in w.files: result.incl e.path

proc leave(ge: var GatherEdits; path: string; edits: var Table[string, FileEdits];
    parked: var Table[int64, FileEdits]; flying: HashSet[string]) =
  ## The gather's edits of `path`'s file leave it: parked for the content they were made for
  ## (given back, with their history, when a file is confirmed as that content again), or
  ## dropped when it had none when they were made. A write of them still in flight is remembered
  ## (`departed`): it does not bind the path when it comes back.
  var h: Held
  if not ge.held.pop(path, h): return
  if path in flying: ge.departed[path] = h.content
  ge.binds.del path
  var e: FileEdits
  if edits.pop(h.key, e) and int64(h.content) != 0: parked[int64(h.content)] = move e

proc seen*(ge: var GatherEdits; path: string; holding: FileIdentity;
    edits: var Table[string, FileEdits]; parked: var Table[int64, FileEdits]) =
  ## The file at `path`, not open when a gather edited it, is opened in this run holding
  ## `holding`: the gather's edits are its own from now on when it is the content the gather
  ## read, else they leave it (`leave`), so it opens clean, as at the next start. An edit on an
  ## older gather that read other content of it is refused from now on.
  inc ge.contentRevision
  ge.looked[path] = holding
  if path in ge.held:
    if ge.held[path].reads(holding): ge.held.del path
    else: ge.leave(path, edits, parked, ge.flight)

proc seen*(ge: var GatherEdits; looks: openArray[SourceLook];
    edits: var Table[string, FileEdits]; parked: var Table[int64, FileEdits]) =
  ## A gather read its source files as `looks`: the edits an earlier gather made on a file not
  ## open leave it (`leave`) when it reads other content now, so the gather shows it, and
  ## writes its edits, for the content it reads. An edit on an older gather that read other
  ## content of a file is refused from now on.
  inc ge.contentRevision
  let flying = ge.flight
  for look in looks:
    ge.looked[look.path] = look.identity
    if not ge.holds(look): ge.leave(look.path, edits, parked, flying)

proc drop*(ge: var GatherEdits; gather: string) =
  ## Forgets the history of the gather of key `gather` (it was closed). Its steps stay in each
  ## file's own history; a write under way is still taken.
  ge.history.del gather

func refusal(look: SourceLook; f: SourceFacts; current: bool): string =
  ## Why an edit of a trace of `look`'s file is refused; "" when it is not. `current`: the file,
  ## not open, was last read holding what the gather read, and the edits held for it are for
  ## that content (`GatherEdits.current`).
  let name = look.path.extractFilename
  if f.opened and f.wait.len > 0: "its edits wait: " & f.wait
  elif f.opened and not f.same or not (f.opened or current): name & " has changed on disk " &
    "since this gather read it: gather again"
  else:
    case look.standing
    of ssUnread: "what is remembered of " & name & " is not known (" & look.why & ")"
    of ssChanged:
      if f.opened: ""
      else: name & " has changed on disk since its edits were kept (open it or gather again)"
    of ssUnconfirmed:
      if f.opened: ""
      else: name & " is not yet known to be the file its edits were kept for (open it to " &
        "check)"
    else: ""

func tracesOf(s: Session; edited: openArray[int]; all: bool): seq[seq[int]] =
  ## Per source file of gather `s`, its traces (its own numbers, ascending, once) among the
  ## gather's traces `edited` (survey-wide), or all the gather's with `all`.
  result = newSeq[seq[int]](s.gatherSources.len)
  var seen = initHashSet[int]()
  template add(g: int) =
    let f = s.gatherSourceIndex(g)
    let t = s.gatherSourceTrace(g)
    if f >= 0 and t >= 0 and not seen.containsOrIncl(g): result[f].add t
  if all:
    for g in 0 ..< s.len: add(g)
  else:
    for id in edited:
      if id in s: add(id - s.base)
  for list in result.mitems: list = sortedTraces(list)

proc seeded(edits: var Table[string, FileEdits]; key: string; look: SourceLook) =
  ## The edits of a source file not open in this run start from what is remembered of it.
  if key notin edits:
    var e = FileEdits()
    if look.standing == ssRemembered: e.remembered(look.lists)
    edits[key] = e

proc editOne(e: var FileEdits; cmd: Command; dt: float64; traces: seq[int]; keep: bool): int =
  ## Makes the edit `cmd` asks in one file, on its traces `traces`, as one step; how many
  ## traces changed (0: no step). `dt` is the sample interval of a time shift, ms.
  case cmd.kind
  of ckEdit:
    if not cmd.on and (cmd.alsoDrop != {} or cmd.alsoFilter or cmd.alsoShift):
      var kinds = cmd.alsoDrop
      kinds.incl cmd.edit
      e.dropEdits(traces, kinds, cmd.alsoFilter, keep, shifts = cmd.alsoShift)
    elif cmd.edit == teReversed:
      # (shown reversed or not whatever the file's reverse-all: its own reversal follows it)
      e.change(teReversed, traces, cmd.on != e.allReversed, keep)
    else: e.change(cmd.edit, traces, cmd.on, keep)
  of ckOwnFilter:
    if cmd.on: e.setOwnFilters(traces, bounded(OwnFilter(spec: cmd.processing,
      place: cmd.filterPlace)), keep)
    else: e.clearOwnFilters(traces, keep)
  of ckTimeShift:
    if cmd.on: e.setTimeShifts(traces, cmd.ms, dt, keep) else: e.clearTimeShifts(traces, keep)
  of ckReverseAll: e.change(teReversed, traces, cmd.reverse != e.allReversed, keep)
  of ckClearEdits: e.dropEdits(traces, {teReversed, teKilled, teExcluded}, true, keep,
    shifts = true)
  else: 0

func sayOf(cmd: Command; files: int): string =
  ## What an edit made on a gather did, in words.
  let where = " in " & $files & (if files == 1: " source file" else: " source files")
  case cmd.kind
  of ckEdit:
    if cmd.on: $cmd.edit & " " & $cmd.edited.len & (if cmd.edited.len == 1: " trace" else:
      " traces") & where
    else: "took " & $cmd.edit & " off " & $cmd.edited.len &
      (if cmd.edited.len == 1: " trace" else: " traces") & where
  of ckOwnFilter: (if cmd.on: "gave own filters" else: "took own filters off") & where
  of ckTimeShift: (if cmd.on: "shifted traces in time" else: "took time shifts off") & where
  of ckReverseAll: (if cmd.reverse: "reversed every trace of the gather" else:
    "put the polarity of every trace of the gather back") & where
  of ckClearEdits: "cleared the edits of the gather's traces" & where
  else: ""

proc ask*(ge: var GatherEdits; cmd: Command; s: Session; looks: openArray[SourceLook];
    facts: openArray[SourceFacts]; dt: float64; keep: bool; keys: openArray[string];
    edits: var Table[string, FileEdits]; paths: var seq[string]; refused: var bool): string =
  ## An edit `cmd` (`ckEdit`, `ckOwnFilter`, `ckTimeShift`, `ckReverseAll`, `ckClearEdits`,
  ## `ckUndoEdit`, `ckRedoEdit`) asked on gather `s`, whose source files are `looks` with
  ## `facts`: refused, `refused` set and the words returned, when a file it touches cannot be
  ## edited now. Else it is made now, in every file it touches, as one step each, `paths` the
  ## files changed (none: nothing changed, or a newer step: the words say so and nothing was
  ## changed). `keys` are the files' keys in `edits`, in the order of `looks`. `dt` is the
  ## sample interval of a time shift (ms); with `keep` the edit is kept with the files, else
  ## it is for this session only. A file not open is stored for the content the gather read;
  ## the edit is refused when that file was read holding other content since (`seen`).
  refused = true
  paths.setLen 0
  if ge.busy.len > 0: return ge.busy
  if cmd.kind == ckTimeShift and cmd.on and not shiftStorable(cmd.ms):
    return shiftRefusal(cmd.ms)
  if cmd.kind == ckTimeShift and cmd.on and not (dt > 0):
    return "the sample interval is not known"
  let key = s.path
  var traces: seq[seq[int]]
  var inStep: HashSet[string] # (undo, redo: the step's files; a seq's `in` per file is O(N^2))
  template probe(path: string): bool =
    inc ge.exams # (one probe; a seq's `in` would scan the step)
    path in inStep
  case cmd.kind
  of ckUndoEdit, ckRedoEdit:
    traces = newSeq[seq[int]](s.gatherSources.len)
    let h = ge.history.getOrDefault(key)
    let steps = if cmd.kind == ckUndoEdit: h.undos else: h.redos
    if steps.len == 0:
      return (if cmd.kind == ckUndoEdit: "nothing to undo" else: "nothing to redo")
    ge.exams = 0
    inStep = steps[^1].paths.toHashSet
    for f, look in looks:
      if f < traces.len and probe(look.path): traces[f] = @[-1]
  of ckReverseAll, ckClearEdits: traces = s.tracesOf([], all = true)
  else:
    if cmd.edited.len == 0: return "no trace was named"
    traces = s.tracesOf(cmd.edited, all = false)
  for f in 0 ..< min(traces.len, looks.len):
    if traces[f].len > 0:
      let why = refusal(looks[f], if f < facts.len: facts[f] else: SourceFacts(),
        ge.current(looks[f]))
      if why.len > 0: return why
  var touched = 0
  for list in traces:
    if list.len > 0: inc touched
  if touched == 0: return "no trace of the gather was named"
  refused = false
  let source = s.editSource
  var h = ge.history.getOrDefault(key)
  case cmd.kind
  of ckUndoEdit, ckRedoEdit:
    let undo = cmd.kind == ckUndoEdit
    if (if undo: h.undos.len else: h.redos.len) == 0: return ""
    let step = if undo: h.undos[^1] else: h.redos[^1]
    var stepKeys, stepPaths: seq[string]
    for f in 0 ..< min(looks.len, keys.len):
      if probe(looks[f].path):
        stepKeys.add keys[f]
        stepPaths.add looks[f].path
    for n, k in stepKeys:
      let path = stepPaths[n]
      let mine = k in edits and (undo and edits[k].newestUndoIs(step.tag) or
        not undo and edits[k].newestRedoIs(step.tag))
      if not mine:
        return (if undo: "Not undone: " else: "Not redone: ") & path.extractFilename &
          " has a newer edit step of its own (" & (if undo: "undo" else: "redo") &
          " it there first). Nothing was changed in any file."
    var stepFiles: seq[WriteEntry]
    for n, k in stepKeys:
      stepFiles.add WriteEntry(path: stepPaths[n], key: k)
      discard (if undo: edits[k].undo(keep) else: edits[k].redo(keep))
    if undo: h.redos.add h.undos.pop() else: h.undos.add h.redos.pop()
    paths = step.paths
    ge.made = GatherWrite(gather: key, source: source, tag: step.tag,
      act: if undo: gaUndo else: gaRedo, keep: keep, files: stepFiles)
    ge.history[key] = h
    result = (if undo: "Undone" else: "Redone") & " on the " & source & ": " & step.said & "."
  else:
    inc ge.nextTag
    var step = GatherStep(tag: ge.nextTag)
    var stepFiles: seq[WriteEntry]
    for f in 0 ..< min(traces.len, min(looks.len, keys.len)):
      if traces[f].len > 0:
        let k = keys[f]
        if k notin edits and f < facts.len and not facts[f].opened:
          inc ge.contentRevision
          ge.held[looks[f].path] = Held(key: k, identity: looks[f].identity, content:
            if looks[f].standing == ssRemembered: looks[f].content else: ContentId(0))
        edits.seeded(k, looks[f])
        edits.withValue(k, e):
          if editOne(e[], cmd, dt, traces[f], keep) > 0:
            e[].noteStep(step.tag)
            step.paths.add looks[f].path
            stepFiles.add WriteEntry(path: looks[f].path, key: k)
    if step.paths.len == 0:
      result = "Nothing changed: the traces were so already."
    else:
      step.said = sayOf(cmd, step.paths.len)
      paths = step.paths
      ge.made = GatherWrite(gather: key, source: source, tag: step.tag, act: gaEdit,
        keep: keep, files: stepFiles)
      h.undos.add step
      h.redos.setLen 0
      ge.history[key] = h
      result = "Edited on the " & source & ": " & step.said & " (Edit > Undo on the gather " &
        "takes it back in every file)."
      if not keep: result.add " For this session only: " & AgentSessionEdit & "."

proc writeOps*(ge: GatherEdits; paths: seq[string]; looks: openArray[SourceLook];
    keys: openArray[string]; opened: openArray[OpenedWrite]; edits: Table[string, FileEdits];
    entries: var seq[WriteEntry]): seq[WriteOp] =
  ## The writes of the step just made, taken back or made again on a gather in files `paths`,
  ## each file's kept edits as they are now: ONE request (`noteSent`). `looks` are the
  ## gather's source files, `keys` their keys in `edits`, and `opened` how each is written when
  ## it is open in this run (`okSession` for one that is not open). A file whose edits are for
  ## this session only gets no write; one with no content gets it made with its edits. A file
  ## whose kept edits are unchanged since they were last written is left out, so a write does
  ## not bump the revision another viewSEG read. The caller sends nothing for a step not kept.
  let now = nsOf(getTime())
  var want = initHashSet[string]()
  for p in paths: want.incl p
  for f in 0 ..< looks.len:
    if looks[f].path in want and f < opened.len and f < keys.len:
      let look = looks[f] # (a copy of the step's files only: a loop would copy every source)
      let k = keys[f]
      var entry = WriteEntry(path: look.path, key: k)
      edits.withValue(k, e): # (not copied: a file's edits hold its history)
        (entry.sent, entry.sentRev) = (e.kept, e.keptRevision)
      let o = opened[f]
      if o.kind == okBound:
        if entry.sentRev == o.savedRev or (o.revision == 0 and entry.sent.isEmpty): continue
        entry.opened = true
        entry.content = o.content
        result.add editsOp(o.content, o.revision, entry.sent, now, o.extra)
        entries.add entry
      elif o.kind == okNew:
        if entry.sent.isEmpty: continue
        (entry.opened, entry.make) = (true, true)
        result.add makeOp(look.identity.size, look.identity.quick, none(uint64), look.traces,
          now, look.path, look.path.extractFilename, nsOf(look.modified), entry.sent)
        entries.add entry
      elif o.kind == okSession and look.path in ge.binds:
        let b = ge.binds[look.path]
        if entry.sentRev == b.savedRev: continue
        entry.content = b.content
        result.add editsOp(b.content, b.revision, entry.sent, now, b.extra)
        entries.add entry
      elif o.kind == okSession and look.standing == ssRemembered:
        if entry.sent == look.lists and entry.sentRev == 0: continue
        entry.content = look.content
        result.add editsOp(look.content, look.revision, entry.sent, now)
        entries.add entry
      elif o.kind == okSession and look.standing == ssNothing:
        if entry.sent.isEmpty: continue
        entry.make = true
        result.add makeOp(look.identity.size, look.identity.quick, none(uint64), look.traces,
          now, look.path, look.path.extractFilename, nsOf(look.modified), entry.sent)
        entries.add entry

proc noteSent*(ge: var GatherEdits; id: RequestId; entries: sink seq[WriteEntry]) =
  ## The writes of `writeOps` for the step `ask` made last were handed over as request `id`.
  var w = ge.made
  w.entries = entries
  ge.writes[uint64(id)] = w
  inc ge.sent

func writing*(ge: GatherEdits; id: RequestId): bool {.inline.} =
  ## Whether request `id` is a gather step's write.
  uint64(id) in ge.writes

func writesKept*(ge: GatherEdits): bool {.inline.} =
  ## Whether the step `ask` made last is kept with the files (its `keep`): one that is not
  ## (an agent's below level keep) is not written.
  ge.made.keep

func writesSent*(ge: GatherEdits): int {.inline.} =
  ## How many gather write requests were handed over.
  ge.sent

proc dropDeparted(ge: var GatherEdits; w: GatherWrite) =
  for e in w.files: ge.departed.del e.path
  for e in w.entries: ge.departed.del e.path

proc taken*(ge: var GatherEdits; ans: Answer; edits: var Table[string, FileEdits];
    parked: var Table[int64, FileEdits]; said: var string): Written =
  ## What the write of a gather step came to (`ans`): made in every file, or in none. When a
  ## write of it is not made (another program wrote to that file first, or its content is
  ## gone), nothing is written and the step is taken back in every file (undone, or made again
  ## when it was an undo), `said` naming the file, including edits parked because the file left
  ## while the write was in flight (`departed`). The files not open in this run are bound to the
  ## revisions written, except one that left: the path is not bound to the content the gather
  ## read. The result tells the caller what the files open came to.
  var w: GatherWrite
  if not ge.writes.pop(uint64(ans.request), w): return
  result.source = w.source
  result.entries = w.entries
  result.results = ans.results
  if ans.kind != akOk:
    result.failed = (if ans.why.len > 0: ans.why else: $ans.kind)
  var who = ""
  for i, r in ans.results:
    if r.failed.len > 0 and r.failed != NotWhole and result.failed.len == 0:
      result.failed = r.failed
    if r.failed.len == 0 and r.edits.outcome != ewWritten and who.len == 0 and i < w.entries.len:
      who = w.entries[i].path
  if result.failed.len > 0:
    said = "The edit made on the " & w.source & " could not be kept (" & result.failed &
      "): it is shown for this session only."
    ge.dropDeparted(w)
    return
  inc ge.contentRevision
  if who.len > 0:
    result.refused = true
    template takeBackEdits(e: var FileEdits) =
      case w.act
      of gaEdit: discard e.withdraw(w.tag)
      of gaUndo:
        if e.newestRedoIs(w.tag): discard e.redo()
      of gaRedo:
        if e.newestUndoIs(w.tag): discard e.undo()
    template takeBack(k: string) =
      if k in edits: takeBackEdits(edits[k])
    var written = initHashSet[string]()
    for entry in w.entries: written.incl entry.key
    for entry in w.files:
      if entry.key notin written: takeBack(entry.key)
    for i, entry in w.entries:
      let k = entry.key
      if k in edits:
        takeBack(k)
        if not entry.opened and i < ans.results.len:
          # (a file not open: what another program kept is what it shows now)
          let r = ans.results[i].edits
          if r.outcome == ewConflict and r.stored.isSome:
            var problems: seq[string] = @[]
            var outside = 0
            edits[k].adopt(r.stored.get.toEditLists(problems, high(int), outside))
            ge.binds[entry.path] = SourceBind(content: entry.content,
              revision: r.stored.get.revision, extra: r.stored.get.extra,
              savedRev: edits[k].keptRevision)
          elif r.outcome == ewGone: ge.binds.del entry.path
    for entry in w.files:
      let c = int64(ge.departed.getOrDefault(entry.path))
      if c != 0 and c in parked: takeBackEdits(parked[c])
    if w.gather in ge.history:
      template h: untyped = ge.history[w.gather]
      case w.act
      of gaEdit:
        if h.undos.len > 0 and h.undos[^1].tag == w.tag: discard h.undos.pop()
      of gaUndo:
        if h.redos.len > 0 and h.redos[^1].tag == w.tag: h.undos.add h.redos.pop()
      of gaRedo:
        if h.undos.len > 0 and h.undos[^1].tag == w.tag: h.redos.add h.undos.pop()
    said = "Not kept: another viewSEG changed the edits of " & who.extractFilename &
      " first, so the edit made on the " & w.source & " is taken back in every file and " &
      "nothing was written. The gather shows that file's edits as kept now: make the edit again."
    ge.dropDeparted(w)
    return
  for i, e in w.entries:
    if e.path notin ge.departed and not e.opened and i < ans.results.len:
      let r = ans.results[i]
      let content = if e.make: r.id else: e.content
      ge.binds[e.path] = SourceBind(content: content, revision: r.edits.revision,
        extra: ge.binds.getOrDefault(e.path).extra, savedRev: e.sentRev)
  ge.dropDeparted(w)
