## Jobs: work that would block the UI thread, run in the background in
## three lanes, visibly, while the user keeps working.
##
## - **Lanes.** The *interactive* lane runs short work the user is waiting on
##   (open, sort, join); the *background* lane runs long work (whole-file QC,
##   conversion, stack, export, workflows); the *hashes* lane reads files
##   whole for their identity (a hash of every byte), seconds for a large
##   file and minutes on a share, so that the background work never waits
##   behind it. Each lane has its own runner thread and its own queue, so a
##   long job of one lane never delays another lane's. Within a lane, jobs
##   run one at a time, in queue order.
## - **States.** A job is queued, then running, then done, failed or
##   cancelled. A queued job can be moved in its queue (`reorder`) or
##   cancelled with `cancel`, which keeps its row. `remove` cancels a waiting
##   project open or grid count and drops its row. A running job can be asked
##   to stop (`cancel`). A finished job stays listed until it is
##   removed or the history is full (`initJobs(historyLimit)`), so the Jobs window can show
##   it. Ordered survey steps keep their queue position. A job's owner can cancel
##   a queued survey fill during replacement with `cancel(force = true)`.
##   `stop` still cancels protected jobs.
## - **Files.** A job names the files it reads and the files it needs to
##   itself (`JobSpec.reads`, `exclusive`). A job does not start while a
##   running job, or a job queued ahead of it in its lane, holds one of its
##   files in a way that conflicts: reading is shared, exclusive use is not.
##   A job that cannot start yet does not hold up the jobs behind it that
##   can. Files are compared as given: pass the path the file was opened
##   with.
## - **Holds.** A reader that is not a job (a trace panel's thread) holds
##   the file instead (`hold`, then `release`): a job that needs the file to
##   itself does not start while it is held. A hold is refused while a job
##   that needs the file to itself is queued or running, so a stream of
##   readers never keeps such a job waiting; also once such a job is
##   abandoned (below), until its work comes back: it may still be changing
##   the file's keys (a geometry join, one step that no cancel stops).
## - **Progress and cancel.** The work gets a `JobContext`: it reports
##   progress (`progress`, `setPhase`) and checks `cancelled`, or calls
##   `checkCancelled`, which raises `JobCancelledError`. `progress` returns
##   false once a cancel is asked for, so it serves as parseSEG's `Progress`
##   callback. Work about to start a step that must not stop halfway calls
##   `commit`: a cancel asked for later is refused.
## - **Outcome.** Work that returns is done. Work that raises a
##   `CatchableError` failed, with the exception's message, unless a cancel
##   was asked for first or it raised `JobCancelledError`: then it is
##   cancelled. A `ReportedJobError` leaves reporting to the operation.
##   A `Defect` is a bug and ends the program.
## - **Work that does not answer** (a network drive that stopped answering
##   holds its thread in the kernel, where no cancel reaches it). A running
##   job *beats* each time it reports (`progress`, `setPhase`); one that has
##   not beaten for `StallAfter` is not answering (`notAnsweringFor`), timed
##   on `fs.now`. `tend`, once a frame, gives its lane a new runner when work
##   waits behind it (the job stays running, and its result is taken if it
##   comes), and *abandons* it once a cancel was asked for and it has not
##   stopped within `CancelGrace` (or at once when it does not answer): it is
##   cancelled, its result dropped, and its files stay held until its work
##   comes back, so that nothing that reads them is closed under it. A runner
##   left so ends after that job.
## - **Item batches.** Work made of independent items (the files of a folder)
##   runs them on several threads with `parallelItems`; the pool is shared by
##   the lanes, and `setItemThreads` sets how many threads one batch uses
##   (`core/itempool`).
##
## `Jobs` belongs to the UI thread: call its procs from there. They hold one
## lock for a few microseconds and never wait for a job, except `stop`. It
## waits until a deadline for running jobs to see their cancel and accepts
## no further job. If any runner is still out, `stop` returns false and its
## memory stays with it to the end of the process. The work runs on the
## lane's thread, which is marked as a worker (`core/threads`). The work
## closure is moved to that thread and destroyed there, so it must not share
## a `ref` with the UI thread: it is given values and addresses, and the procs
## that make it carry `jobMaker`, which refuses a parameter whose type holds a
## `ref`, a closure or a closure iterator, a `var` parameter included. The
## check reads each type as the compiler finally has it (a generic instance by
## its own fields). Two things are by design. An address (`ptr`, `pointer`)
## is not followed: what it points to may hold a `ref`, and the submitter
## keeps it alive (`holdRef`) until the work is back. And a shape of type the
## check does not know stops the build with a sentence that says so, instead
## of passing for one that holds no `ref`: name it in `refAt`. A maker that
## still shares a `ref` names that parameter on `{.jobMaker: shares(name).}`;
## a parameter not named there is refused, and so is a name that holds no
## `ref`. Those names are `SharedRefRows` in `tests/tjobrefs.nim`, a list
## that only shrinks. Work that hands
## objects to the UI thread calls `clearCycleRoots` before it posts them; the
## runner calls it after every job (`core/threads`, "Handing objects to
## another thread").

import std/[atomics, locks, macros, monotimes, options, os, sequtils, strutils, times]
import filesystem, itempool, threads

export monotimes, options
export JobCancelledError # from `threads`: a job that raises it is cancelled
export itempool

const
  DefaultJobHistory* = 100 ## finished jobs kept by `initJobs()`
  StallAfter* = initDuration(seconds = 3)
    ## a running job that has not reported for this long is not answering
  CancelGrace* = initDuration(seconds = 1)
    ## how long a cancelled job that still answers has to stop before it is abandoned
  JobStopWait* = initDuration(milliseconds = 800)
    ## how long `stop` waits, by default, for the running jobs to see their cancel

type
  JobId* = distinct int
    ## Names a job; never reused within one `Jobs`.

const NoJob* = JobId(-1) ## names no job

