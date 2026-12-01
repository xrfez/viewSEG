## Asks before an agent writes a file outside the project.
##
## All of this is UI-thread state, with no lock, except the notes a size job
## posts (`deliverMeasure`): that seq is locked, and the UI thread takes it.
## A write at `alWrite` that no grant covers is parked, not applied, and the
## command is answered at once. An allow applies the parked command on a later
## frame through `apply`, the same path as any command. Two waiting commands
## are one ask only when the commands are equal (kind and every argument). A
## refused ask is replayed on the paths written and the named source. A grant is for this
## run: the same kind, the same folder, up to the size that was allowed. A
## larger estimate asks again. An unknown size is not a ceiling and is not
## within one: allowing it for the run stores no grant. Grants and parks are
## cleared on a level change, a project change, or quit. Free space is read
## again when an allowed write is applied.
##
## The book cannot be a field of `AppState`: it holds a `Command`, and this
## module imports the state. `askBook` is the key. Nothing here stats a drive
## or a folder. A size job does, on its own thread, and posts what it read.

import std/[locks, macros, monotimes, tables, times]
import agentlevel, state, writeest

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
    runOffered*: bool ## a run grant is on offer; false when the size or folder is unknown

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
    bytes: int64 ## below 0: the size was unknown; such a grant is not stored

  Refusal = object
    kind: CommandKind
    dest: string   ## every path written, as `writeDest`
    source: string ## the named source file; "" when the command names none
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
    filePath: string
    fileSize: int64
    fileTime: int64
    fileSeen: bool
    stamped: bool
    runOffered: bool
    verifying: bool
    verifyToken: int
    haveCheck: bool
    check: MeasureNote

  Armed = object
    token: int
    kind: CommandKind
    folder: string
    source: string
    ready: bool
    note: MeasureNote

  Book = object
    parks: seq[Park]
    grants: seq[Grant]
    refusals: seq[Refusal]
    stamps: Table[string, string]
    armed: seq[Armed]
    nextId: int
    nextToken: int
    held: bool
    seenLevel: AgentLevel
    seenProject: string
    hasSeen: bool
    clock: proc (): MonoTime {.closure.}
    estOf: proc (cmd: Command): WriteEstimate {.closure.}
    freeOf: proc (folder: string): int64 {.closure.}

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
  measureLock: Lock
  measureMail: seq[MeasureNote]

proc postMeasure(note: MeasureNote) {.nimcall, gcsafe, raises: [].} =
  {.cast(gcsafe).}:
    withLock measureLock:
      measureMail.add note

initLock(measureLock)
deliverMeasure = postMeasure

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

proc measuredOf(b: Book; cmd: Command): tuple[have: bool; note: MeasureNote] =
  let folder = grantFolder(cmd)
  let source = namedFile(cmd)
  for a in b.armed:
    if a.ready and a.kind == cmd.kind and a.folder == folder and a.source == source:
      return (true, a.note)

proc estimateOf(b: Book; cmd: Command): WriteEstimate =
  if not b.estOf.isNil: return b.estOf(cmd)
  let found = measuredOf(b, cmd)
  if found.have and found.note.exact:
    result = estimateWrite(cmd)
    result.bytes = found.note.bytes
    result.figure = fgExact
    if result.folder.len == 0 and found.note.folder.len > 0:
      result.folder = found.note.folder
    if result.files == 0: result.files = 1
    return
  estimateWrite(cmd)

proc freeBytes(b: Book; folder: string): int64 =
  ## A figure a caller already holds, or one a size job posted. Below 0 when
  ## none was given. The UI thread does not stat the drive.
  if not b.freeOf.isNil: return b.freeOf(folder)
  for a in b.armed:
    if a.ready and a.note.folder == folder and a.note.free >= 0: return a.note.free
  -1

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

func offersRun(est: WriteEstimate): bool =
  ## A run grant needs a known size and a folder. Unknown, or no folder, is once.
  est.folder.len > 0 and est.bytes >= 0 and est.figure != fgUnknown

func personWords(kind: CommandKind; est: WriteEstimate): string =
  result = "\"" & $kind & "\" would write " & estimateWords(est) & whereOf(est.folder) & ". "
  if offersRun(est):
    result.add "Allow once, allow for this run, or refuse."
  else:
    result.add "Allow once, or refuse. A run grant is not on offer."

func covered(b: Book; kind: CommandKind; folder: string; est: WriteEstimate): bool =
  ## A grant covers the same kind and folder up to its size. An unknown size
  ## is not a ceiling and is not within one.
  if est.bytes < 0 or est.figure == fgUnknown: return false
  for g in b.grants:
    if g.kind != kind or g.folder != folder or g.bytes < 0: continue
    if est.bytes <= g.bytes: return true
  false

func replayOf(b: Book; cmd: Command; now: MonoTime): string =
  ## A refused ask, replayed only for the same kind, paths written and source.
  let dest = writeDest(cmd)
  let source = namedFile(cmd)
  for r in b.refusals:
    if r.kind == cmd.kind and r.dest == dest and r.source == source and now < r.until:
      return r.why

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

