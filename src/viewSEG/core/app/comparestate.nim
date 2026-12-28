## The compare window's state: the two traces held for comparison, how B is
## aligned, the picture of both, and the jobs that copy the slots. A project
## keeps whether the window is open and its display options (`plotbook`); the
## slots and the picture are never saved.

import std/[math, options]
import ../command, ../compare, ../comparejobs, ../inbox, ../jobs, ../log

type
  CompareState* = object
    ## The compare window: its two slots, how B is aligned, and the picture
    ## of both.
    compareA, compareB: CompareSlot
      ## the two traces held for comparison; session only, not saved
    compareOptions: CompareOptions
    comparePicture: ComparePicture
    compareOpen: bool
    compareRevision: int
    compareGen: uint64
    comparePicGen: uint64 ## the picture ask in force; an older answer is dropped
    compareJobA, compareJobB, comparePicJob: JobId = NoJob

func compareA*(c: CompareState): lent CompareSlot {.inline.} =
  ## Compare slot A. Its copy does not follow the plot or the file.
  c.compareA

func compareB*(c: CompareState): lent CompareSlot {.inline.} =
  ## Compare slot B.
  c.compareB

func compareOptions*(c: CompareState): lent CompareOptions {.inline.} =
  ## How the compare window aligns B and what it draws.
  c.compareOptions

func comparePicture*(c: CompareState): lent ComparePicture {.inline.} =
  ## The curves and the table of the two slots, as last worked out.
  c.comparePicture

func compareOpen*(c: CompareState): bool {.inline.} =
  ## Whether the compare window is open.
  c.compareOpen

func compareRevision*(c: CompareState): int {.inline.} =
  ## Bumps when a new picture arrives. The one on screen stays until then.
  c.compareRevision

proc setCompareJob*(c: var CompareState; cmd: Command; job: JobId) =
  ## Records the job copying the slot `cmd` names.
  if cmd.compareSlot == cwB: c.compareJobB = job else: c.compareJobA = job

proc refreshCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox; log: var MessageLog)

proc refreshCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox; log: var MessageLog) =
  ## Asks a job for the picture. The one on screen stays until the new one
  ## arrives. A newer ask cancels the older job; a late answer is dropped.
  inc c.comparePicGen
  let gen = c.comparePicGen
  if c.comparePicJob != NoJob:
    discard jobs.cancel(c.comparePicJob)
  let a = c.compareA
  let b = c.compareB
  let opt = c.compareOptions
  c.comparePicJob = jobs.submit(JobSpec(title: "Compare the two traces",
    lane: jlInteractive), comparePictureWork(a, b, opt, gen, inbox.poster))

proc armCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; which: CompareWhich): uint64 =
  ## Marks `which` waiting for a new copy, and returns the generation the
  ## job must answer with. A late copy of an older ask is dropped.
  inc c.compareGen
  result = c.compareGen
  if which == cwB:
    c.compareB = CompareSlot(waiting: true, gen: result)
    c.compareJobB = NoJob
  else:
    c.compareA = CompareSlot(waiting: true, gen: result)
    c.compareJobA = NoJob
  c.refreshCompare(jobs, inbox, log)

proc stampCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; which: CompareWhich; path, fileName, record: string;
    trace: int) =
  ## Records where the copy in slot `which` came from: the file path, the file
  ## name, the trace number and the record's text. The slot's samples stay.
  if which == cwB:
    c.compareB.path = path
    c.compareB.fileName = fileName
    c.compareB.trace = trace
    c.compareB.recordText = record
  else:
    c.compareA.path = path
    c.compareA.fileName = fileName
    c.compareA.trace = trace
    c.compareA.recordText = record

proc clearCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; cmd: Command) =
  ## Empties the slot or slots `cmd` names and forgets their copy jobs, then asks
  ## for a new picture.
  if cmd.compareSlot in {cwA, cwBoth}:
    c.compareA = CompareSlot()
    c.compareJobA = NoJob
  if cmd.compareSlot in {cwB, cwBoth}:
    c.compareB = CompareSlot()
    c.compareJobB = NoJob
  c.refreshCompare(jobs, inbox, log)

proc swapCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog) =
  ## Swaps slots A and B, with their copy jobs, then asks for a new picture.
  swap(c.compareA, c.compareB)
  swap(c.compareJobA, c.compareJobB)
  c.refreshCompare(jobs, inbox, log)