type
  JobLane* = enum
    jlInteractive = "interactive" ## short work the user is waiting on
    jlBackground = "background"   ## long work the user does not wait on
    jlHashes = "hashes"
      ## files read whole for their identity: a lane of their own, so that a
      ## large file's hash never holds the background work
    jlOriginals = "originals"
      ## a project's survey originals looked at (one may be read whole, on a
      ## share): a lane of their own, so that it holds neither a data file's
      ## hash nor the background work
    jlPeeks = "peeks"
      ## a file's headers read for what they say (a survey file's units, the
      ## kind of recording of each listed file): a lane of their own, so that
      ## a file on a drive that does not answer holds no open and no import

  JobState* = enum
    jsQueued = "queued"
    jsRunning = "running"
    jsDone = "done"
    jsFailed = "failed"
    jsCancelled = "cancelled"

  ReportedJobError* = object of CatchableError
    ## Fails a job whose operation reports its own error.

  RefusedJobError* = object of ReportedJobError
    ## Rejects the whole request. The operation reports the failure and rolls back
    ## even the items it had already marked unreadable.

  JobRemoval* = enum
    ## The outcome of a removal, decided while the queue is locked.
    jrMissing  ## the job is no longer listed
    jrRunning  ## the job is running and can be asked to stop
    jrRequired ## the job cannot be removed while active
    jrFinished ## removal was for a waiting job and the job has finished
    jrRemoved  ## its row was removed

  JobSpec* = object
    ## What a job is.
    title*: string          ## in plain words: "Open survey.sgy"
    lane*: JobLane
    reads*: seq[string]     ## files it reads; other jobs may read them too
    exclusive*: seq[string] ## files it needs to itself: no other job may use them meanwhile
    auto*: bool
      ## started by the program, not by a command of the user: its end is not
      ## announced when it went well (a failure is)
    cancellable*: bool = true
      ## false for protected work, which can be removed after it finishes.
      ## Before the work commits, its owner can use `cancel(force = true)` to retire it.
    ordered*: bool
      ## A step of ordered work. The Jobs window leaves its queue position and cancellation
      ## to the operation that submitted it.
    userWrite*: bool
      ## Work the user ordered that writes: a project change or a quit asks before
      ## stopping it (`app/leaveask`).
    showWaitingRemove*: bool
      ## Allow removal while this job waits and can be cancelled.

  JobProgress* = object
    ## How far a job is: `done` of `total` units (bytes, traces), and the
    ## part it is in. `total` 0 means unknown.
    done*, total*: int64
    phase*: string
    since*: MonoTime ## when the job, or its phase, started; zero while queued

  JobInfo* = object
    ## What the Jobs window and the status bar show about a job.
    id*: JobId = NoJob
    spec*: JobSpec
    state*: JobState
    progress*: JobProgress
    error*: string                               ## why it failed; "" otherwise
    errorReported*: bool                         ## the operation reports its own error
    refused*: bool                               ## the worker rejected the whole request
    cancelRequested*: bool                       ## a cancel was asked for while it ran
    queuedAt*, startedAt*, finishedAt*: MonoTime ## zero until they happen
    cancelAt*: MonoTime                          ## when the cancel was asked for (`fs.now`); zero for none
    beat*: MonoTime
      ## when the running work last reported (`fs.now`): `notAnsweringFor`
    abandoned*: bool
      ## cancelled while it did not answer: left to end on its own, its result dropped

  JobContext* = object
    ## What a job's work uses to report progress and to see a cancel. Valid
    ## while the work runs; it may be captured by callbacks the work makes,
    ## as long as they do not outlive the work.
    q: ptr JobsObj
    id: JobId = NoJob

  JobWork* = proc (ctx: JobContext) {.closure, gcsafe.}
    ## The work of a job, run on its lane's thread.

  JobHeld* = object
    ## A job just submitted and the object it was given by address. `job` is `NoJob`
    ## and `pin` nil when nothing was submitted. The caller keeps `pin` alive until
    ## that job's work is back (`holdRef`); `holdRef` of `NoJob` or nil holds nothing.
    job*: JobId = NoJob
    pin*: RootRef

  JobHook* = proc (id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].}
    ## Tests (`setJobHook`): called on the job's thread each time its work
    ## names a phase (`setPhase`, after the phase is listed; `back` false),
    ## and once its work has returned (`back` true). It may block, as a long
    ## step would hold the thread there.

  JobRec = object
    info: JobInfo
    work: JobWork   ## nil once taken by the runner, or once the job finished
    committed: bool ## a running job reached a step that must finish

  RunnerObj = object
    ## A lane's runner thread, in shared memory of its own: a runner left to
    ## its job (`tend`) outlives its place in the lane. Fields under the
    ## jobs' lock.
    thread: Thread[RunnerArg]
    lane: JobLane
    job: JobId = NoJob ## the job it runs; `NoJob` while it picks
    abandoned: bool
      ## its job was abandoned (`tend`): listed cancelled already
    held: seq[string] ## its job was abandoned: the holds to end when its work is back
    exclusive: seq[string]
      ## of those, the files its job needed to itself: no reader meanwhile
    ended, joined: bool

  RunnerArg = object
    q: ptr JobsObj
    me: ptr RunnerObj

  JobsObj = object
    ## Shared by the UI thread and the runners; every field under `lock`.
    lock: Lock
    changed: Cond                          ## broadcast on every change a runner may wait for
    recs: seq[JobRec]                      ## every job not removed, in submission order
    queue: array[JobLane, seq[JobId]]      ## the queued jobs of each lane, in run order
    finished: seq[JobInfo]                 ## finished since the last `takeFinished`
    holds: seq[string]                     ## one entry per `hold` not yet released
    nextId: int
    revision: int
    historyLimit: int
    stopping: bool
    waited: bool                           ## `stop` has waited once: a second stop does not
    current: array[JobLane, ptr RunnerObj] ## the runner each lane's next job runs on
    runners: seq[ptr RunnerObj]            ## every runner started, until joined
    items: ItemPool                        ## the workers of the jobs' item batches (`parallelItems`); its own lock

func `==`*(a, b: JobId): bool {.borrow.}
func `$`*(id: JobId): string = "job " & $int(id)

const
  ElementTypes = ["seq", "array", "openArray", "varargs", "UncheckedArray", "var", "sink", "lent"]
    ## built-in types that hold what their last argument is
  FreeTypes = ["range", "set", "typeDesc"]
    ## built-in types that never hold a `ref`
  FreeKinds = {ntyBool, ntyChar, ntyInt..ntyUInt64, ntyString, ntyCString, ntyPointer}
    ## the built-in named types that never hold a `ref`
  NoEnvironment = ["nimcall", "cdecl", "stdcall", "safecall", "syscall", "fastcall", "thiscall",
    "noconv", "inline"]
    ## a proc type of these calling conventions is an address alone

type RefWalk = object
  ## One walk of a job maker's parameter type (`refAt`).
  param: NimNode    ## the parameter: where a shape the walk does not know is reported
  seen: seq[string] ## the named types entered so far, by `typeKey`: each is read once

