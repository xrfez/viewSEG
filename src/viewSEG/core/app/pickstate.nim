## An agent's verdicts on first-break picks, kept in the project's records database
## (`records/pickstore`), as `state` wires them:
##
## - `verdict` takes an agent's `pick verdict` on one trace of the record a panel shows
##   (`MarkTarget`). The program fills in its own numbers from the panel's live picks: the
##   pick judged (`algorithmMs`), the model's time (`modelMs`), the residual of the override
##   (when one is given, else of the pick judged) against the model, the basis (`basisOf`)
##   and the time of the mark. A refused verdict sends nothing; its reason is returned.
## - The write goes to the records database open now and the command returns at once: the
##   write is handed until its answer comes (`written`), and `wait` names each one still out
##   (`writesOut`). A failed write is said once in Messages. A second verdict on a trace
##   replaces the first.
## - At a switch of the records database (`restart`) the writes still out are forgotten:
##   their answers are dropped.

import std/[math, options, os, strutils]
from parseSEG import index
from ../stationmoves import cleanNote
import ../[breakmodel, command, firstbreaks, log, panels, session]
import ../records/[pickstore, queries, storeprotocol, storethread]

type
  FileStanding* = enum
    ## How far the file a panel shows is known in the records database.
    fsConfirmed   ## its content is a remembered one: a verdict can be kept on it
    fsNew         ## no remembered content is its own
    fsIdentifying ## it is being read, looked up or checked
    fsSession     ## nothing is remembered in this run

  MarkTarget* = object
    ## What a verdict is about, as `state` finds it for the panel a command names
    ## (`markTarget`).
    project: bool ## a project is open
    store: StoreId ## the project's own records database, NoStore when it is not active
    storeState: StoreState ## where it stands
    storeWhy: string ## why it could not be opened
    panel: PanelId ## the panel the command names
    panelFound: bool ## there is such a panel
    file: Session ## the file of the record it shows; nil for none
    standing: FileStanding ## how far that file is known in the records database
    content: ContentId ## its content, with `fsConfirmed`
    overlay: bool ## the panel's first-break overlay is on
    made: bool ## the record's first breaks are made, being made or failed
    breaks: FirstBreaks ## the panel's picks as its overlay shows them

  HandedMark = object
    ## A write handed to the records database and not answered.
    id: RequestId
    trace: int   ## the survey-wide trace id the verdict named
    file: string ## the file's name

  PickState* = object
    ## The verdict writes still out.
    handed: seq[HandedMark] ## oldest first

const BasisVersion = 2'u64 ## changes when the basis is made from other inputs

func markTarget*(project: bool; store: StoreId; storeState: StoreState; storeWhy: string;
    panel: PanelId; panelFound: bool; file: Session; standing: FileStanding;
    content: ContentId; overlay, made: bool; breaks: sink FirstBreaks): MarkTarget =
  ## The record shown in `panel` and the active database. Pass `NoStore` for `store`
  ## unless the database belongs to the open project.
  MarkTarget(project: project, store: store, storeState: storeState, storeWhy: storeWhy,
    panel: panel, panelFound: panelFound, file: file, standing: standing, content: content,
    overlay: overlay, made: made, breaks: breaks)

func mix(h: var uint64; x: uint64) =
  ## FNV-1a over the eight bytes of `x`, the low byte first: the same in every build.
  for i in 0 ..< 8:
    h = (h xor ((x shr (8 * i)) and 0xff)) * 0x100000001b3'u64

func mix(h: var uint64; x: float64) {.inline.} =
  h.mix(cast[uint64](x))