proc showCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; cmd: Command) =
  ## Sets how B is aligned and what is drawn, from `cmd`, then asks for a new
  ## picture.
  c.compareOptions = cmd.compareShow
  c.refreshCompare(jobs, inbox, log)

proc setCompareWindow*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; cmd: Command) =
  ## Opens or closes the compare window as `cmd` says. The slots stay.
  c.compareOpen = cmd.compareOpen

proc restoreCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; kept: CompareOptions) =
  ## Opens the compare window with the options its project kept. The slots stay.
  c.compareOptions = kept
  c.compareOpen = true
  c.refreshCompare(jobs, inbox, log) # its arrival makes the window show the options

proc dropCompare*(c: var CompareState) =
  ## Closes the compare window, empties its slots and sets its options as built in, when
  ## its project is left. Late answers of the old slots and picture are dropped.
  c = CompareState(compareRevision: c.compareRevision + 1, compareGen: c.compareGen,
    comparePicGen: c.comparePicGen + 1)

func keptCompare*(c: CompareState): Option[CompareOptions] =
  ## The options to keep with the project; `none` while the window is closed.
  if c.compareOpen: result = some(c.compareOptions)

proc fillCompare(slot: var CompareSlot; n: CompareNews) =
  slot.waiting = false
  if n.failure.len > 0:
    slot.filled = false
    slot.problem = n.failure
    slot.samples.setLen 0
    return
  slot.filled = true
  slot.problem = ""
  slot.samples = n.samples
  slot.dtMs = n.dtMs
  slot.t0Ms = n.t0Ms
  slot.fromMs = n.fromMs
  slot.toMs = n.toMs
  if n.channelText.len > 0: slot.channelText = n.channelText
  if n.stationText.len > 0: slot.stationText = n.stationText
  slot.reversed = n.reversed
  slot.filtered = n.filtered
  slot.filterWords = n.filterWords
  slot.shiftWords = n.shiftWords

proc takeComparePicture*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; m: sink Msg) =
  ## The picture a job worked out. One the user has since replaced is
  ## dropped. A typed shift is stored as the whole-sample time applied, so
  ## the box shows that.
  if m.comparePicGen != c.comparePicGen: return
  if not c.compareOptions.shiftMs.isNaN and not m.comparePicture.appliedShiftMs.isNaN:
    c.compareOptions.shiftMs = m.comparePicture.appliedShiftMs
  c.comparePicture = move m.comparePicture
  if c.comparePicJob == m.job: c.comparePicJob = NoJob
  inc c.compareRevision

proc takeCompare*(c: var CompareState; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog; m: sink Msg) =
  ## A compare job's copy. A generation that is no longer the slot's is a
  ## copy the user has since replaced, and is dropped.
  let n = m.compareNews
  if c.compareA.waiting and c.compareA.gen == n.gen:
    c.compareA.fillCompare(n)
  elif c.compareB.waiting and c.compareB.gen == n.gen:
    c.compareB.fillCompare(n)
  else:
    return
  c.refreshCompare(jobs, inbox, log)
  if c.compareA.filled and c.compareB.filled and not c.compareA.waiting and
      not c.compareB.waiting:
    c.compareOpen = true
  if n.failure.len > 0:
    log.add(sevWarning, "compare", n.failure & ".")

proc ended*(c: var CompareState; job: JobInfo; jobs: var Jobs; inbox: var Inbox;
    log: var MessageLog) =
  ## A finished job that was the compare window's: a failed picture is
  ## dropped, and a cancelled or failed copy marks its slot. Other jobs are
  ## left as they are, and this does not say the job was handled.
  if job.id == c.comparePicJob and job.state == jsFailed:
    c.comparePicJob = NoJob
    if job.error.len > 0:
      log.add(sevWarning, "compare", "The comparison could not be drawn: " &
        job.error & ".")
  if job.state in {jsCancelled, jsFailed}:
    let waiting = c.compareA.waiting or c.compareB.waiting
    let why = if job.error.len > 0: job.error else: "the copy was cancelled"
    if c.compareA.waiting and c.compareJobA == job.id:
      c.compareA.waiting = false
      c.compareA.filled = false
      c.compareA.problem = why
    if c.compareB.waiting and c.compareJobB == job.id:
      c.compareB.waiting = false
      c.compareB.filled = false
      c.compareB.problem = why
    if waiting and not (c.compareA.waiting or c.compareB.waiting):
      c.refreshCompare(jobs, inbox, log)