proc unknownShape(t: NimNode; at: string; walk: RefWalk) {.noreturn.} =
  error("`jobMaker` cannot tell whether `" & t.repr & "` (at `" & at & "`, " & $t.kind &
    ") holds a `ref`: it does not know this shape of type, and a shape it does not know " &
    "stops the build. Name it in `refAt` (core/jobs.nim), as free of a `ref` or as walked.",
    walk.param)

proc typeKey(t: NimNode): string =
  ## What tells one instantiated type from another: two types of one name, from two
  ## modules, differ by their symbols' hashes.
  if t.kind == nnkSym: result = t.strVal & "/" & t.signatureHash
  elif t.len == 0: result = t.repr
  else:
    result = $t.kind & "("
    for part in t: result.add typeKey(part) & ","
    result.add ")"

proc refAt(t: NimNode; at: string; walk: var RefWalk): string =
  ## Where a value of type `t`, reached as `at`, holds a `ref`, a closure or a closure
  ## iterator ("" for none). Only INSTANTIATED types are read: a named type or a generic
  ## instance (`Box[int]`) is asked for its implementation (`getTypeImpl`), where every
  ## field has its final type, never for a generic type's body, which is source (`when`,
  ## `typeof(...)`, type parameters). Walked: object fields (inherited and in every case
  ## branch), tuple fields, the elements of `ElementTypes`, a distinct type's base. Free of
  ## a `ref`, by name: `FreeKinds`, `FreeTypes`, an enum, a `ptr` (an address is not
  ## followed: the submitter keeps what it points to alive, `holdRef`) and a proc type of a
  ## `NoEnvironment` convention. The hand-over types pass by their own fields, with no
  ## list: `Poster` and `RecordsAccess` hold a `ptr` whose count is atomic (`core/inbox`,
  ## `StoreLink`). Any other shape stops the build (`unknownShape`): none is taken for
  ## "no ref".
  result = ""
  let named = t.kind in {nnkSym, nnkBracketExpr}
  let impl = if named: t.getTypeImpl else: t
  if named and (impl.kind != t.kind or impl.repr != t.repr):
    # a named type or a generic instance: read once (only these can hold themselves)
    let key = typeKey(t)
    if key notin walk.seen:
      walk.seen.add key
      result = refAt(impl, at, walk)
  else: # a shape that is its own implementation: a built-in type, or a part of one read above
    let head = if t.kind == nnkBracketExpr and t[0].kind == nnkSym: t[0].strVal else: ""
    let builtin = if t.kind == nnkSym: t.typeKind else: ntyNone
    if t.kind == nnkRefTy: result = at
    elif t.kind == nnkIteratorTy: result = at & " (a closure iterator's environment)"
    elif t.kind == nnkProcTy:
      var plain = false # a calling convention that carries no environment
      for pragma in t[1]:
        if NoEnvironment.anyIt(pragma.eqIdent(it)): plain = true
      if not plain: result = at & " (a closure's environment)"
    elif t.kind in {nnkPtrTy, nnkEnumTy, nnkNilLit} or builtin in FreeKinds or
        head in FreeTypes:
      discard # an address, an enum, an empty case branch, a value
    elif head in ElementTypes: result = refAt(t[^1], at & "[]", walk)
    elif t.kind in {nnkDistinctTy, nnkOfInherit, nnkVarTy}: result = refAt(t[0], at, walk)
    elif t.kind in {nnkOfBranch, nnkElse}:
      result = refAt(t[^1], at, walk) # the fields, not the branch's values
    elif t.kind == nnkObjectTy: # its pragmas, its base, its fields
      for part in [t[1], t[2]]:
        if result.len == 0 and part.kind != nnkEmpty: result = refAt(part, at, walk)
    elif t.kind in {nnkRecList, nnkRecCase, nnkTupleTy, nnkTupleConstr}:
      for part in t:
        if result.len == 0: result = refAt(part, at, walk)
    elif t.kind == nnkIdentDefs:
      var name = t[0]
      if name.kind == nnkPragmaExpr: name = name[0]
      if name.kind == nnkPostfix: name = name[1]
      result = refAt(t[^2], at & "." & name.strVal, walk)
    else: unknownShape(t, at, walk)

proc refIn(param: NimNode; name: string): string =
  ## Where `param`'s type holds a `ref`. `name` is the definition's, not the typed node's:
  ## a `var` parameter arrives as a hidden deref, which has no `strVal`.
  var walk = RefWalk(param: param, seen: @[])
  refAt(param.getTypeInst, name, walk)

macro checkJobParam(maker, name: static string; param: typed) =
  let at = refIn(param, name)
  if at.len > 0:
    let shown = if param.kind == nnkHiddenDeref: "var " & param.getTypeInst.repr
      else: param.getTypeInst.repr
    error("job maker `" & maker & "` takes `" & name & ": " & shown &
      "`, which holds a `ref` at `" & at & "`: a job is given addresses and values, never " &
      "a `ref` the UI thread also holds. Take a `ptr` (`addr x[]`) and pin `x` with " &
      "`holdRef` until the job's work is back.", param)

macro checkJobShares(maker, allowed, declared: static string; params: varargs[typed]) =
  ## Each name of `allowed` is a parameter, and that parameter holds a `ref`.
  ## `declared` is every parameter's name, from the definition: a `var` parameter's
  ## typed node has no `strVal`.
  var want: seq[string] = @[]
  for part in allowed.split(' '):
    if part.len > 0: want.add part
  let names = declared.split(' ')
  var seen: seq[string] = @[]
  for i, p in params:
    let n = names[i]
    var named = false
    for w in want:
      if w.nimIdentNormalize == n.nimIdentNormalize: named = true
    if named:
      seen.add n.nimIdentNormalize
      if refIn(p, n).len == 0:
        error("job maker `" & maker & "` marks `" & n &
          "` on `shares` but it holds no `ref`: drop the name", p)
  for w in want:
    if w.nimIdentNormalize notin seen:
      error("job maker `" & maker & "` marks `" & w &
        "` on `shares` but has no such parameter", params)

