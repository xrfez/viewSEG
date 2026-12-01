## Asks before an agent writes a file outside the project.
##
## All of this is UI-thread state, with no lock. A write at `alWrite` that no
## grant covers is parked, not applied, and the command is answered at once.
## An allow applies the parked command on a later frame through `apply`, the
## same path as any command. A grant is for this run: the same kind, the same
## folder, up to the size that was allowed. A larger estimate asks again.
## Grants and parks are cleared on a level change, a project change, or quit.
##
## The book cannot be a field of `AppState`: it holds a `Command`, and this
## module imports the state. `askBook` is the key. Nothing here stats a drive
## or a folder.

import std/[monotimes, tables, times]
import agentlevel, state

type
  AskAnswer* = enum
    ## What a person answers an ask with. `aaNone` is not an answer.
    aaNone
    aaOnce   ## Allow once
    aaRun    ## Allow for this run
    aaRefuse ## Refuse

  OpenAsk* = object
    ## One write waiting for an answer, as the window will list it.
    id*: string
    kind*: string
    folder*: string
    estimate*: string
    words*: string

  WriteDoor* = enum
    ## What the door does with one write. The zero value refuses.
    wdRefuse
    wdAsked
    wdApply

  WriteDoorResult* = object
    ## The door's decision for one write.
    door*: WriteDoor
    id*: string
    why*: string
    words*: string

  Grant = object
    kind: CommandKind
    folder: string
    bytes: int64 ## below 0: the size was unknown

  Refusal = object
    kind: CommandKind
    folder: string
    until: MonoTime
    why: string

  Park = object
    id: string
    cmd: Command
    folder: string
    est: WriteEstimate
    words: string
    at: MonoTime
    project: string
    stamp: string
    choice: AskAnswer

  Book = object
    parks: seq[Park]
    grants: seq[Grant]
    refusals: seq[Refusal]
    stamps: Table[string, string]
    nextId: int
    seenLevel: AgentLevel
    seenProject: string
    hasSeen: bool
    clock: proc (): MonoTime {.closure.}
    estOf: proc (cmd: Command): WriteEstimate {.closure.}
    freeOf: proc (folder: string): int64 {.closure.}

const
  AskWait = initDuration(minutes = 10)
  AskedWords* =
    "No one can answer this yet. It is refused in ten minutes if it is still " &
    "unanswered. Call wait, then read the messages."

var
  books: Table[int, Book]
  nextBook = 0

proc dropBook(book: int) {.nimcall, raises: [].} =
  if book in books: books.del(book)

releaseAsks = dropBook

proc ensureBook(state: var AppState): int =
  assertUiThread()
  if state.askBook == 0 or state.askBook notin books:
    inc nextBook
    state.askBook = nextBook
    books[nextBook] = Book()
  state.askBook

proc nowOf(b: Book): MonoTime =
  if b.clock.isNil: getMonoTime() else: b.clock()

proc estimateOf(b: Book; cmd: Command): WriteEstimate =
  if b.estOf.isNil: estimateWrite(cmd) else: b.estOf(cmd)

proc freeBytes(b: Book; folder: string): int64 =
  ## A figure a caller already holds. Below 0 when none was given. The UI
  ## thread does not stat the drive.
  if b.freeOf.isNil: -1 else: b.freeOf(folder)

func stampAt(b: Book; folder: string): string =
  if folder in b.stamps: b.stamps[folder] else: folder

func whereOf(folder: string): string =
  if folder.len > 0: " in " & folder else: ""

func refusedLine(kind, folder, why: string): string =
  let where = whereOf(folder)
  if why.len == 0: "The user refused: \"" & kind & "\"" & where & "."
  else: "The user refused: " & why & ": \"" & kind & "\"" & where & "."

func allowedLine(how, kind, folder: string): string =
  "The user allowed this " & how & ": \"" & kind & "\"" & whereOf(folder) & "."

func personWords(kind: CommandKind; est: WriteEstimate): string =
  "\"" & $kind & "\" would write " & estimateWords(est) & whereOf(est.folder) &
    ". Allow once, allow for this run, or refuse."