proc dropRefusals(id: int) =
  ## A refusal is remembered for ten minutes. After that it is gone, not skipped.
  let now = nowOf(books[id])
  var i = 0
  while i < books[id].refusals.len:
    if now >= books[id].refusals[i].until: books[id].refusals.delete(i)
    else: inc i

proc expire(state: var AppState; id: int) =
  let now = nowOf(books[id])
  var i = 0
  while i < books[id].parks.len:
    let p = books[id].parks[i]
    if p.choice == aaNone and now - p.at >= AskWait:
      let why = refusedLine($p.cmd.kind, p.folder, "no answer in ten minutes")
      say(state, sevWarning, why)
      books[id].refusals.add Refusal(kind: p.cmd.kind, dest: writeDest(p.cmd),
        source: namedFile(p.cmd), until: now + AskWait, why: why)
      books[id].parks.delete(i)
    else:
      inc i

func stillSame(p: Park): bool =
  ## What the verify job read, against what was parked. A folder or a source
  ## that changed is not the write that was allowed.
  if p.stamped and p.check.folderStamp != p.stamp: return false
  if p.fileSeen:
    if not p.check.fileSeen: return false
    if p.check.fileSize != p.fileSize or p.check.fileTime != p.fileTime: return false
  true

proc applyChoices(state: var AppState; id: int) =
  var i = 0
  while i < books[id].parks.len:
    if books[id].parks[i].choice == aaNone:
      inc i
      continue
    if books[id].parks[i].fileSeen or books[id].parks[i].stamped:
      if not books[id].parks[i].haveCheck:
        if not books[id].parks[i].verifying:
          inc books[id].nextToken
          let token = books[id].nextToken
          books[id].parks[i].verifying = true
          books[id].parks[i].verifyToken = token
          let folder = books[id].parks[i].folder
          let source = books[id].parks[i].filePath
          state.startWriteMeasure(id, token, folder, source, checking = true)
        inc i
        continue
      if not stillSame(books[id].parks[i]):
        let p = books[id].parks[i]
        let why = if p.stamped and p.check.folderStamp != p.stamp:
            "the folder changed while this was waiting"
          else: "the file changed while this was waiting"
        say(state, sevWarning, refusedLine($p.cmd.kind, p.folder, why))
        books[id].parks.delete(i)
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
    let free = if p.haveCheck: p.check.free else: freeBytes(books[id], p.folder)
    if overFree(p.est, free):
      say(state, sevWarning, overSpaceSentence(p.est, free))
      continue
    case p.choice
    of aaNone: discard
    of aaRefuse:
      let why = refusedLine($p.cmd.kind, p.folder, "")
      say(state, sevWarning, why)
      books[id].refusals.add Refusal(kind: p.cmd.kind, dest: writeDest(p.cmd),
        source: namedFile(p.cmd), until: nowOf(books[id]) + AskWait, why: why)
    of aaOnce, aaRun:
      if p.choice == aaRun and p.runOffered:
        books[id].grants.add Grant(kind: p.cmd.kind, folder: p.folder, bytes: p.est.bytes)
      let how = if p.choice == aaOnce or not p.runOffered: "once" else: "for the run"
      say(state, sevInfo, allowedLine(how, $p.cmd.kind, p.folder))
      inc state.askPass
      try:
        state.apply(p.cmd)
      finally:
        dec state.askPass

proc noteFolder*(state: var AppState; folder, stamp: string)

proc takeMeasures*(state: var AppState) =
  ## Takes what size jobs posted. A folder stamp is recorded, so a parked write
  ## into that folder is stale when it differs. Does not stat.
  assertUiThread()
  var notes: seq[MeasureNote] = @[]
  withLock measureLock:
    notes = move measureMail
    measureMail = @[]
  if notes.len == 0: return
  if state.askBook == 0 or state.askBook notin books: return
  let id = state.askBook
  for n in notes:
    if n.book != id: continue
    if n.checking:
      for i, p in books[id].parks.mpairs:
        if p.verifying and p.verifyToken == n.token:
          p.haveCheck = true
          p.verifying = false
          p.check = n
      continue
    for a in books[id].armed.mitems:
      if a.token == n.token:
        a.ready = true
        a.note = n
    if n.folder.len > 0 and n.folderStamp.len > 0:
      state.noteFolder(n.folder, n.folderStamp)

proc openAsks*(state: AppState): seq[OpenAsk] =
  ## The writes waiting for an answer: kind, folder, estimate, and words a
  ## person can read. Empty when this state has none.
  assertUiThread()
  if state.askBook == 0 or state.askBook notin books: return
  for p in books[state.askBook].parks:
    if p.choice == aaNone:
      result.add OpenAsk(id: p.id, kind: $p.cmd.kind, folder: p.folder,
        estimate: estimateWords(p.est), words: p.words, runOffered: p.runOffered)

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
  state.takeMeasures()
  if state.askBook == 0 or state.askBook notin books: return
  let id = state.askBook
  sync(state, id)
  dropRefusals(id)
  refuseStaleFolders(state, id)
  expire(state, id)
  applyChoices(state, id)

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