proc jobMakerChecks(def: NimNode; allowed: seq[string]): NimNode =
  def.expectKind {nnkProcDef, nnkFuncDef}
  if not def.params[0].eqIdent"JobWork":
    error("`jobMaker` is for a proc that returns a `JobWork`", def.params[0])
  result = def
  let maker = $def.name
  let checks = newStmtList()
  var params: seq[NimNode] = @[]
  var declared: seq[string] = @[]
  var permitted: seq[string] = @[]
  for a in allowed: permitted.add a.nimIdentNormalize
  for defs in def.params[1..^1]:
    for name in defs[0..^3]:
      params.add copyNimTree(name)
      declared.add name.strVal
      if name.strVal.nimIdentNormalize notin permitted:
        checks.add newCall(bindSym"checkJobParam", newLit(maker), newLit(name.strVal),
          copyNimTree(name))
  if allowed.len > 0:
    checks.add newCall(bindSym"checkJobShares", newLit(maker), newLit(allowed.join(" ")),
      newLit(declared.join(" "))).add(params)
  if def.body.kind != nnkEmpty and checks.len > 0:
    var body = def.body
    if body.kind != nnkStmtList: body = newStmtList(body)
    var at = 0 # after the doc comment, which `nim doc` reads first
    while at < body.len and body[at].kind == nnkCommentStmt: inc at
    body.insert(at, checks)
    def.body = body

macro jobMaker*(def: untyped): untyped =
  ## Marks a proc that makes a job's work (returns a `JobWork`) and refuses, at compile
  ## time, a parameter whose type holds a `ref`, a closure or a closure iterator anywhere:
  ## itself, an object's or a tuple's field, a seq's, an array's or an `Option`'s element,
  ## a distinct type's base, a generic instance's fields, a `var` parameter included. The
  ## work runs on another thread and is dropped there, so a `ref` that it and the UI thread
  ## both hold is counted on two threads at once. A job is given values and addresses: the
  ## maker takes a `ptr` (`addr x[]`) and the submitter pins `x` (`holdRef`) until the work
  ## is back. The error names the parameter and where in its type the `ref` is. Every maker
  ## under `src/` carries it (`tests/tjobrefs.nim`).
  ##
  ## By design, an address is not followed: a `ptr` passes whatever it points to. And a
  ## shape of type the check does not know is a compile error that says so (it is never
  ## taken for one without a `ref`).
  ##
  ## `{.jobMaker: shares(name).}` lets through the named parameters, whose types still
  ## hold a `ref` the UI thread holds. Those names are `SharedRefRows` in
  ## `tests/tjobrefs.nim`, a list that only shrinks. A parameter not named there is
  ## refused, and so is a name that is not a parameter or holds no `ref`.
  runnableExamples:
    proc sizeWork(path: string; into: ptr int64): JobWork {.jobMaker.} =
      result = proc (ctx: JobContext) {.gcsafe.} = into[] = path.len
    doAssert not compiles(block:
      proc bad(into: ref int64): JobWork {.jobMaker.} =
        result = proc (ctx: JobContext) {.gcsafe.} = into[] = 1)
  jobMakerChecks(def, @[])

proc shareNames(mark: NimNode): seq[string] =
  ## The parameter names of `{.jobMaker: shares(name).}`.
  if mark.kind == nnkCall and mark[0].kind == nnkIdent and mark[0].eqIdent"shares":
    if mark.len == 1:
      error("`shares` names the parameters that still hold a `ref`", mark)
    for i in 1 ..< mark.len:
      if mark[i].kind != nnkIdent:
        error("`shares` names parameters", mark[i])
      result.add mark[i].strVal
  elif mark.kind == nnkIdent and mark.eqIdent"shares":
    error("`shares` names the parameters that still hold a `ref`", mark)
  else:
    error("`jobMaker` takes one mark, `shares`, naming the ref parameters it still takes",
      mark)

macro jobMaker*(mark, def: untyped): untyped =
  ## `{.jobMaker: shares(name).}`: see the other `jobMaker`.
  jobMakerChecks(def, shareNames(mark))

var jobHook: Atomic[pointer] # a `JobHook`; nil for none (the program)
var skipTakes: Atomic[int] # tests: `takeFinished` calls that leave ends listed

proc setJobHook*(h: JobHook) =
  ## Calls `h` at each phase a job's work names, and when its work has
  ## returned, from now on; nil for none. Tests: a step that takes long (a
  ## join's, which reads no file) is held there, so what happens meanwhile
  ## (a cancel, the quit) is tested without a long job.
  jobHook.store(cast[pointer](h))

proc holdFinished*(n: int) =
  ## Tests: the next `n` calls of `takeFinished` return nothing and leave the
  ## ends listed. Zero for none. A drain then does not apply what those jobs
  ## made, while `active` no longer names them.
  skipTakes.store(n)

template callHook(id: JobId; phase: string; back: bool) =
  let h = cast[JobHook](jobHook.load(moRelaxed))
  if h != nil: h(id, phase, back)

# ------------------------------------------------- shared state, lock held --

func find(q: ptr JobsObj; id: JobId): int =
  for i in 0 ..< q.recs.len:
    if q.recs[i].info.id == id: return i
  -1

func conflicts(a, b: JobSpec): bool =
  ## Whether `a` and `b` may not run at the same time: one needs to itself a
  ## file the other uses.
  for p in a.exclusive:
    if p in b.reads or p in b.exclusive: return true
  for p in b.exclusive:
    if p in a.reads: return true
  false

proc pick(q: ptr JobsObj; lane: JobLane): int =
  ## The position in `lane`'s queue of the first job that may start now; -1
  ## when none may.
  for k in 0 ..< q.queue[lane].len:
    let spec = q.recs[q.find(q.queue[lane][k])].info.spec.addr
    var free = true
    for p in spec.exclusive:
      if p in q.holds: free = false
    for r in q.recs:
      if r.info.state == jsRunning and conflicts(spec[], r.info.spec):
        free = false
        break
    for m in 0 ..< k:
      if not free: break
      if conflicts(spec[], q.recs[q.find(q.queue[lane][m])].info.spec):
        free = false
    if free: return k
  -1

proc prune(q: ptr JobsObj) =
  ## Drops the oldest finished jobs beyond the history limit.
  var finished = 0
  for r in q.recs:
    if r.info.state in {jsDone, jsFailed, jsCancelled}: inc finished
  var i = 0
  while finished > q.historyLimit and i < q.recs.len:
    if q.recs[i].info.state in {jsDone, jsFailed, jsCancelled}:
      q.recs.delete(i)
      dec finished
    else:
      inc i

proc finish(q: ptr JobsObj; i: int; state: JobState; error: string; keepHistory = true) =
  ## Ends job `i` in `state`.
  q.recs[i].info.state = state
  q.recs[i].info.error = error
  q.recs[i].info.finishedAt = getMonoTime()
  q.finished.add q.recs[i].info
  inc q.revision
  if keepHistory: q.prune()
  else: q.recs.delete(i)

proc unqueue(q: ptr JobsObj; i: int) =
  ## Takes queued job `i` out of its lane's queue.
  let lane = q.recs[i].info.spec.lane
  let k = q.queue[lane].find(q.recs[i].info.id)
  q.queue[lane].delete(k)