func covered(b: Book; kind: CommandKind; folder: string; est: WriteEstimate): bool =
  ## A grant covers the same kind and folder up to its size. An unknown size
  ## is not within a ceiling, and a known size is not within an unknown one.
  for g in b.grants:
    if g.kind != kind or g.folder != folder: continue
    if g.bytes < 0:
      if est.bytes < 0 or est.figure == fgUnknown: return true
    elif est.bytes >= 0 and est.figure != fgUnknown and est.bytes <= g.bytes:
      return true
  false

func replayOf(b: Book; kind: CommandKind; folder: string; now: MonoTime): string =
  for r in b.refusals:
    if r.kind == kind and r.folder == folder and now < r.until: return r.why

proc say(state: var AppState; severity: Severity; text: string) =
  state.report(severity, "agent", text)

proc clearParks(state: var AppState; id: int; why: string) =
  for p in books[id].parks:
    say(state, sevWarning, refusedLine($p.cmd.kind, p.folder, why))
  books[id].parks.setLen(0)

proc sync(state: var AppState; id: int) =
  ## Clears grants and parks when the level or the project changed.
  let dir = state.projectDir
  if not books[id].hasSeen:
    books[id].seenLevel = state.agentLevel
    books[id].seenProject = dir
    books[id].hasSeen = true
    return
  if books[id].seenLevel == state.agentLevel and books[id].seenProject == dir: return
  let why = if books[id].seenLevel != state.agentLevel:
      "the level changed while this was waiting"
    else: "the project changed while this was waiting"
  clearParks(state, id, why)
  books[id].grants.setLen(0)
  books[id].refusals.setLen(0)
  books[id].seenLevel = state.agentLevel
  books[id].seenProject = dir

proc folderStale(id: int; p: Park): bool =
  stampAt(books[id], p.folder) != p.stamp

proc refuseStaleFolders(state: var AppState; id: int) =
  var i = 0
  while i < books[id].parks.len:
    if folderStale(id, books[id].parks[i]):
      let p = books[id].parks[i]
      say(state, sevWarning, refusedLine($p.cmd.kind, p.folder,
        "the folder changed while this was waiting"))
      books[id].parks.delete(i)
    else:
      inc i

proc expire(state: var AppState; id: int) =
  let now = nowOf(books[id])
  var i = 0
  while i < books[id].parks.len:
    let p = books[id].parks[i]
    if p.choice == aaNone and now - p.at >= AskWait:
      let why = refusedLine($p.cmd.kind, p.folder, "no answer in ten minutes")
      say(state, sevWarning, why)
      books[id].refusals.add Refusal(kind: p.cmd.kind, folder: p.folder,
        until: now + AskWait, why: why)
      books[id].parks.delete(i)
    else:
      inc i

proc applyChoices(state: var AppState; id: int) =
  var i = 0
  while i < books[id].parks.len:
    if books[id].parks[i].choice == aaNone:
      inc i
      continue
    let p = books[id].parks[i]
    books[id].parks.delete(i)
    if state.projectDir != p.project:
      say(state, sevWarning, refusedLine($p.cmd.kind, p.folder,
        "the project changed while this was waiting"))
      continue
    if folderStale(id, p):
      say(state, sevWarning, refusedLine($p.cmd.kind, p.folder,
        "the folder changed while this was waiting"))
      continue
    case p.choice
    of aaNone: discard
    of aaRefuse:
      let why = refusedLine($p.cmd.kind, p.folder, "")
      say(state, sevWarning, why)
      books[id].refusals.add Refusal(kind: p.cmd.kind, folder: p.folder,
        until: nowOf(books[id]) + AskWait, why: why)
    of aaOnce, aaRun:
      if p.choice == aaRun:
        books[id].grants.add Grant(kind: p.cmd.kind, folder: p.folder, bytes: p.est.bytes)
      let how = if p.choice == aaOnce: "once" else: "for the run"
      say(state, sevInfo, allowedLine(how, $p.cmd.kind, p.folder))
      inc state.askPass
      try:
        state.apply(p.cmd)
      finally:
        dec state.askPass

