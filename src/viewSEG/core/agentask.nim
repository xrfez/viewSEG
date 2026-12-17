## An agent's write outside the project is parked and asked. The person answers
## Allow once (it is applied), Allow for this run (it is applied, and the same
## kind into the same folder is not asked again until the project changes or
## the program closes), or Refuse (the agent is told). The same command sent
## again while its ask is open gets the same ask. At most 16 asks wait. An
## ask unanswered for ten minutes is refused.
##
## The book cannot be a field of `AppState`: it holds a `Command`, and this
## module imports the state. `askBook` is the key. Nothing here reads a file.

import std/[macros, monotimes, tables, times]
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

  Park = object
    id: string
    cmd: Command
    folder: string
    words: string
    at: MonoTime
    project: string
    choice: AskAnswer

  Book = object
    parks: seq[Park]
    grants: seq[Grant]
    nextId: int
    seenProject: string
    hasSeen: bool
    clock: proc (): MonoTime {.closure.}

const
  AskWait = initDuration(minutes = 10)
  AskCap = 16
  AskedWords* =
    "The user is asked in the Messages window. It is refused in ten minutes if it is " &
    "still unanswered. Call wait, then read the messages."
  CapSentence = "Too many asks are open (16). Answer one, or wait until one is refused."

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

func whereOf(folder: string): string =
  if folder.len > 0: " in " & folder else: ""

func refusedLine(kind, folder, why: string): string =
  let where = whereOf(folder)
  if why.len == 0: "The user refused: \"" & kind & "\"" & where & "."
  else: "The user refused: " & why & ": \"" & kind & "\"" & where & "."

func allowedLine(how, kind, folder: string): string =
  "The user allowed this " & how & ": \"" & kind & "\"" & whereOf(folder) & "."

func personWords(kind, folder: string): string =
  result = "\"" & kind & "\""
  if folder.len > 0: result.add ", into " & folder
  result.add ". Allow once, allow for this run, or refuse."

func covered(b: Book; kind: CommandKind; folder: string): bool =
  for g in b.grants:
    if g.kind == kind and g.folder == folder: return true
  false

proc say(state: var AppState; severity: Severity; text: string) =
  state.report(severity, "agent", text)

proc sync(state: var AppState; id: int) =
  ## Drops grants and refuses a waiting write when the project changed.
  let dir = state.projectDir
  if not books[id].hasSeen:
    books[id].seenProject = dir
    books[id].hasSeen = true
    return
  if books[id].seenProject == dir: return
  for p in books[id].parks:
    say(state, sevWarning, refusedLine($p.cmd.kind, p.folder,
      "the project changed while this was waiting"))
  books[id].parks.setLen(0)
  books[id].grants.setLen(0)
  books[id].seenProject = dir

proc expire(state: var AppState; id: int) =
  let now = nowOf(books[id])
  var i = 0
  while i < books[id].parks.len:
    let p = books[id].parks[i]
    if p.choice == aaNone and now - p.at >= AskWait:
      say(state, sevWarning, refusedLine($p.cmd.kind, p.folder, "no answer in ten minutes"))
      books[id].parks.delete(i)
    else:
      inc i

proc takeLiveArrangement*(state: var AppState; live: proc (): string {.closure.}) =
  ## Copies the toolkit's arrangement into `state` before a New that reads it.
  ## Nil, or empty, leaves the copy `state` already has. It is taken as a window's,
  ## so it is saved, as New from the window does.
  if live == nil: return
  let text = live()
  if text.len > 0 and text != state.arrangement:
    state.apply Command(kind: ckLayout, arrangement: text, origin: coWindow)

proc applyChoices(state: var AppState; id: int; live: proc (): string {.closure.} = nil) =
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
    case p.choice
    of aaNone: discard
    of aaRefuse:
      say(state, sevWarning, refusedLine($p.cmd.kind, p.folder, ""))
    of aaOnce, aaRun:
      if p.choice == aaRun:
        books[id].grants.add Grant(kind: p.cmd.kind, folder: p.folder)
      let how = if p.choice == aaOnce: "once" else: "for the run"
      say(state, sevInfo, allowedLine(how, $p.cmd.kind, p.folder))
      inc state.askPass
      if p.cmd.kind == ckNewProject: state.takeLiveArrangement(live)
      try:
        state.apply(p.cmd)
      finally:
        dec state.askPass

proc openAsks*(state: AppState): seq[OpenAsk] =
  ## The writes waiting for an answer: kind, folder, and words a person can
  ## read. Empty when this state has none.
  assertUiThread()
  if state.askBook == 0 or state.askBook notin books: return
  for p in books[state.askBook].parks:
    if p.choice == aaNone:
      result.add OpenAsk(id: p.id, kind: $p.cmd.kind, folder: p.folder, words: p.words)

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

proc takeAsks*(state: var AppState; live: proc (): string {.closure.} = nil) =
  ## Refuses an ask the project left behind or that waited ten minutes, and
  ## applies an allowed one through `apply`. `live`, when it returns text, is
  ## the arrangement a New copies. Call it once per frame.
  assertUiThread()
  if state.askBook == 0 or state.askBook notin books: return
  let id = state.askBook
  sync(state, id)
  expire(state, id)
  applyChoices(state, id, live)