proc cancelQueued(q: ptr JobsObj; i: int; keepHistory: bool): JobWork =
  # The caller holds the queue lock and releases the work outside it.
  q.unqueue(i)
  result = move q.recs[i].work
  q.finish(i, jsCancelled, "", keepHistory)
  broadcast(q.changed)

# ------------------------------------------------------------------ runner --

proc runner(arg: RunnerArg) {.thread.}

proc startRunner(q: ptr JobsObj; lane: JobLane): bool =
  ## Starts a runner for `lane` and makes it the lane's; lock held. False
  ## when no thread can be made (the lane keeps the runner it has).
  let r = cast[ptr RunnerObj](allocShared0(sizeof(RunnerObj)))
  r.lane = lane
  r.job = NoJob
  try:
    createThread(r.thread, runner, RunnerArg(q: q, me: r))
  except ResourceExhaustedError:
    deallocShared(r)
    return false
  q.runners.add r
  q.current[lane] = r
  true

proc runner(arg: RunnerArg) {.thread.} =
  ## A lane's thread: runs that lane's jobs one at a time until `stop`, or,
  ## once another runner has the lane (`tend`), until its job is done.
  markWorkerThread()
  let q = arg.q
  let me = arg.me
  let lane = me.lane
  # A test delays each job's start (a starved machine). Unset: no wait.
  let jobDelay = block:
    var n = 0
    let v = getEnv("VIEWSEG_JOB_DELAY_MS")
    if v.len > 0:
      try:
        n = parseInt(v)
      except ValueError:
        n = 0
    n
  acquire q.lock
  while q.current[lane] == me:
    var at = q.pick(lane)
    while at < 0 and not q.stopping and q.current[lane] == me:
      wait(q.changed, q.lock)
      at = q.pick(lane)
    if at < 0: break # stopping: `stop` cancelled what was queued
    let id = q.queue[lane][at]
    q.queue[lane].delete(at)
    let i = q.find(id)
    q.recs[i].info.state = jsRunning
    q.recs[i].info.startedAt = getMonoTime()
    q.recs[i].info.progress.since = q.recs[i].info.startedAt
    q.recs[i].info.beat = fs.now()
    me.job = id
    inc q.revision
    var work = move q.recs[i].work
    release q.lock

    var error = ""
    var errorReported, refused = false
    var gaveUp = false
    if jobDelay > 0: sleep jobDelay
    try:
      work(JobContext(q: q, id: id))
    except JobCancelledError:
      gaveUp = true
    except CatchableError as e:
      error = if e.msg.len > 0: e.msg else: $e.name
      errorReported = e of ReportedJobError
      refused = e of RefusedJobError
    work = nil # what the work holds is released here, outside the lock
    clearCycleRoots() # e.g. a caught exception; nothing this thread listed outlives the job
    callHook(id, "", back = true)

    acquire q.lock
    me.job = NoJob
    if me.abandoned:
      # Abandoned (`tend`): already listed as cancelled, and its record may be
      # gone since (removed, or past the history); its files are free now. A
      # job that named no file (a listing) is abandoned too.
      for p in me.held:
        let h = q.holds.find(p)
        if h >= 0: q.holds.delete(h)
      me.held.setLen 0
      me.exclusive.setLen 0
      me.abandoned = false
    else:
      let j = q.find(id) # a running job is never removed or pruned
      let state =
        if gaveUp or (error.len > 0 and q.recs[j].info.cancelRequested): jsCancelled
        elif error.len > 0: jsFailed
        else: jsDone
      q.recs[j].info.errorReported = errorReported
      q.recs[j].info.refused = refused
      q.finish(j, state, if state == jsFailed: error else: "")
    broadcast(q.changed) # its files are free: a job in the other lane may start
  release q.lock
  clearCycleRoots() # and free the list before the thread ends
  withLock q.lock:
    me.ended = true

proc cancelQueuedAndRunning(q: ptr JobsObj): seq[JobWork] =
  ## Lock held. Cancels every queued job and asks every running one to stop,
  ## the non-cancellable kind included. Does not set `stopping`. Wakes the
  ## runners. A job that called `commit` is asked to stop, as `stop` asks it.
  for lane in JobLane:
    for id in q.queue[lane]:
      let i = q.find(id)
      result.add move(q.recs[i].work)
      q.finish(i, jsCancelled, "")
    q.queue[lane].setLen 0
  for r in q.recs.mitems:
    if r.info.state == jsRunning and not r.info.cancelRequested:
      r.info.cancelRequested = true
      r.info.cancelAt = fs.now()
  inc q.revision
  broadcast(q.changed)

proc ask(q: ptr JobsObj): seq[JobWork] =
  ## Lock held: from now on no job starts; the queued ones are cancelled
  ## (their work returned, to be destroyed outside the lock) and the
  ## running ones asked to stop.
  if not q.stopping:
    q.stopping = true
    result = q.cancelQueuedAndRunning()

proc shutdown(q: ptr JobsObj; deadline: MonoTime): bool =
  ## Cancels every queued job, asks the running ones to stop, and waits for
  ## the runners to end until `deadline`; joins those that did. True when
  ## every runner has ended. Idempotent.
  var doomed: seq[JobWork]
  var deadline = deadline
  withLock q.lock:
    doomed = q.ask()
    if q.waited: deadline = getMonoTime() # those left then are left for good
    q.waited = true
  doomed.setLen 0 # destroyed outside the lock
  while true:
    var all = true
    withLock q.lock:
      for r in q.runners:
        if not r.ended: all = false
    if all or getMonoTime() >= deadline:
      result = all
      break
    sleep 1
  var gone: seq[ptr RunnerObj]
  withLock q.lock:
    var kept: seq[ptr RunnerObj]
    for r in q.runners:
      if r.ended: gone.add r else: kept.add r
    q.runners = kept
  for r in gone:
    joinThread(r.thread)
    deallocShared(r)
  # The pool's workers, once the jobs that use them are done or left behind: a
  # job left running that starts a batch then runs it on its own thread.
  if not shutdownItemPool(q.items, deadline): result = false

# -------------------------------------------------------------------- Jobs --

type
  Jobs* = object
    ## The two lanes and their runners. Move-only; destroying it stops it.
    p: ptr JobsObj