func basisOf*(b: FirstBreaks): uint64 =
  ## A hash of what the picks of `b` were made with: what they were picked on, the high
  ## cut, the picker's window, whether the guided pass made them, the model that guided it,
  ## the picker's constants, component selection, fitted component and killed traces.
  ## Equal settings give an equal basis in every run.
  result = 0xcbf29ce484222325'u64
  result.mix(BasisVersion)
  result.mix(uint64(ord(b.pickedOn)))
  result.mix(b.highCutHz)
  result.mix(b.pickWindowMs)
  result.mix(uint64(ord(b.twoPass)))
  let guide = b.key.guide
  result.mix(uint64(ord(guide.source)))
  for x in [guide.v1, guide.interceptMs, guide.v2, guide.crossover, FirstPassWindowMs,
      GuidedWindowMs, PickHighCutHz, PickHighCutSlope, PickCutNyquistShare, PickMinCutHz]:
    result.mix(x)
  # The component switches and killed trace numbers are in ascending order.
  result.mix(uint64(b.key.off.len))
  for component in b.key.off: result.mix(uint64(component))
  result.mix(uint64(b.fittedFrom.len))
  for c in b.fittedFrom: result.mix(uint64(ord(c)))
  result.mix(uint64(b.key.killed.len))
  for trace in b.key.killed: result.mix(uint64(trace))

func storeWords(t: MarkTarget): string =
  case t.storeState
  of ssReady:
    if t.store == NoStore:
      "the project's id cannot be read or its own records database is not active"
    else: ""
  of ssOpening: "the project's records database is still opening: call wait and send it again"
  of ssReadOnly: "the project's records database is read-only, so a verdict cannot be kept"
  of ssUnavailable:
    "the project's records database could not be opened (" & t.storeWhy &
      "), so a verdict cannot be kept"
  of ssClosed: "the project's records database is not open: call wait and send it again"

func standingWords(t: MarkTarget): string =
  let which = "the file " & $t.panel & " shows"
  case t.standing
  of fsConfirmed: ""
  of fsIdentifying:
    which & " is still being identified in the records database: call wait and send it again"
  of fsSession:
    "nothing about " & which & " is remembered in this run, so a verdict cannot be kept"
  of fsNew:
    which & " has no content in the project's records database (one is made at its first " &
      "kept edit), so a verdict cannot be kept"

func breaksWords(t: MarkTarget): string =
  if not t.overlay:
    "the first-break overlay is off in " & $t.panel & ", so no picks are made: turn " &
      "it on (command display, firstBreaks true), call wait, and send it again"
  elif not t.made:
    "the first breaks of this record are not being made: call wait and send it again"
  elif t.breaks.state == bkComputing or t.breaks.guided == gdMaking:
    "the first breaks of this record are being made: call wait and send it again"
  elif t.breaks.state == bkFailed:
    "the first breaks of this record could not be made: " & t.breaks.why
  elif t.breaks.guided == gdFailed:
    "the first breaks guided by this model could not be made: " & t.breaks.guideWhy
  else: ""

func spanOf(t: MarkTarget; trace: int): Slice[float64] =
  # The background read indexed each trace, including traces the picker skipped.
  let key = t.file.file.index.keys[trace]
  let samples = int(t.file.file.index.entries[trace].numSamples)
  result = key.t0Ms .. key.t0Ms + float64(samples - 1) * (key.intervalUs / 1000)

func pickWords(t: MarkTarget; cmd: Command): string =
  # Check the lower bound before subtracting the file base from an arbitrary id.
  let trace = if cmd.trace < t.file.base + t.breaks.first: -1 else: cmd.trace - t.file.base
  let named = "trace " & $cmd.trace
  if t.breaks.place(trace) < 0:
    named & " is not in the record " & $t.panel & " shows"
  elif cleanNote(cmd.reason).isEmptyOrWhitespace:
    "a reason is needed: what the trace shows that the verdict rests on"
  elif cmd.verdict == pvNone and cmd.pickMs.isNone:
    "give a verdict, a pick (pickMs), or both"
  elif cmd.verdict in {pvGood, pvBad} and t.breaks.pickOf(trace).isNaN:
    named & " has no pick of the program's to judge: send \"cannot judge\", or a pick " &
      "(pickMs)"
  elif cmd.pickMs.isSome and cmd.pickMs.get.classify notin {fcNormal, fcSubnormal, fcZero,
      fcNegZero}:
    "pickMs is not a finite time in ms"
  elif cmd.pickMs.isSome and cmd.pickMs.get notin t.spanOf(trace):
    let span = t.spanOf(trace)
    "pickMs " & $cmd.pickMs.get & " is outside the samples of " & named & " (" & $span.a &
      " to " & $span.b & " ms, file time)"
  else: ""

