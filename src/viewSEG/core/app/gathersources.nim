## A receiver gather's source files and what is remembered about each (the records database,
## `core/records`), kept while the gather is open.
##
## The gather job reads each source file's quick identity (`quickIdentity`: its size and first
## and last 64 KiB) and modification time when it has read the file's traces, and asks the
## records database once for all of them (`memoryjobs.lookUpSources`: one request, one read
## snapshot). `take` decides there, off the UI thread, where each file stands
## (`SourceStanding`): the one content its stamp confirms is its own, bound with the revision
## of its edits row and what that row holds (`ssRemembered`). No content of its size and ends
## but edits kept at its path for another content says it changed on disk since its edits were
## kept (`ssChanged`); contents of its size and ends that its time does not confirm may be its
## own or not (`ssUnconfirmed`: only the hash of every byte tells, when the file is opened). The
## edits of neither are shown. Session edits, kept because the records database cannot be
## reached, are not shown either when the gather read other content than the stamp they were
## made on (`noteSessionChange`).
##
## On the UI thread `GatherSources` keeps the bindings of each open gather by the gather's key
## (`bindGather`), until the gather is closed (`drop`). What the gather shows of a trace is
## its file's edits, by the gather's trace numbers (`addSourceEdits`): those the open file shows
## when it is open in this run with the identity the gather read (`showsOpen`), else the
## remembered ones bound here. `words` says what the gather shows and what it does not, and
## why. Nothing here writes: an edit made on the gather is made in its files
## (`gatheredits`).

import std/[algorithm, options, os, tables, times]
import ../[edits, identity, processing, session]
import ../records/queries

const MaxNamed = 5 ## files named one by one in a sentence; the rest are counted

type
  SourceStanding* = enum
    ## Where a source file of a receiver gather stands in what is remembered.
    ssNotLooked
      ## not looked up: nothing is remembered in this run, or the records database did not
      ## answer (`SourceLook.why`)
    ssUnread ## its first and last bytes could not be read, or it changed while it was read
    ssNothing ## nothing is remembered of it
    ssRemembered ## its stamp confirms one remembered content: that content's edits are shown
    ssUnconfirmed
      ## contents of its size and ends are remembered, none confirmed by its time: their
      ## edits are not shown
    ssChanged
      ## it changed on disk since its edits were kept, and they are not shown: no content of
      ## its size and ends, and edits kept at its path for another, or session edits made on
      ## another stamp (`noteSessionChange`)

  SourceLook* = object
    ## One source file of a receiver gather and what is remembered of it: plain data, made on
    ## the gather job's thread.
    path*: string
    traces*: int ## its trace count as the gather read it
    identity*: FileIdentity ## its quick identity as the gather read it
    modified*: Time ## its modification time then
    standing*: SourceStanding
    content*: ContentId ## `ssRemembered`: the content it is bound to
    revision*: int64 ## `ssRemembered`: its edits row's revision (0: no row)
    lists*: EditLists ## `ssRemembered`: what that row holds
    why*: string
      ## `ssNotLooked`, `ssUnread`: why ("" when nothing is remembered in this run);
      ## `ssRemembered`: why its row could not all be read ("" when it could)

  GatherSources* = object
    ## The source files of each receiver gather open, by the gather's key.
    bindingRevision: int
    byGather: Table[string, seq[SourceLook]]
    none: seq[SourceLook] ## always empty: what `sourcesOf` gives for a key not bound
    seen: int             ## what the edits stood at when the gathers last followed them (`behind`)

proc take*(look: var SourceLook; l: Lookup) =
  ## Where `look`'s file stands by what the records database holds of its stamp (`lookup`):
  ## the one content the stamp confirms is its own, with its edits row read here (a row of a
  ## million kills is tens of milliseconds' work, kept off the UI thread).
  let mine = confirmedOf(l)
  if mine.isSome:
    for c in l.contents:
      if c.id == mine.get:
        (look.standing, look.content) = (ssRemembered, c.id)
        if c.edits.isSome:
          var problems: seq[string] = @[]
          var outside = 0
          look.revision = c.edits.get.revision
          look.lists = c.edits.get.toEditLists(problems, high(int), outside)
          if problems.len > 0: look.why = problems[0]
  elif l.contents.len > 0: look.standing = ssUnconfirmed
  else:
    look.standing = ssNothing
    for o in l.offers:
      if o.kind == okContent: look.standing = ssChanged

func showsOpen*(look: SourceLook; opened: FileIdentity): bool =
  ## Whether the gather shows, for `look`'s file, the edits of that file open in this run
  ## whose quick identity is `opened`: the gather read the same content.
  look.standing != ssUnread and opened.size == look.identity.size and
    opened.quick == look.identity.quick

proc noteSessionChange*(look: var SourceLook; madeOn: FileIdentity; hasEdits: bool) =
  ## The session's edits of `look`'s file were made on `madeOn`. When the gather read other
  ## content and there are edits, they are not shown (`ssChanged`).
  if hasEdits and look.standing != ssUnread and not look.showsOpen(madeOn):
    look.standing = ssChanged

func bindingRevision*(g: GatherSources): int {.inline.} =
  ## Changes when the source looks of a gather are bound, replaced or dropped.
  g.bindingRevision

proc bindGather*(g: var GatherSources; key: string; looks: sink seq[SourceLook]) =
  ## Binds the gather of key `key` to its source files, `looks` in the order of its
  ## `gatherSources`.
  g.byGather[key] = looks
  inc g.bindingRevision