proc considerWrite*(state: var AppState; cmd: Command): WriteDoorResult =
  ## Parks `cmd` when no grant covers it. Does not apply it. Below `alWrite`
  ## the level sentence is returned and nothing is parked. Over a known free
  ## figure, the short-drive sentence is returned and nothing is parked. The
  ## same command already waiting returns that ask. Past 16 open asks, a sentence.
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
  dropRefusals(id)
  let now = nowOf(books[id])
  let replay = replayOf(books[id], cmd, now)
  if replay.len > 0:
    return WriteDoorResult(door: wdRefuse, why: replay)
  for p in books[id].parks:
    if sameOpen(p, cmd):
      return WriteDoorResult(door: wdAsked, id: p.id, words: AskedWords)
  if covered(books[id], cmd.kind, folder, est):
    return WriteDoorResult(door: wdApply)
  var open = 0
  for p in books[id].parks:
    if p.choice == aaNone: inc open
  if open >= AskCap:
    return WriteDoorResult(door: wdRefuse, why: CapSentence)
  inc books[id].nextId
  let askId = $books[id].nextId
  let found = measuredOf(books[id], cmd)
  var seen = false
  var fileSize, fileTime = 0'i64
  var filePath = ""
  if found.have and found.note.fileSeen:
    seen = true
    fileSize = found.note.fileSize
    fileTime = found.note.fileTime
    filePath = found.note.filePath
  let known = folder in books[id].stamps
  books[id].parks.add Park(id: askId, cmd: cmd, folder: folder, est: est,
    words: personWords(cmd.kind, est), at: now, project: state.projectDir,
    stamp: stampAt(books[id], folder), filePath: filePath, fileSize: fileSize,
    fileTime: fileTime, fileSeen: seen, stamped: known, runOffered: offersRun(est))
  WriteDoorResult(door: wdAsked, id: askId, words: AskedWords)

proc noteFolder*(state: var AppState; folder, stamp: string) =
  ## The identity of `folder` now. A parked write into it is stale when this
  ## differs from the identity at the park. Does not touch the disk. A size
  ## job's folder stamp is what calls this in production.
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
  ## read a file, or a size job's figure when one was posted. A test passes one
  ## so a grant's ceiling can be named. While one is set, no size job is armed.
  assertUiThread()
  books[ensureBook(state)].estOf = estimate

proc setAskFree*(state: var AppState; free: proc (folder: string): int64 {.closure.}) =
  ## Free bytes already known for a folder. Nil means unknown, which is not a
  ## refusal, unless a size job posted a figure. The UI thread does not stat
  ## the drive.
  assertUiThread()
  books[ensureBook(state)].freeOf = free

proc askEstimateInjected*(state: AppState): bool =
  ## Whether a test named the estimate. A size job is not armed while it has.
  state.askBook != 0 and state.askBook in books and not books[state.askBook].estOf.isNil

proc sizingWrites*(state: AppState): bool =
  ## A size job runs before the door when free space is installed and the test
  ## has not named the estimate itself.
  driveInstalled() and not askEstimateInjected(state)

proc markHeld*(state: var AppState) =
  ## The command call is held for a size job. The next `takeHeld` clears it.
  assertUiThread()
  books[ensureBook(state)].held = true

proc takeHeld*(state: var AppState): bool =
  ## Whether the last command call is held for a size job. Clears the flag.
  assertUiThread()
  if state.askBook == 0 or state.askBook notin books: return false
  result = books[state.askBook].held
  books[state.askBook].held = false

proc writePending*(state: AppState): bool =
  ## Whether a command call is held for a size job.
  state.askBook != 0 and state.askBook in books and books[state.askBook].held

proc armMeasure*(state: var AppState; cmd: Command): tuple[book, token: int] =
  ## Records that `cmd` waits on a size job. The token is not an ask id.
  assertUiThread()
  let id = ensureBook(state)
  inc books[id].nextToken
  let token = books[id].nextToken
  books[id].armed.add Armed(token: token, kind: cmd.kind, folder: grantFolder(cmd),
    source: namedFile(cmd))
  (id, token)

proc measureArmed*(state: AppState; cmd: Command): bool =
  if state.askBook == 0 or state.askBook notin books: return false
  let folder = grantFolder(cmd)
  let source = namedFile(cmd)
  for a in books[state.askBook].armed:
    if a.kind == cmd.kind and a.folder == folder and a.source == source: return true

proc measureReady*(state: AppState; cmd: Command): bool =
  if state.askBook == 0 or state.askBook notin books: return false
  let folder = grantFolder(cmd)
  let source = namedFile(cmd)
  for a in books[state.askBook].armed:
    if a.ready and a.kind == cmd.kind and a.folder == folder and a.source == source:
      return true

proc measureBusy*(state: AppState): bool =
  if state.askBook == 0 or state.askBook notin books: return false
  for a in books[state.askBook].armed:
    if not a.ready: return true