func refusal(t: MarkTarget; cmd: Command): string =
  ## Why `cmd` is refused on `t`; "" when it is not.
  if cmd.origin != coAgent:
    return "a pick verdict is an agent's: the windows do not give one"
  if not t.project:
    return "no project is open: a verdict is kept in a project's records database"
  result = t.storeWords
  if result.len > 0: return
  if not t.panelFound:
    return "there is no " & $t.panel
  if t.file.isNil:
    return "no record is shown in " & $t.panel & ": show a file first (command show file)"
  if t.file.gathered:
    return $t.panel & " shows a receiver gather: a verdict is kept on a trace of " &
      "its own file's record; show that record (command show trace)"
  if t.file.derived:
    return $t.panel & " shows a correlated record: a verdict is kept on the " &
      "traces of the file as recorded; show them (command correlate, correlate false)"
  result = t.standingWords
  if result.len == 0: result = t.breaksWords
  if result.len == 0: result = t.pickWords(cmd)

func known(x: float64): Option[float64] {.inline.} =
  if x.isNaN: none(float64) else: some(x)

func markOf(t: MarkTarget; cmd: Command; trace: int; madeAt: int64): PickMark =
  ## The mark `cmd` asks for on file trace `trace`, with the program's own numbers.
  let (pick, model) = (t.breaks.pickOf(trace), t.breaks.modelOf(trace))
  let judged = if cmd.pickMs.isSome: cmd.pickMs.get else: pick
  PickMark(trace: trace, source: psAgent, pickMs: cmd.pickMs, verdict: cmd.verdict,
    reason: cmd.reason, residualMs: known(judged - model), algorithmMs: known(pick),
    modelMs: known(model), basis: basisOf(t.breaks), madeAt: madeAt)

proc verdict*(p: var PickState; th: StoreThread; cmd: Command; t: MarkTarget;
    madeAt: int64): string =
  ## Hands `cmd`'s verdict (`ckPickVerdict`) on its trace of the record `t` is about to the
  ## records database, made at `madeAt` (Unix nanoseconds). "" when it was handed; otherwise
  ## why it is refused, and nothing is sent. An override must fall between the first
  ## and last samples of that trace in file time. The picks must belong to the guide
  ## shown and the database to the open project. The reason must still contain
  ## text after cleaning and truncation to the stored length.
  result = t.refusal(cmd)
  if result.len > 0: return
  let trace = cmd.trace - t.file.base
  let id = th.send(picksWriteRequest(t.store, t.content, @[t.markOf(cmd, trace, madeAt)]))
  if id == NoRequest:
    return "the records database's thread has stopped"
  p.handed.add HandedMark(id: id, trace: cmd.trace, file: t.file.path.extractFilename)

proc restart*(p: var PickState) =
  ## The records database open has changed: the writes still out are forgotten, and their
  ## answers dropped.
  p.handed.setLen(0)

proc written*(p: var PickState; ans: Answer; log: var MessageLog): bool =
  ## Takes the answer of a verdict's write: true when `ans` is one still out. A failed write
  ## is said in Messages; a kept one is not.
  var i = 0
  while i < p.handed.len and p.handed[i].id != ans.request: inc i
  if i == p.handed.len: return false
  if ans.kind != akOk:
    var why = ans.why
    why.removeSuffix('.')
    log.add(sevWarning, "first breaks", "The pick verdict on trace " & $p.handed[i].trace &
      " of " & p.handed[i].file & " was not kept: " & why & ".")
  p.handed.delete(i)
  true

func writesOut*(p: PickState): seq[string] =
  ## What `wait` names of the writes still out: one line for each.
  for h in p.handed:
    result.add "trace " & $h.trace & " of " & h.file & ": its pick verdict's write"