proc openAsks*(state: AppState): seq[OpenAsk] =
  ## The writes waiting for an answer: kind, folder, estimate, and words a
  ## person can read. Empty when this state has none.
  assertUiThread()
  if state.askBook == 0 or state.askBook notin books: return
  for p in books[state.askBook].parks:
    if p.choice == aaNone:
      result.add OpenAsk(id: p.id, kind: $p.cmd.kind, folder: p.folder,
        estimate: estimateWords(p.est), words: p.words)

proc answer*(state: var AppState; id: string; choice: AskAnswer): string =
  ## Records `choice` for ask `id`. "" when it was waiting; a sentence when
  ## it was not. The parked command is applied on a later `takeAsks`, not here.
  assertUiThread()
  if choice == aaNone: return "no answer was given"
  if state.askBook == 0 or state.askBook notin books: return "no ask " & id
  let book = state.askBook
  for i, p in books[book].parks:
    if p.id == id:
      if p.choice != aaNone: return "that ask was already answered"
      books[book].parks[i].choice = choice
      return ""
  "no ask " & id

proc takeAsks*(state: var AppState) =
  ## Expires asks, refuses a stale one, and applies an allowed one through
  ## `apply`. Call it once per frame. Nothing to do until a write has been parked.
  assertUiThread()
  if state.askBook == 0 or state.askBook notin books: return
  let id = state.askBook
  sync(state, id)
  refuseStaleFolders(state, id)
  expire(state, id)
  applyChoices(state, id)

proc considerWrite*(state: var AppState; cmd: Command): WriteDoorResult =
  ## Parks `cmd` when no grant covers it. Does not apply it. Below `alWrite`
  ## the level sentence is returned and nothing is parked. Over a known free
  ## figure, the short-drive sentence is returned and nothing is parked.
  assertUiThread()
  if state.agentLevel < alWrite:
    return WriteDoorResult(door: wdRefuse, why: doorWords(cmd.kind, state.agentLevel, nWrite))
  let id = ensureBook(state)
  sync(state, id)
  let est = estimateOf(books[id], cmd)
  let folder = est.folder
  let free = freeBytes(books[id], folder)
  if overFree(est, free):
    return WriteDoorResult(door: wdRefuse, why: overSpaceSentence(est, free))
  let now = nowOf(books[id])
  let replay = replayOf(books[id], cmd.kind, folder, now)
  if replay.len > 0:
    return WriteDoorResult(door: wdRefuse, why: replay)
  if covered(books[id], cmd.kind, folder, est):
    return WriteDoorResult(door: wdApply)
  inc books[id].nextId
  let askId = $books[id].nextId
  books[id].parks.add Park(id: askId, cmd: cmd, folder: folder, est: est,
    words: personWords(cmd.kind, est), at: now, project: state.projectDir,
    stamp: stampAt(books[id], folder))
  WriteDoorResult(door: wdAsked, id: askId, words: AskedWords)

proc noteFolder*(state: var AppState; folder, stamp: string) =
  ## The identity of `folder` now. A parked write into it is stale when this
  ## differs from the identity at the park. Does not touch the disk.
  assertUiThread()
  let id = ensureBook(state)
  books[id].stamps[folder] = stamp

proc setAskClock*(state: var AppState; clock: proc (): MonoTime {.closure.}) =
  ## The clock asks are timed by. Nil uses `getMonoTime`. Tests pass one so
  ## they do not sleep.
  assertUiThread()
  books[ensureBook(state)].clock = clock

proc setAskEstimate*(state: var AppState; estimate: proc (
    cmd: Command): WriteEstimate {.closure.}) =
  ## The size a write is judged by. Nil uses `estimateWrite`, which does not
  ## read a file. A test passes one so a grant's ceiling can be named.
  assertUiThread()
  books[ensureBook(state)].estOf = estimate

proc setAskFree*(state: var AppState; free: proc (folder: string): int64 {.closure.}) =
  ## Free bytes already known for a folder. Nil means unknown, which is not a
  ## refusal. The UI thread does not stat the drive; a job still does, on its
  ## own thread, when the write runs.
  assertUiThread()
  books[ensureBook(state)].freeOf = free