proc drop*(g: var GatherSources; key: string) =
  ## Forgets the source files of the gather of key `key` (it was closed).
  g.byGather.del key
  inc g.bindingRevision

func sourcesOf*(g: GatherSources; key: string): lent seq[SourceLook] =
  ## The source files of the gather of key `key`, in the order of its `gatherSources`; none
  ## for another key.
  if key in g.byGather:
    return g.byGather[key]
  g.none

func len*(g: GatherSources): int {.inline.} = g.byGather.len
  ## How many gathers are bound to their source files.

func behind*(g: GatherSources; now: int): bool {.inline.} =
  ## Whether a gather is open and the edits stand at `now`, not where they stood when the
  ## gathers last followed them (`saw`).
  g.byGather.len > 0 and now != g.seen

proc saw*(g: var GatherSources; now: int) {.inline.} =
  ## The gathers followed the edits as they stand at `now`.
  g.seen = now

func tracesBySource*(s: Session): seq[seq[int]] =
  ## The traces of receiver gather `s` (its own numbers, ascending) per source file, in the
  ## order of its `gatherSources`.
  result = newSeq[seq[int]](s.gatherSources.len)
  for t in 0 ..< s.len:
    let f = s.gatherSourceIndex(t)
    if f >= 0: result[f].add t

proc addSourceEdits*(lists: var EditLists; s: Session; traces: openArray[int]; source: EditLists) =
  ## Adds to `lists` the edits `source` (a file's) gives the gather traces `traces` of `s`
  ## that come from it, by the gather's numbers: reversed as the file shows the trace (its own
  ## reversal, or its file's reverse-all, not both), killed, excluded, its own filter and its
  ## time shift. `settle` orders the lists once every source is added.
  for g in traces:
    let t = s.gatherSourceTrace(g)
    if t >= 0:
      if (source.lists[teReversed].binarySearch(t) >= 0) != source.allReversed:
        lists.lists[teReversed].add g
      for edit in [teKilled, teExcluded]:
        if source.lists[edit].binarySearch(t) >= 0: lists.lists[edit].add g
      if source.hasFilter(t): lists.filters.add FilterEntry(trace: g, filter: source.filterOf(t))
      if source.hasShift(t): lists.shifts.add ShiftEntry(trace: g, ms: source.shiftOf(t))

proc settle*(lists: var EditLists) =
  ## Orders the lists `addSourceEdits` added to by trace, as `EditLists` keeps them.
  for edit in TraceEdit: lists.lists[edit].sort()
  lists.filters.sort(proc (a, b: FilterEntry): int = cmp(a.trace, b.trace))
  lists.shifts.sort(proc (a, b: ShiftEntry): int = cmp(a.trace, b.trace))

func names(paths: openArray[string]): string =
  ## The files' names, the first `MaxNamed`, then how many more.
  for i, p in paths:
    if i < MaxNamed: result.add (if i > 0: ", " else: "") & p.extractFilename
  if paths.len > MaxNamed: result.add " and " & $(paths.len - MaxNamed) & " more"

func words*(g: GatherSources; key: string; opened: openArray[bool]; killed: int): string =
  ## What the gather of key `key` shows of its files' edits, in plain words, with a space in
  ## front; "" when there is nothing to say. `opened` tells, per source file, whether the
  ## gather shows the edits of that file open in this run (`showsOpen`); `killed` is how many
  ## of its traces are killed (by their file's edits or a project rule).
  var remembered, changed, unconfirmed, unread, unlooked: seq[string]
  var why, unreadWhy = ""
  for f, look in g.sourcesOf(key):
    if f >= opened.len or not opened[f]:
      case look.standing
      of ssRemembered:
        if not look.lists.isEmpty: remembered.add look.path
      of ssChanged: changed.add look.path
      of ssUnconfirmed: unconfirmed.add look.path
      of ssUnread:
        unread.add look.path
        if unreadWhy.len == 0: unreadWhy = look.why
      of ssNotLooked:
        if look.why.len > 0:
          unlooked.add look.path
          why = look.why
      of ssNothing: discard
  if killed > 0:
    result.add " " & $killed & (if killed == 1: " trace is" else: " traces are") &
      " killed in " & (if killed == 1: "its file" else: "their files") &
      " or by a project rule: marked K, not drawn."
  if remembered.len > 0:
    result.add " The edits remembered of " & $remembered.len &
      (if remembered.len == 1: " file" else: " files") & " not open in this session are shown."
  if changed.len > 0:
    result.add " Not shown: the edits of " & names(changed) &
      (if changed.len == 1: ", which has changed on disk since its" else: ", which have " &
        "changed on disk since their") & " edits were kept."
  if unconfirmed.len > 0:
    result.add " Not shown: the edits remembered of " & names(unconfirmed) &
      ", not yet known to be " & (if unconfirmed.len == 1: "its" else: "their") &
      " own (open " & (if unconfirmed.len == 1: "it" else: "them") & " to check)."
  if unread.len > 0:
    result.add " What is remembered of " & names(unread) & " is not known (" & unreadWhy &
      "): no remembered edit of " & (if unread.len == 1: "it" else: "them") & " is shown."
  if unlooked.len > 0:
    result.add " What is remembered of the files could not be looked up (" & why &
      "): no remembered edit is shown."