proc `=destroy`*(jobs: Jobs) =
  if jobs.p != nil:
    let all = shutdown(jobs.p, getMonoTime() + JobStopWait)
    var held = 0
    withLock jobs.p.lock:
      held = jobs.p.holds.len
    # A runner left to its job, or a reader that still holds a file, may use
    # the shared state later: then it stays, to the end of the process.
    if all and held == 0:
      closeItemPool(jobs.p.items)
      deinitCond(jobs.p.changed)
      deinitLock(jobs.p.lock)
      `=destroy`(jobs.p[])
      deallocShared(jobs.p)

proc `=wasMoved`*(jobs: var Jobs) =
  jobs.p = nil

proc `=copy`*(dest: var Jobs; src: Jobs) {.error.}
proc `=dup`*(src: Jobs): Jobs {.error.}

template obj(jobs: Jobs): ptr JobsObj =
  assert jobs.p != nil, "a Jobs made with initJobs"
  jobs.p

proc initJobs*(historyLimit: Natural = DefaultJobHistory): Jobs =
  ## Starts both lanes' runners. `historyLimit` finished jobs stay listed;
  ## older ones are dropped.
  let q = cast[ptr JobsObj](allocShared0(sizeof(JobsObj)))
  initLock q.lock
  initCond q.changed
  q.historyLimit = historyLimit
  q.items = newItemPool(defaultItemThreads())
  result = Jobs(p: q)
  withLock q.lock:
    for lane in JobLane:
      if not q.startRunner(lane):
        raise newException(ResourceExhaustedError, "cannot start the job runners")

when defined(testJobOrder):
  # On the calling thread, outside the lock, before the caller acts on the result.
  var afterSubmit {.threadvar.}: proc (jobs: Jobs; id: JobId) {.nimcall, gcsafe, raises: [].}
  var afterHold {.threadvar.}: proc (jobs: Jobs; ids: seq[JobId]) {.nimcall, gcsafe, raises: [].}

proc submit*(jobs: Jobs; spec: sink JobSpec; work: sink JobWork): JobId =
  ## Queues `work` at the end of its lane. After `stop`, the job is listed
  ## as cancelled and never runs.
  assert work != nil
  let q = jobs.obj
  let lane = spec.lane
  var doomed: JobWork
  withLock q.lock:
    result = JobId(q.nextId)
    inc q.nextId
    q.recs.add JobRec(info: JobInfo(id: result, spec: spec, state: jsQueued,
      queuedAt: getMonoTime()))
    if q.stopping:
      doomed = work
      q.finish(q.recs.high, jsCancelled, "not started: the job queue has stopped")
    else:
      q.recs[^1].work = work
      q.queue[lane].add result
      inc q.revision
      broadcast(q.changed)
  when defined(testJobOrder):
    if afterSubmit != nil: afterSubmit(jobs, result)

proc cancel*(jobs: Jobs; id: JobId; force = false): bool =
  ## Cancels a queued job, or asks a running one to stop. False when `id` is
  ## finished, unknown, committed or protected. Before a job commits, its
  ## owner can use `force` to retire it during replacement or teardown.
  let q = jobs.obj
  var doomed: JobWork
  withLock q.lock:
    let i = q.find(id)
    if i < 0: return false
    if not (q.recs[i].info.spec.cancellable or (force and not q.recs[i].committed)): return false
    case q.recs[i].info.state
    of jsQueued:
      doomed = q.cancelQueued(i, keepHistory = true)
      result = true
    of jsRunning:
      if not q.recs[i].info.cancelRequested:
        q.recs[i].info.cancelRequested = true
        q.recs[i].info.cancelAt = fs.now()
        inc q.revision
      result = true
    of jsDone, jsFailed, jsCancelled:
      result = false

proc reorder*(jobs: Jobs; id: JobId; position: int): bool =
  ## Moves queued job `id` to `position` in its lane's queue (0 runs next;
  ## clamped to the queue). False for an ordered step or when `id` is not queued.
  let q = jobs.obj
  withLock q.lock:
    let i = q.find(id)
    if i < 0 or q.recs[i].info.state != jsQueued: return false
    if q.recs[i].info.spec.ordered: return false
    let lane = q.recs[i].info.spec.lane
    let before = q.queue[lane].find(id)
    q.queue[lane].delete(before)
    q.queue[lane].insert(id, clamp(position, 0, q.queue[lane].len))
    inc q.revision
    broadcast(q.changed)
    result = true

proc remove*(jobs: Jobs; id: JobId; queuedOnly = false): JobRemoval =
  ## Cancels and drops a waiting job with `showWaitingRemove` and `cancellable` set
  ## unless it is ordered. Delivers its ending through `takeFinished`.
  ## A finished job can be dropped from history unless `queuedOnly` is set.
  ## Running jobs and other waiting jobs stay listed.
  let q = jobs.obj
  var doomed: JobWork
  withLock q.lock:
    let i = q.find(id)
    if i < 0: return jrMissing
    let info = addr q.recs[i].info
    case info.state
    of jsRunning, jsQueued:
      if info.spec.ordered or not info.spec.cancellable: return jrRequired
      if info.state == jsRunning: return jrRunning
      if not info.spec.showWaitingRemove: return jrRequired
      doomed = q.cancelQueued(i, keepHistory = false)
    of jsDone, jsFailed, jsCancelled:
      if queuedOnly: return jrFinished
      q.recs.delete(i)
      inc q.revision
    result = jrRemoved

proc askStop*(jobs: Jobs) =
  ## Cancels every queued job and asks the running ones to stop, without
  ## waiting: `stop` waits. Later submissions never run.
  var doomed: seq[JobWork]
  withLock jobs.obj.lock:
    doomed = jobs.obj.ask()

proc stop*(jobs: Jobs; deadline = getMonoTime() + JobStopWait): bool {.discardable.} =
  ## Cancels every queued job, asks the running ones to stop, and waits for
  ## them until `deadline`: true when all have ended; the others are left to
  ## end on their own (a drive that does not answer). Later submissions
  ## never run. Idempotent; destroying `jobs` does it.
  shutdown(jobs.obj, deadline)

proc setItemThreads*(jobs: Jobs; n: Natural) =
  ## Threads that run the items of one batch (`parallelItems`), the job's own
  ## thread included, for the batches started from now on; 0 for automatic
  ## (`defaultItemThreads`), more than `MaxItemThreads` as that. 1 runs the
  ## items one at a time on the job's thread.
  jobs.obj.items.setSize(if n == 0: defaultItemThreads() else: n)

proc itemThreads*(jobs: Jobs): int =
  ## Threads that run the items of one batch, the job's thread included.
  jobs.obj.items.size

proc itemThreads*(ctx: JobContext): int =
  ## Threads that run the items of one batch of this job, the job's thread included.
  ctx.q.items.size