func sameValue[T](a, b: T): bool =
  ## Field equality. A NaN equals a NaN: a left-out taper parameter is NaN, and
  ## `==` is false for it.
  when T is SomeFloat:
    a == b or (a != a and b != b)
  elif T is seq:
    if a.len != b.len: return false
    for i in 0 ..< a.len:
      if not sameValue(a[i], b[i]): return false
    true
  elif T is array:
    for i in low(a) .. high(a):
      if not sameValue(a[i], b[i]): return false
    true
  elif T is object or T is tuple:
    when compiles(for x, y in fields(a, b): discard (x, y)):
      for x, y in fields(a, b):
        if not sameValue(x, y): return false
      true
    else:
      a == b
  else:
    a == b

macro equalBranch(a, b: typed): bool =
  ## Whether the active branch's fields are equal. `a` and `b` are the same kind.
  let def = bindSym("Command").getImpl
  var recCase: NimNode
  for n in def[2][2]:
    if n.kind == nnkRecCase: recCase = n
  if recCase == nil: error("Command is not a variant")
  result = nnkCaseStmt.newTree(newDotExpr(a, ident"kind"))
  proc namesOf(n: NimNode): seq[NimNode] =
    for i in 0 ..< n.len - 2:
      if n[i].kind == nnkPragmaExpr: result.add n[i][0]
      elif n[i].kind == nnkPostfix: result.add n[i][1]
      elif n[i].kind == nnkIdent: result.add n[i]
  proc addFields(body: NimNode; checks: var NimNode) =
    if body.kind == nnkIdentDefs:
      for name in namesOf(body):
        checks.add quote do:
          if not sameValue(`a`.`name`, `b`.`name`): return false
    elif body.kind in {nnkRecList, nnkStmtList}:
      for c in body: addFields(c, checks)
  for i in 1 ..< recCase.len:
    let branch = recCase[i]
    if branch.kind != nnkOfBranch: error("Command has an else branch", branch)
    var ofb = nnkOfBranch.newTree()
    for j in 0 ..< branch.len - 1: ofb.add branch[j]
    var checks = newStmtList()
    addFields(branch[^1], checks)
    checks.add newLit(true)
    ofb.add checks
    result.add ofb

func sameCommand(a, b: Command): bool =
  ## Kind and every argument. Destination is not the identity.
  a.origin == b.origin and a.kind == b.kind and equalBranch(a, b)

func sameOpen(p: Park; cmd: Command): bool =
  ## One ask: the same command, still unanswered.
  p.choice == aaNone and sameCommand(p.cmd, cmd)

proc considerAsk*(state: var AppState; cmd: Command; words = ""): WriteDoorResult =
  ## Parks `cmd` until the person allows it. A grant of this kind covers it.
  ## Does not apply it. The same command already waiting returns that ask.
  assertUiThread()
  let id = ensureBook(state)
  sync(state, id)
  let folder = grantFolder(cmd)
  for p in books[id].parks:
    if sameOpen(p, cmd):
      return WriteDoorResult(door: wdAsked, id: p.id, words: AskedWords)
  if covered(books[id], cmd.kind, folder):
    return WriteDoorResult(door: wdApply)
  var open = 0
  for p in books[id].parks:
    if p.choice == aaNone: inc open
  if open >= AskCap:
    return WriteDoorResult(door: wdRefuse, why: CapSentence)
  inc books[id].nextId
  let askId = $books[id].nextId
  let said = if words.len > 0: words & " Allow once, allow for this run, or refuse."
    else: personWords($cmd.kind, folder)
  books[id].parks.add Park(id: askId, cmd: cmd, folder: folder, words: said,
    at: nowOf(books[id]), project: state.projectDir)
  WriteDoorResult(door: wdAsked, id: askId, words: AskedWords)

proc considerWrite*(state: var AppState; cmd: Command): WriteDoorResult =
  ## Parks `cmd` when no grant covers it. Does not apply it. Below `alWrite`
  ## the level sentence is returned and nothing is parked. The same command
  ## already waiting returns that ask. Past 16 open asks, a sentence.
  assertUiThread()
  if state.agentLevel < alWrite:
    return WriteDoorResult(door: wdRefuse, why: doorWords(cmd.kind, state.agentLevel, nWrite))
  let id = ensureBook(state)
  sync(state, id)
  let folder = grantFolder(cmd)
  for p in books[id].parks:
    if sameOpen(p, cmd):
      return WriteDoorResult(door: wdAsked, id: p.id, words: AskedWords)
  if covered(books[id], cmd.kind, folder):
    return WriteDoorResult(door: wdApply)
  var open = 0
  for p in books[id].parks:
    if p.choice == aaNone: inc open
  if open >= AskCap:
    return WriteDoorResult(door: wdRefuse, why: CapSentence)
  inc books[id].nextId
  let askId = $books[id].nextId
  books[id].parks.add Park(id: askId, cmd: cmd, folder: folder,
    words: personWords($cmd.kind, folder), at: nowOf(books[id]), project: state.projectDir)
  WriteDoorResult(door: wdAsked, id: askId, words: AskedWords)

proc setAskClock*(state: var AppState; clock: proc (): MonoTime {.closure.}) =
  ## The clock asks are timed by. Nil uses `getMonoTime`. Tests pass one so
  ## they do not sleep.
  assertUiThread()
  books[ensureBook(state)].clock = clock