proc notAnsweringFor*(info: JobInfo; now = fs.now()): Duration =
  ## How long running job `info` has not reported, once that is
  ## `StallAfter` or more; zero for a job that answers or does not run.
  if info.state == jsRunning and not info.abandoned and info.beat != MonoTime() and
      now - info.beat >= StallAfter:
    now - info.beat
  else: initDuration()

proc abandon(q: ptr JobsObj; r: ptr RunnerObj; i: int) =
  ## Lock held: job `i`, run by `r`, cancelled and not answering, is listed
  ## as cancelled now; its files stay held until its work comes back.
  template info: untyped = q.recs[i].info
  for p in info.spec.reads: r.held.add p
  for p in info.spec.exclusive:
    r.held.add p
    r.exclusive.add p
  q.holds.add r.held
  r.abandoned = true
  info.abandoned = true
  q.finish(i, jsCancelled, "")

proc tend*(jobs: Jobs; now = fs.now()): bool {.discardable.} =
  ## Once a frame: gives a lane whose job does not answer a new runner when
  ## work waits behind that job, and abandons a cancelled job that has not
  ## stopped (the module documentation). A job that is not cancellable (it
  ## called `commit`, or was submitted so) is not abandoned. True when
  ## anything changed.
  let q = jobs.obj
  withLock q.lock:
    if q.stopping: return false
    var i = 0
    while i < q.runners.len:
      let r = q.runners[i]
      inc i
      if r.ended or r.abandoned or int(r.job) < 0: continue
      let j = q.find(r.job)
      if j < 0 or q.recs[j].info.state != jsRunning: continue
      template info: untyped = q.recs[j].info
      let silent = now - info.beat >= StallAfter
      let lane = info.spec.lane
      if info.cancelRequested and info.spec.cancellable and
          (silent or now - info.cancelAt >= CancelGrace):
        if q.current[lane] == r and not q.startRunner(lane): continue
        q.abandon(r, j)
        broadcast(q.changed)
        result = true
      elif silent and q.current[lane] == r and q.pick(lane) >= 0:
        if q.startRunner(lane): # it goes on alone; the next job starts beside it
          inc q.revision
          result = true

iterator exclusiveBlockers(q: ptr JobsObj; path: string): JobId =
  ## Exclusive work queued or still running. The caller holds the queue lock.
  for r in q.recs:
    if r.info.state in {jsQueued, jsRunning} and path in r.info.spec.exclusive:
      yield r.info.id
  for r in q.runners:
    if path in r.exclusive: yield r.job

proc exclusivePending*(jobs: Jobs; path: string): bool =
  ## Whether exclusive work is queued or running for `path`, including abandoned work.
  ## Use for immediate reads on the thread that submits the exclusive work.
  let q = jobs.obj
  result = false
  withLock q.lock:
    for id in q.exclusiveBlockers(path):
      return true

proc holdWithBlockers*(jobs: Jobs; path: string): seq[JobId] {.raises: [].} =
  ## Tries to take a reader's hold on `path`. Returns the IDs of every job that
  ## prevented the hold, including abandoned work still running. Empty when the
  ## hold was taken. A job may finish as soon as the lock is released.
  let q = jobs.obj
  result = @[]
  withLock q.lock:
    for id in q.exclusiveBlockers(path): result.add id
    if result.len == 0: q.holds.add path
  when defined(testJobOrder):
    if afterHold != nil: afterHold(jobs, result)

proc hold*(jobs: Jobs; path: string): bool {.raises: [].} =
  ## Marks `path` as read by something that is not a job, such as a trace
  ## panel's thread: a job that needs it to itself does not start until
  ## `release`. False, and nothing held, while such a job is queued or
  ## running, or was abandoned and its work has not come back. Any thread;
  ## take the hold before handing the file to the reader, so that a close
  ## issued later waits for it.
  jobs.holdWithBlockers(path).len == 0

proc endHold(q: ptr JobsObj; path: string): bool {.raises: [].} =
  withLock q.lock:
    let i = q.holds.find(path)
    if i >= 0:
      q.holds.delete(i)
      broadcast(q.changed) # a job that needs the file to itself may start
      result = true

proc release*(jobs: Jobs; path: string): bool {.raises: [].} =
  ## Ends one `hold` of `path`, from any thread, once the reader no longer
  ## touches the file (its prefetchers closed). False when `path` was not
  ## held.
  jobs.obj.endHold(path)

proc held*(jobs: Jobs; path: string): int =
  ## How many holds `path` has.
  let q = jobs.obj
  withLock q.lock:
    result = q.holds.count(path)

proc holdsLeft*(jobs: Jobs): int =
  ## How many holds there are, of every file: once every reader the caller
  ## knows of has ended, those of readers left to end on their own and of
  ## abandoned jobs' work (which may still read the files).
  let q = jobs.obj
  withLock q.lock:
    result = q.holds.len

proc workingOn*(jobs: Jobs; id: JobId): bool =
  ## Whether the work of job `id` still runs, also after the job was listed
  ## cancelled because it did not stop (abandoned, `tend`): what the work
  ## reads must stay until it is back.
  let q = jobs.obj
  withLock q.lock:
    for r in q.runners:
      if r.job == id and not r.ended: return true

type
  HoldRelease* = object
    ## Lets a reader that is not a job end its holds from its own thread
    ## (`release`). Valid while the `Jobs` it came from lives: stop the
    ## reader before the `Jobs` goes.
    q: ptr JobsObj

proc holdRelease*(jobs: Jobs): HoldRelease =
  ## A handle a reader thread ends its holds with.
  HoldRelease(q: jobs.obj)

proc release*(h: HoldRelease; path: string): bool {.raises: [].} =
  ## `Jobs.release`, from any thread. False when `path` was not held.
  h.q != nil and h.q.endHold(path)

proc held*(h: HoldRelease; path: string): int {.raises: [].} =
  ## `Jobs.held`, from any thread: how many holds `path` has (a job that
  ## needs the file to itself checks there are none).
  if h.q != nil:
    withLock h.q.lock:
      result = h.q.holds.count(path)

proc list*(jobs: Jobs): seq[JobInfo] =
  ## Every job listed, oldest first.
  let q = jobs.obj
  withLock q.lock:
    for r in q.recs: result.add r.info

proc info*(jobs: Jobs; id: JobId): Option[JobInfo] =
  ## Job `id`, while it is listed.
  let q = jobs.obj
  withLock q.lock:
    let i = q.find(id)
    if i >= 0: result = some(q.recs[i].info)

proc queued*(jobs: Jobs; lane: JobLane): seq[JobId] =
  ## The queued jobs of `lane`, in the order they will run.
  let q = jobs.obj
  withLock q.lock:
    result = q.queue[lane]

proc queues*(jobs: Jobs): array[JobLane, seq[JobId]] =
  ## The queued jobs of every lane, each in the order they will run.
  let q = jobs.obj
  withLock q.lock:
    result = q.queue

proc active*(jobs: Jobs): seq[JobInfo] =
  ## The running jobs, oldest first, then the queued ones in the order they
  ## will run, the interactive lane's first: what the status bar shows each
  ## frame, without copying the finished ones.
  let q = jobs.obj
  withLock q.lock:
    for r in q.recs:
      if r.info.state == jsRunning: result.add r.info
    for lane in JobLane:
      for id in q.queue[lane]: result.add q.recs[q.find(id)].info

proc finishPending*(jobs: Jobs): bool =
  ## A job has ended since the last `takeFinished` and that end has not been
  ## taken. It is not active. What it made is applied when the end is taken.
  let q = jobs.obj
  withLock q.lock:
    result = q.finished.len > 0

proc takeFinished*(jobs: Jobs): seq[JobInfo] =
  ## The jobs that finished since the last call, in the order they finished.
  ## A held call (`holdFinished`) returns nothing and leaves them listed.
  if skipTakes.load > 0:
    discard skipTakes.fetchSub(1)
    return
  let q = jobs.obj
  withLock q.lock:
    swap(result, q.finished)

proc revision*(jobs: Jobs): int =
  ## A number that changes whenever anything listed changes.
  let q = jobs.obj
  withLock q.lock:
    result = q.revision

# ------------------------------------------------------------- the worker --

proc id*(ctx: JobContext): JobId {.inline.} =
  ## The job being run.
  ctx.id

proc cancelled*(ctx: JobContext): bool {.raises: [].} =
  ## Whether a cancel was asked for. Takes a lock: check it per chunk of
  ## work, not per sample.
  withLock ctx.q.lock:
    let i = ctx.q.find(ctx.id)
    result = i < 0 or ctx.q.recs[i].info.cancelRequested

proc stopAsked*(ctx: JobContext): bool {.raises: [].} =
  ## Whether this job was asked to stop. False when `ctx` names no job (a
  ## place that no job is waiting on).
  if ctx.q == nil: return false
  ctx.cancelled

proc checkCancelled*(ctx: JobContext) =
  ## Raises `JobCancelledError` once a cancel was asked for.
  if ctx.cancelled:
    raise newException(JobCancelledError, "cancelled")

proc commit*(ctx: JobContext): bool {.raises: [].} =
  ## From now on the job runs to its end: a cancel asked for later is
  ## refused, as for a job submitted not `cancellable`, so `tend` never
  ## abandons it (`stop` still asks it to stop). For a step that changes
  ## what others read and cannot stop halfway, such as a join's change of a
  ## file's keys: abandoned there, it would be listed cancelled while its
  ## work goes on changing them. False, and nothing changes, when a cancel
  ## was asked for already: the work stops then.
  withLock ctx.q.lock:
    let i = ctx.q.find(ctx.id)
    if i >= 0 and not ctx.q.recs[i].info.cancelRequested:
      ctx.q.recs[i].committed = true
      ctx.q.recs[i].info.spec.cancellable = false
      inc ctx.q.revision
      result = true

proc progress*(ctx: JobContext; done, total: int64): bool {.raises: [].} =
  ## Reports `done` of `total` units; false once a cancel was asked for (so
  ## the work stops), as parseSEG's `Progress` callbacks expect.
  withLock ctx.q.lock:
    let i = ctx.q.find(ctx.id)
    if i >= 0:
      ctx.q.recs[i].info.progress.done = done
      ctx.q.recs[i].info.progress.total = total
      ctx.q.recs[i].info.beat = fs.now()
      inc ctx.q.revision
      result = not ctx.q.recs[i].info.cancelRequested

proc setPhase*(ctx: JobContext; phase: string) {.raises: [].} =
  ## Names the part of the work now running ("indexing", "reading keys"),
  ## and starts its progress from 0 of unknown.
  withLock ctx.q.lock:
    let i = ctx.q.find(ctx.id)
    if i >= 0:
      ctx.q.recs[i].info.progress = JobProgress(phase: phase, since: getMonoTime())
      ctx.q.recs[i].info.beat = fs.now()
      inc ctx.q.revision
  callHook(ctx.id, phase, back = false)

proc setDetail*(ctx: JobContext; text: string) {.raises: [].} =
  ## Names a detail of the part now running ("412 of 9000 shots") without
  ## restarting its progress: `done`, `total` and the start of the estimate
  ## stay as they are. Empty `text` clears the detail. Safe from the job's
  ## thread at any time.
  withLock ctx.q.lock:
    let i = ctx.q.find(ctx.id)
    if i >= 0:
      ctx.q.recs[i].info.progress.phase = text
      inc ctx.q.revision

# ------------------------------------------------------------- item batches --

proc itemCancelled(data: pointer): bool {.nimcall, gcsafe, raises: [].} =
  cast[ptr JobContext](data)[].cancelled

proc itemReport(data: pointer; done, total: int64): bool {.nimcall, gcsafe, raises: [].} =
  cast[ptr JobContext](data)[].progress(done, total)

proc parallelItems*[A, R](ctx: JobContext; n: int; args: ptr A; work: ItemWork[A, R];
    take: ItemTake[R]; opts = ItemOptions()): ItemsRun =
  ## Runs the independent items `0 ..< n` of the job on the job's own thread and
  ## the pool's workers (`setItemThreads`), and hands their outcomes to `take`,
  ## in order, on the job's thread. The job's progress (`progress`, so its
  ## beat too) is reported from the job's own thread, never decreasing:
  ## `opts.scale` units per item of `n * scale`, the items finished whole plus
  ## the mean of the running items' own fractions (`ItemContext.progress`) below
  ## one item; at most every 100 ms after each `take`, after each item the job's
  ## thread ran, and from an item's `progress` on the job's thread, and whenever
  ## the job's thread has nothing to do but wait for the workers. A cancel stops
  ## the batch (`stopped`). Returns only
  ## once every item has returned, so the job's files stay held for them. The
  ## rules for an item are those of `core/itempool`; a batch inside an item is a
  ## Defect.
  var me = ctx
  ctx.q.items.runBatch(ItemHooks(data: addr me, cancelled: itemCancelled,
    report: itemReport), n, args, work, take, opts)
