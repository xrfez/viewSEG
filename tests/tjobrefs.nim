## A Vibrator folder listing (the window's and an agent run's), a Vibrator QC run, a
## shot-log import and the table it shows for this run only each fill a sink, or read a
## staged file, that a window or the state names too. The work reaches that object through
## its address and holds no `ref` of it (a `ref` would be counted on the job's thread and on
## the UI thread at once), and its submitter pins it (`holdRef`) until the work is back.
## Each test holds the job (at its phase, or queued behind a job of the test held at its
## phase), lets the owner drop its own reference as a user does (a new listing or run, Clear
## shot log, the import taken, a project opened), and sees the object still held for that
## job: the test's own copy is not unique. Once the job is taken, the copy is unique again.
##
## A plain build cannot see a write into freed memory. Built with -d:useMalloc
## (AddressSanitizer), the test lets go of its own copy before the job goes on, so a missing
## pin is a use after free the sanitizer reports when the job still writes or reads.
##
## Seen to fail, each removed alone (plain build): `submitJudge`'s `holdRef`, `qc_replaced`
## ("the state did not hold the first QC run's sink while it ran"); `runVibrator`'s,
## `agent_listing_replaced` ("... the stopped listing's sink ..."); `importShotLogCmd`'s,
## `import_cleared` ("... the cleared import's sink ..."); `tookShotImport`'s pin of the
## import's sink, `session_staged_held` ("... the staged file ..."), and of the table's sink,
## `session_left` ("... the table's sink ..."); `sessionTableWork` writing through the
## sink's `ref` (the address taken inside the closure), `work_holds_no_ref` ("the table job
## holds its sink"). Under AddressSanitizer, the QC run's and the staged file's pins removed
## give a heap-use-after-free on the job's thread (`finish` and `sessionTableWork`); the
## others end in the same assertion, since a cancelled listing or import, and a table job
## taken off the queue, write nothing.
## A shot import's ask (`submit`) pins the staged file the ask reads, and the store sink
## it fills. `ask_staged_held` holds that ask at its phase, then Clear shot log drops both
## and the job is let go. Seen to fail: the staged pin removed, "the state did not hold
## the staged file while its ask read it"; the sink pin removed, "the state did not hold
## the ask's sink while it ran".
## The window's own listing (`submitList`) needs a display; `list_replaced` runs the same
## submit and pin.
## The Output window's run and name preview fill a sink the same way: `batch_replaced` (a
## stopped run whose sink the next run replaces while it still runs, as after a leave left it
## running) and `preview_replaced` (a new key's sink taken while the old key's job waits) run
## the window's submit and pin (`submitRun`, `vendorPreview`, which need a display). Seen to
## fail: the test's pin removed, "the state did not hold the stopped output batch's sink
## while it ran" and "... the replaced preview's sink while it waited"; on the makers as they
## were (given the sink's `ref`), `work_holds_no_ref`'s "the output batch's work holds its
## sink" (and the preview's work held its sink too). A file written (`outputWork`) is the
## same: `write_owner_dropped` holds it at "writing", drops the owner's sink and lets the
## job end. Seen to fail: the pin removed, "the state did not hold the write's sink while
## it wrote"; on the maker as it was (given the sink's `ref`), "the write holds its sink".
## The phase hook holds only the selected kind of job. Without the phase filter,
## `batch_replaced` fails with "the phase hook held an unrelated job".
## The phase hold waits on the gate alone. Seen to fail: that wait removed, `batch_replaced`
## ("the running output batch was not asked to stop"): the job had ended before cancel.
## The window's five notes (the list, the
## destination check, the import, the values and the shown file's binary values) are private
## to the window: their pins are held by the guard below (each `holdRef` removed alone:
## "`ui.listNote` is listed on PinnedRefs ...: take it off"; each `{.acyclic.}` removed alone:
## "`ListNote`, a pinned sink, is not `{.acyclic.}` on its object type").
## Without a pin of the Recorded positions, it reported `taken` or
## `source.recorded` so.
## Without the CMP job's survey pin, the guard reported `started.source` listed on PinnedRefs.
## With the shot-trace pins listed under `core/state.nim`, the guard reported both shot log
## flow pins as new on PinnedRefs.
## With the slice and SPS pins listed under `core/state.nim`, the guard reported both
## transfer flow pins as new on PinnedRefs.
##
## A replaced map check keeps its stations and relations while its worker is stopped in
## the read, including after abandonment and a file or project close. Quit pins its inputs
## beyond the state's lifetime. Seen to fail with the station hold, the abandoned check's
## transfer to leftChecks, its job ID comparison or the quit pin removed separately.
## The same check exercises the hold, abandonment and quit of its Recorded layer.
##
## The guard, from source text alone (`core/jobs.nim`'s `{.jobMaker.}` refuses a maker's
## `ref` parameter at compile time; this keeps every maker under it):
## - every routine under `src/` that returns a `JobWork` carries `{.jobMaker.}`, but for
##   `NotMakers`; the ones marked `shares(name)` name the same parameters as
##   `SharedRefRows`, a list that only shrinks;
## - no closure of a job's work (`proc (ctx: JobContext)`) is written outside a maker's
##   body but as `ClosureSubmits` counts, file by file: it is counted where it is written,
##   whatever it is bound to or handed to;
## - every `holdRef` call is in `PinnedRefs` with the types it pins, and each pinned sink
##   (`PinnedSinks`) is `{.acyclic.}` on its object type, or is in `CyclicSinks`.
## It cannot see a routine whose head does not say `): JobWork` (a type alias), a closure
## that does not write its parameter as `: JobContext` (a `=>` lambda that leaves the type
## out, a proc a template writes), or a pin's types other than as `PinnedRefs` names them.
## Seen to fail, each removed alone: the unmarked makers' list, `bare_maker` ("`aWork` is
## new on the routines that return a JobWork"); the `shares` list, `shared_maker`; the
## closure count, `closure_written` (and `no_closure_is_written_outside_a_maker`, with a
## typed `let w: JobWork = proc (ctx: JobContext) ...` added to `core/destwatch.nim`:
## "writes 1 closure(s) of a job's work outside a maker, 0 listed"); the pin list,
## `unnamed_pin`; the acyclic check, `cyclic_sink`. A maker's pragma removed fails
## `makers_are_checked`. In `jobClosures`, each alone: with a named routine inside
## another not counted, `do` not read, a word's end not checked or a module-qualified
## `JobContext` not read, `closure_written` fails at that case; with a routine at the left
## margin counted, the `JobWork` type line counted, any parameter list that names a
## `JobContext` taken, or a maker's body not left out (`looseClosures`),
## `no_closure_is_written_outside_a_maker` fails on the sources ("core/jobs.nim: writes 1
## closure(s) of a job's work outside a maker, 0 listed", or another file).
##
## `maker_with_ref_is_refused` runs `nim check` on makers the compile check refuses (a
## `ref` parameter, a `ref` the closure names only through a local, a `ref` in a field's
## `Option`, a closure, a `shares` name that holds no `ref`, a `ref` parameter `shares`
## does not name, a `shares` mark that names none, a routine that makes no `JobWork`, an
## unknown mark, a `var` parameter whose type holds a `ref`) and expects each sentence;
## makers of values, addresses, a `var` of a value, and a `shares` mark that names its
## `ref` pass. Seen to fail, each removed alone in `core/jobs.nim`: the parameter check
## ("not said: job maker `refWork` takes ...", and `heldWork`, whose closure does not
## name the parameter, and `grownWork`, whose extra `ref` is unnamed, and `varRefWork`,
## whose `var` parameter used to crash with `node lacks field: strVal`), the mark's
## no-`ref` check (`noShareWork`), the return-type check, the mark-name check.
##
## The check reads a type as the compiler finally has it: a generic instance by its own
## fields, never by the generic type's source. Refused so: a `ref` under a `when` of a
## generic object (`whenWork`), in a field typed `typeof(mk(T))` (`typeofWork`), written in
## a generic body (`linkedWork`, `treeWork`, `boxWork`, and in a seq of an object,
## `shelfWork`), as a `var`, a `sink` and an `openArray` parameter and through a generic
## maker (`anyWork`); the other branch of that `when` passes (`plainWhenWork`), a `shares`
## mark on such a parameter is taken (`sharedBoxWork`), and a `cdecl` proc, which has no
## environment, passes. A shape of type the check does not know stops the build with a
## sentence that says so (`oddWork`, a field of the type of `nil`). Seen to fail, each
## alone in `core/jobs.nim`: with `refAt` as it was (a generic instance read by its
## arguments and the generic body, an unknown shape taken for no `ref`), none of the eleven
## sentences is said (the first assertion to fail is "not said: job maker `fieldWork` ...
## at `h.kept.val`", the path of the instance's own field); with the last `else` of `refAt`
## a `discard`, "not said: `jobMaker` cannot tell whether `nil`"; with `NoEnvironment`
## naming `nimcall` alone, the allowed makers fail (`fine == 0`: `valueWork` is refused at
## `facts.done`). A closure iterator carries an environment as a closure does, and is
## refused as a parameter and as a field (`stepsWork`, `stepperWork`); with the iterator's
## line of `refAt` removed, "not said: job maker `stepsWork` takes `steps: Steps`" (the
## shape is then one the check does not know).
##
## A job is held at its phase until the gate opens (`holdPhase`). A time-out there let the
## job end before cancel under load (`batch_replaced`: the job was already done). `Patience`
## (`utils/waiting`) is what a test waits to see a project opened.

import std/[assertions, atomics, importutils, os, osproc, sequtils, strutils, times]
import viewSEG/core/units
import parseSEG
import viewSEG/core/[command, edits, jobs, namepreviewjobs, outputbatch, outputjobs, project, reportrun,
  shotlog, shotlogjobs, sigtypes, state, vendormaps, vibfolderconf, vibfolderjobs, vibfolderqc,
  vibprofile]
import viewSEG/core/app/[reportruns, shotimport, shottable]
from viewSEG/core/app/surveystate import SurveyState
from viewSEG/core/survey import RecordedPositions, findTraces, recorded
import viewSEG/core/records/jobqueries
import viewSEG/core/reads/panels as readPanels
import utils/[fixtures, waiting]

const Sample = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shotlog.csv"
const Shots = currentSourcePath().parentDir.parentDir / "samples" / "land" / "shots.sgy"

const
  SrcRoot = currentSourcePath().parentDir.parentDir / "src" / "viewSEG"

  # A maker of each kind the compile check refuses.
  RefusedMakers = """
import std/[critbits, lists, options]
import viewSEG/core/jobs
type
  Holder = object
    name: string
    kept: Option[ref int]
  Made[T] = object
    val: ref T
proc mk(T: typedesc): Made[T] = Made[T]()
type
  WhenGen[T] = object
    when T is int:
      held: ref int
    else:
      plain: int
  TypeofGen[T] = object
    made: typeof(mk(T))
  Box[T] = object
    p: ref T
  Shelf = object
    boxes: seq[Box[int]]
  Odd = object
    spare: typeof(nil)
  Steps = iterator (): int {.closure.}
  Stepper = object
    step: Steps
proc refWork(into: ref int64): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = into[] = 1
proc fieldWork(h: Holder): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard h.name
proc closureWork(ask: proc (): int {.gcsafe.}): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard ask()
proc heldWork(into: ref int64): JobWork {.jobMaker.} =
  let held = into
  result = proc (ctx: JobContext) {.gcsafe.} = held[] = 1
proc noShareWork(n: int): JobWork {.jobMaker: shares(n).} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard n
proc grownWork(into: ref int64; also: ref int): JobWork {.jobMaker: shares(into).} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard also[]
proc varRefWork(h: var Holder): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard h.kept
proc openShare(n: int): JobWork {.jobMaker: shares.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard n
proc count(n: int): int {.jobMaker.} = n
proc otherWork(n: int): JobWork {.jobMaker: copies.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard n
proc whenWork(g: WhenGen[int]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc typeofWork(g: TypeofGen[int]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc linkedWork(l: SinglyLinkedList[int]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc treeWork(t: CritBitTree[int]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc boxWork(b: Box[int]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc shelfWork(s: Shelf): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc varBoxWork(b: var Box[int]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc sinkBoxWork(b: sink Box[int]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc openBoxWork(b: openArray[Box[int]]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc anyWork[T](x: T): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
discard anyWork(Box[int]())
proc oddWork(o: Odd): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc stepsWork(steps: Steps): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
proc stepperWork(s: Stepper): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
"""

  # What `nim check` says of `RefusedMakers`, one line each.
  RefusedSaying = [
    "job maker `refWork` takes `into: ref int64`, which holds a `ref` at `into`: a job is " &
      "given addresses and values, never a `ref` the UI thread also holds. Take a `ptr`",
    "job maker `fieldWork` takes `h: Holder`, which holds a `ref` at `h.kept.val`",
    "job maker `closureWork` takes `ask: proc (): int {.gcsafe.}`, which holds a `ref` at " &
      "`ask (a closure's environment)`",
    "job maker `heldWork` takes `into: ref int64`, which holds a `ref` at `into`",
    "job maker `noShareWork` marks `n` on `shares` but it holds no `ref`: drop the name",
    "job maker `grownWork` takes `also: ref int`",
    "job maker `varRefWork` takes `h: var Holder`, which holds a `ref` at `h.kept.val`",
    "`shares` names the parameters that still hold a `ref`",
    "`jobMaker` is for a proc that returns a `JobWork`",
    "`jobMaker` takes one mark, `shares`, naming the ref parameters it still takes",
    "job maker `whenWork` takes `g: WhenGen[int]`, which holds a `ref` at `g.held`",
    "job maker `typeofWork` takes `g: TypeofGen[int]`, which holds a `ref` at `g.made.val`",
    "job maker `linkedWork` takes `l: SinglyLinkedList[int]`, which holds a `ref` at `l.head`",
    "job maker `treeWork` takes `t: CritBitTree[int]`, which holds a `ref` at `t.root`",
    "job maker `boxWork` takes `b: Box[int]`, which holds a `ref` at `b.p`",
    "job maker `shelfWork` takes `s: Shelf`, which holds a `ref` at `s.boxes[].p`",
    "job maker `varBoxWork` takes `b: var Box[int]`, which holds a `ref` at `b.p`",
    "job maker `sinkBoxWork` takes `b: sink[Box[int]]`, which holds a `ref` at `b[].p`",
    "job maker `openBoxWork` takes `b: openArray[Box[int]]`, which holds a `ref` at `b[].p`",
    "job maker `anyWork` takes `x: Box[int]`, which holds a `ref` at `x.p`",
    "`jobMaker` cannot tell whether `nil` (at `o.spare`, nnkSym) holds a `ref`: it does not " &
      "know this shape of type, and a shape it does not know stops the build.",
    "job maker `stepsWork` takes `steps: Steps`, which holds a `ref` at `steps (a closure " &
      "iterator's environment)`",
    "job maker `stepperWork` takes `s: Stepper`, which holds a `ref` at `s.step (a closure " &
      "iterator's environment)`",
  ]

  # Makers the compile check lets through: values and addresses, and the shares mark.
  AllowedMakers = """
import std/[options, tables]
import viewSEG/core/jobs
type
  Facts = object
    names: seq[string]
    sizes: Table[string, Option[int64]]
    done: proc (code: cint) {.cdecl.}
  WhenGen[T] = object
    when T is int:
      held: ref int
    else:
      plain: int
  Box[T] = object
    p: ref T
proc valueWork(into: ptr int64; facts: Facts; at: ptr Facts; ask: proc (): int {.nimcall.}):
    JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = into[] = facts.names.len + at.names.len
proc addressWork(into: ptr int64): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = into[] = 1
proc shareWork(into: ref int64): JobWork {.jobMaker: shares(into).} =
  result = proc (ctx: JobContext) {.gcsafe.} = into[] = 1
proc varWork(n: var int): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard n
proc plainWhenWork(g: WhenGen[string]): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard g.plain
proc sharedBoxWork(b: Box[int]): JobWork {.jobMaker: shares(b).} =
  result = proc (ctx: JobContext) {.gcsafe.} = discard
"""

  # Routines under `src/` that return a `JobWork` but make none, each with why.
  NotMakers = [
    ("core/jobs.nim", "cancelQueued", "takes a queued job's work off its queue to drop it"),
  ]

  # The makers whose work holds a `ref` the UI thread holds too, with the parameters
  # `{.jobMaker: shares(name).}` names, in parameter order. Only shrinks: a name leaves
  # it when that parameter is given an address instead.
  SharedRefRows = [
  ]

  # The files that write a closure of a job's work outside a maker (each hands a literal
  # straight to `submit`), with how many: its captures are no maker's parameters, so the
  # compile check never sees them. Only shrinks.
  ClosureSubmits = [
    ("core/app/browsedrop.nim", 1),
    ("ui/imgui/missingwindow.nim", 1),
    ("ui/imgui/qualitywindow.nim", 1),
  ]

  # Every `holdRef` call under `src/`: its file, what it pins, and that object's types
  # (read by hand: a new pin names its types here).
  PinnedRefs = [
    ("core/flows/base.nim", "pin", ""), # the forwarder to the survey's `holdRef`
    ("core/flows/survey.nim", "calls.join", "JoinedSurvey"),
    ("core/flows/geometry.nim", "started.source", "FoldSurvey"),
    ("core/flows/survey.nim", "taken", "RecordedPositions"),
    ("core/flows/mapqc.nim", "source.recorded", "RecordedPositions"),
    ("core/flows/records.nim", "held.pin",
      "ShotTableSink ShotEditSink StoreSink ShotLogSink ShotInput"),
    ("core/flows/shotlog.nim", "index", "ShotIndex"),
    ("core/flows/shotlog.nim", "state.stSink", "ShotTraceSink"),
    ("core/flows/transfer.nim", "state.cutSink", "CutSink"),
    ("core/flows/transfer.nim", "state.spsSink", "SpsSink"),
    ("core/flows/files.nim", "state.recSink", "RecordingSink"),
    ("core/state.nim", "state.jobCounts.commitPin", "CountSink"),
    ("core/state.nim", "state.jobCounts.commitPin", "CountSink"),
    ("core/flows/shotlog.nim", "sink", "ShotLogSink"),
    ("core/flows/shotlog.nim", "w.sink", "ShotLogSink"),
    ("core/flows/shotlog.nim", "table", "ShotTableSink"),
    ("core/flows/survey.nim", "preplot", "SurveyPreplot"),
    ("core/reportrun.nim", "sink", "FolderQcSink"),
    ("core/reportrun.nim", "listSink", "FolderListSink"),
    ("core/qualityjobs.nim", "pin", "QualitySink QualityNote JoinedSurvey JobCountInputs"),
    ("core/qualityjobs.nim", "scan", "AddScan"),
    ("core/qualityjobs.nim", "mine", "JobCountInputs"),
    ("core/qualityjobs.nim", "joined", "JoinedSurvey"),
    ("ui/imgui/cutgatherdialog.nim", "watched.pin", "DestSink"),
    ("ui/imgui/cutgatherdialog.nim", "ui.cache", "HeldCache"),
    ("ui/imgui/shotlogwindow.nim", "watched.pin", "DestSink"),
    ("ui/imgui/vibfolderwindow.nim", "ui.listSink", "FolderListSink"),
    ("ui/imgui/outputwindow.nim", "ui.listNote", "ListNote"),
    ("ui/imgui/outputwindow.nim", "ui.refuseNote", "RefuseNote"),
    ("ui/imgui/outputwindow.nim", "ui.importNote", "ImportNote"),
    ("ui/imgui/outputwindow.nim", "ui.sink", "BatchSink"),
    ("ui/imgui/outputwindow.nim", "ui.vendor.sink", "VendorPreview"),
    ("ui/imgui/outputwindow.nim", "ui.valuesNote", "ValuesNote"),
    ("ui/imgui/outbinary.nim", "ui.binNote", "ShownNote"),
  ]

  # The pinned types a job writes into, with the file that declares them: each is
  # `{.acyclic.}` on its object type, so ORC never walks one while the job writes it.
  PinnedSinks = [
    ("core/vibfolderjobs.nim", "FolderListSink"),
    ("core/vibfolderjobs.nim", "FolderQcSink"),
    ("core/shotlogjobs.nim", "ShotLogSink"),
    ("core/app/shottable.nim", "ShotTableSink"),
    ("core/app/shottable.nim", "ShotEditSink"),
    ("core/app/shotimport.nim", "StoreSink"),
    ("core/destwatch.nim", "DestSink"),
    ("core/shotselect.nim", "ShotTraceSink"),
    ("core/recordingkind.nim", "RecordingSink"),
    ("core/cutgatherjobs.nim", "CutSink"),
    ("core/shotspsjobs.nim", "SpsSink"),
    ("core/app/jobcountcommit.nim", "CountSink"),
    ("core/records/jobqueries.nim", "ShotInput"),
    ("core/shotfollow.nim", "ShotIndex"),
    ("core/cutgatherjobs.nim", "HeldCache"),
    ("core/qualityjobs.nim", "QualitySink"),
    ("core/qualityjobs.nim", "QualityNote"),
    ("ui/imgui/outputwindow.nim", "ListNote"),
    ("ui/imgui/outputwindow.nim", "RefuseNote"),
    ("ui/imgui/outputwindow.nim", "ImportNote"),
    ("ui/imgui/outputwindow.nim", "ValuesNote"),
    ("ui/imgui/outbinary.nim", "ShownNote"),
    ("core/outputbatch.nim", "BatchSink"),
    ("core/namepreviewjobs.nim", "VendorPreview"),
  ]

  # Of `PinnedSinks`, the ones not `{.acyclic.}` yet. Only shrinks.
  CyclicSinks = [
    "QualitySink", "QualityNote",
  ]

func codeOf(line: string): string =
  ## `line` up to a comment (a `#` outside a string).
  var quoted = false
  result = line
  for i, c in line:
    if c == '"': quoted = not quoted
    elif c == '#' and not quoted: return line[0 ..< i]

func shareOf(head: string): tuple[mark, names: string] =
  ## The `jobMaker` mark of a routine's head, and the parameter names `shares` lists.
  ## ("", "") is the plain pragma; ("none", "") is none.
  let at = head.find("{.jobMaker")
  if at < 0: return ("none", "")
  let after = head[at + "{.jobMaker".len .. ^1]
  if after.len == 0 or after[0] != ':': return ("", "")
  let rest = after[1 .. ^1].strip
  if rest.startsWith("shares("):
    let close = rest.find(')')
    let inside = if close < 0: "" else: rest["shares(".len ..< close]
    var names: seq[string] = @[]
    for part in inside.split(','):
      let n = part.strip
      if n.len > 0: names.add n
    return ("shares", names.join(" "))
  (rest.split({'.', '}', ' ', ',', '('})[0], "")

func indentOf(line: string): int =
  ## How far `line` is indented.
  result = 0
  while result < line.len and line[result] == ' ': inc result

func makers(text: string): seq[tuple[name, mark, names: string; lines: Slice[int]]] =
  ## The routines of `text` that return a `JobWork`, with their `jobMaker` mark: "" for
  ## the plain pragma, "none" for none, and the names a `shares` mark lists. A head runs
  ## from `proc`/`func` and a name to the line that ends in `=` (or a forward
  ## declaration's last line). `lines` is the routine whole, from 0: its head and its
  ## body, which ends before the next line of code indented no further than the head.
  let lines = text.splitLines
  for i, line in lines:
    let s = line.strip
    var name = ""
    for word in ["proc ", "func "]:
      if s.startsWith(word):
        let rest = s[word.len .. ^1]
        var n = 0
        while n < rest.len and (rest[n].isAlphaNumeric or rest[n] == '_'): inc n
        name = rest[0 ..< n]
    if name.len > 0:
      var head = ""
      var j = i
      while j < lines.len and j < i + 12:
        let code = lines[j].codeOf.strip
        head.add " " & code
        if code.endsWith("=") or (j > i and code.len == 0): break
        inc j
      if "): JobWork" in head:
        let (mark, names) = shareOf(head)
        var last = min(j, lines.high)
        for k in last + 1 .. lines.high:
          if lines[k].codeOf.strip.len > 0:
            if indentOf(lines[k]) <= indentOf(line): break
            last = k
        result.add (name, mark, names, i .. last)

func callArgs(text: string; at: int): string =
  ## The text between the parenthesis that opens at `at` and the one that closes it.
  var depth = 0
  for i in at ..< text.len:
    if text[i] == '(': inc depth
    elif text[i] == ')':
      dec depth
      if depth == 0: return text[at + 1 ..< i]
  ""

func isWord(text, word: string; at: int): bool =
  let before = at == 0 or not (text[at - 1].isAlphaNumeric or text[at - 1] == '_')
  let after = at + word.len
  before and (after >= text.len or not (text[after].isAlphaNumeric or text[after] == '_'))

func jobClosures(text: string): seq[int] =
  ## The line (from 0) of each closure of a job's work that `text` writes: a `proc` or a
  ## `do` whose one parameter is a `JobContext`, without a name, or named inside another
  ## routine (it captures like a literal). Not one: a routine at the left margin (it
  ## captures nothing) and the type `JobWork` itself. Read where it is written: what it
  ## is bound to (a typed `let`, a tuple, a field) or handed to does not matter.
  var code = ""
  for line in text.splitLines: code.add line.codeOf & "\n"
  var line = 0
  var lineStart = 0
  for i in 0 ..< code.len:
    if code[i] == '\n':
      inc line
      lineStart = i + 1
    for word in ["proc", "do"]:
      if code.continuesWith(word, i) and isWord(code, word, i):
        var j = i + word.len
        while j < code.len and code[j] == ' ': inc j
        let named = j < code.len and code[j] != '('
        while j < code.len and (code[j].isAlphaNumeric or code[j] in {'_', '*'}): inc j
        let params = if j < code.len and code[j] == '(': callArgs(code, j).split(':') else: @[]
        let atMargin = named and lineStart == i
        let isType = code[lineStart ..< i].strip == "JobWork* ="
        if params.len == 2 and params[1].strip.split('.')[^1] == "JobContext" and
            not atMargin and not isType:
          result.add line

func looseClosures(text: string): int =
  ## How many closures of a job's work `text` writes outside the body of a routine that
  ## carries `{.jobMaker.}`: no compile check sees what such a closure captures.
  let found = makers(text)
  for line in jobClosures(text):
    if not found.anyIt(it.mark != "none" and line in it.lines): inc result

func pins(text: string): seq[string] =
  ## What each `holdRef` call of `text` pins (its last argument), its declaration left out.
  var at = text.find("holdRef(")
  while at >= 0:
    if not text[max(0, at - 5) ..< at].endsWith("proc "):
      let args = callArgs(text, at + "holdRef".len).split(',')
      result.add args[^1].strip
    at = text.find("holdRef(", at + 1)

func acyclicIn(text, name: string): bool =
  ## Whether type `name`, declared in `text`, is `{.acyclic.}` on its object type: itself
  ## when it is `ref object`, else the object it is a `ref` of, declared in `text` too.
  result = false
  for line in text.splitLines:
    let s = line.codeOf.strip
    if s.startsWith(name & "*") or s.startsWith(name & " ") or s.startsWith(name & "="):
      let parts = s.split('=', 1)
      if parts.len == 2:
        let target = parts[1].strip
        if "acyclic" in parts[0]: return true
        if target.startsWith("ref ") and not target.startsWith("ref object"):
          let obj = target["ref ".len .. ^1].strip
          if obj != name: return acyclicIn(text, obj)

proc checked(dir, name, text: string): (string, int) =
  ## What `nim check` says of `text`, written to `dir`, with the program's sources and the
  ## libraries of the project's `nim.cfg` on its path.
  let file = dir / name
  writeFile(file, text)
  let root = SrcRoot.parentDir.parentDir
  var args = @[getCurrentCompilerExe(), "check", "--hints:off", "--warnings:off",
    "--errorMax:50", "--noNimblePath", "--nimcache:" & dir / "cache",
    "--path:" & SrcRoot.parentDir]
  for line in lines(root / "nim.cfg"):
    if line.startsWith("--path:"):
      args.add "--path:" & root / line["--path:".len .. ^1].strip(chars = {'"'})
  args.add file
  execCmdEx(quoteShellCommand(args))

proc sources(): seq[(string, string)] =
  ## Each `.nim` file under `src/viewSEG`, as its path below it and its text.
  for path in walkDirRec(SrcRoot):
    if path.endsWith(".nim"):
      result.add (path.relativePath(SrcRoot).replace('\\', '/'), readFile(path))

func listProblems(what: string; found, listed: openArray[(string, string)]): seq[string] =
  ## `found` against `listed`, as multisets: one more found fails (the list only shrinks),
  ## one listed and gone fails (take it off).
  var rest = @listed
  for f in found:
    let i = rest.find(f)
    if i >= 0: rest.delete(i)
    else: result.add f[0] & ": `" & f[1] & "` is new on " & what & ", which only shrinks"
  for r in rest: result.add r[0] & ": `" & r[1] & "` is listed on " & what & ": take it off"

func shareProblems(found, listed: openArray[(string, string, string)]): seq[string] =
  ## `found` against `listed` (file, maker, parameter names), as multisets.
  var rest = @listed
  for f in found:
    let i = rest.find(f)
    if i >= 0: rest.delete(i)
    else:
      result.add f[0] & ": `" & f[1] & "` shares `" & f[2] &
        "`, not a row of SharedRefRows (which only shrinks)"
  for r in rest:
    result.add r[0] & ": `" & r[1] & "` sharing `" & r[2] &
      "` is listed on SharedRefRows: take it off"

func makerProblems(files: openArray[(string, string)]): seq[string] =
  ## Every routine returning a `JobWork` carries `{.jobMaker.}` (or is in `NotMakers`), and
  ## the parameters a `shares` mark names equal `SharedRefRows`.
  var shares: seq[(string, string, string)] = @[]
  var bare: seq[(string, string)] = @[]
  for (file, text) in files:
    for (name, mark, names, _) in makers(text):
      case mark
      of "none": bare.add (file, name)
      of "shares": shares.add (file, name, names)
      else: discard
  result = listProblems("the routines that return a JobWork without {.jobMaker.} (NotMakers)",
    bare, NotMakers.mapIt((it[0], it[1])))
  result.add shareProblems(shares, SharedRefRows)

func submitProblems(files: openArray[(string, string)]): seq[string] =
  ## The closures of a job's work written outside a maker are as many, file by file, as
  ## `ClosureSubmits`.
  for (file, text) in files:
    let n = looseClosures(text)
    var listed = 0
    for (f, count) in ClosureSubmits:
      if f == file: listed = count
    if n != listed:
      result.add file & ": writes " & $n & " closure(s) of a job's work outside a maker, " &
        $listed & " listed in ClosureSubmits (which only shrinks: make the work in a maker)"

func pinProblems(files: openArray[(string, string)]): seq[string] =
  ## Each `holdRef` call is in `PinnedRefs`; each type of `PinnedSinks` is pinned and is
  ## `{.acyclic.}`, or is in `CyclicSinks`, which only shrinks.
  var found: seq[(string, string)] = @[]
  for (file, text) in files:
    for pin in pins(text): found.add (file, pin)
  var listed: seq[(string, string)] = @[]
  for (file, pin, _) in PinnedRefs: listed.add (file, pin)
  result = listProblems("PinnedRefs (name the types it pins)", found, listed)
  for (file, name) in PinnedSinks:
    if not PinnedRefs.anyIt(name in it[2].splitWhitespace):
      result.add file & ": `" & name & "` is pinned by no `holdRef`: take it off PinnedSinks"
    var text = ""
    for (f, t) in files:
      if f == file: text = t
    let acyclic = acyclicIn(text, name)
    if acyclic and name in CyclicSinks:
      result.add file & ": `" & name & "` is `{.acyclic.}` now: take it off CyclicSinks"
    elif not acyclic and name notin CyclicSinks:
      result.add file & ": `" & name & "`, a pinned sink, is not `{.acyclic.}` on its " &
        "object type (`XObj {.acyclic.} = object`)"

type
  HeldJob = enum
    hjBlocker, hjVibratorList, hjBatch, hjVibratorQc, hjShotImport, hjShotAsk, hjWrite, hjRecord

  CheckEnd = enum
    ceClose, ceLeave, ceQuit

# The hook reports the phase text. Each job kind is held at this fixture's first phase.
const FirstPhase = [
  hjBlocker: "hold",
  hjVibratorList: ListingPhase,
  hjBatch: "file 1 of 1: gone.sgy",
  hjVibratorQc: "judging 1 file",
  hjShotImport: "reading",
  hjShotAsk: "comparing the shot log with the shot table",
  hjWrite: "writing",
  hjRecord: "reading the record"
]

var
  gate: Gate
  arm: Atomic[bool]
  heldJob: Atomic[HeldJob]
  seen: Atomic[int]

proc holdPhase(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if back or not arm.load or phase != FirstPhase[heldJob.load]: return
  arm.store(false)
  seen.store(seen.load + 1)
  while not gate.isOpen:
    sleep 1

proc ended(jobs: Jobs; id: JobId): bool =
  let info = jobs.info(id)
  info.isSome and info.get.state in {jsDone, jsFailed, jsCancelled}

proc holdWork(): JobWork =
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase("hold")

proc armHook(kind: HeldJob) =
  gate.close()
  seen.store(0)
  heldJob.store(kind)
  arm.store(true)
  setJobHook(holdPhase)

proc holdLane(jobs: Jobs) =
  ## Holds the background lane with a job of the test: what is queued behind it waits.
  armHook(hjBlocker)
  discard jobs.submit(JobSpec(title: "hold", lane: jlBackground), holdWork())
  doAssert waitUntil(seen.load == 1), "the background lane was not held"

proc openState(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

template letGo(copy: untyped) =
  ## Under AddressSanitizer the test's own copy goes before the job goes on.
  when defined(useMalloc): copy = nil

template unique(copy: untyped): bool =
  ## Whether the test's copy is the last reference; always so once it has let go.
  copy.isNil or isUniqueRef(copy)

template finish(st: var AppState) =
  gate.open()
  setJobHook(nil)
  discard st.shutdown()

proc stageSession(st: var AppState; staged: var ShotLogSink; table: var ShotTableSink) =
  ## Imports the sample with no project and takes its end while the background lane is
  ## held: the table for this run only is then queued behind it. `staged` (the import's
  ## sink, which holds the staged file the table job reads) and `table` (what that job
  ## fills) are the test's own copies; the state has dropped its import entry.
  privateAccess(AppState)
  privateAccess(typeof(st.shotWork[0]))
  privateAccess(ShotTable)
  st.apply Command(kind: ckImportShotLog, logPath: Sample)
  doAssert st.shotWork.len == 1, "the import was not submitted"
  let read = st.shotWork[0].job
  staged = st.shotWork[0].sink
  doAssert waitUntil(st.jobs.ended(read)), "the import did not end"
  st.jobs.holdLane()
  doAssert waitUntil((discard st.drainInbox(); st.shotWork.len == 0)),
    "the import's end was not taken"
  table = st.shotTable.sink
  doAssert table != nil and st.jobs.info(st.shotTable.job).get.state == jsQueued,
    "no table for this run only waits behind the held lane"

proc main*() =
  block makers_are_checked:
    let found = makerProblems(sources())
    doAssert found.len == 0, found.join("\n")

  block no_closure_is_written_outside_a_maker:
    let found = submitProblems(sources())
    doAssert found.len == 0, found.join("\n")

  block pinned_sinks_are_acyclic:
    let found = pinProblems(sources())
    doAssert found.len == 0, found.join("\n")

  block bare_maker:
    let bare = makerProblems(@[("core/x.nim",
      "proc aWork(p: int;\n    q: string): JobWork =\n  nil\n")])
    doAssert bare.anyIt("`aWork` is new on the routines that return a JobWork" in it), $bare
    let checked = makerProblems(@[("core/x.nim",
      "proc aWork(p: int;\n    q: string): JobWork {.jobMaker.} =\n  nil\n")])
    doAssert not checked.anyIt("aWork" in it), $checked
    doAssert makerProblems([]).anyIt("`cancelQueued` is listed on the routines" in it)

  block shared_maker:
    let shared = makerProblems(@[("core/x.nim",
      "proc bWork(s: S): JobWork {.jobMaker: shares(s).} =\n")])
    doAssert shared.anyIt("`bWork` shares `s`" in it), $shared
    doAssert not makerProblems([]).anyIt("SharedRefRows" in it)
    var files = sources()
    for f in files.mitems:
      if f[0] == "core/cutgatherjobs.nim":
        f[1] = f[1].replace("into: ptr HeldCount): JobWork {.jobMaker.} =",
          "into: ptr HeldCount): JobWork {.jobMaker: shares(cache).} =")
    let grown = makerProblems(files)
    doAssert grown.anyIt("shares `cache`" in it), $grown

  block closure_written:
    const Work = "proc (ctx: JobContext) {.gcsafe.} =\n    discard\n"
    let literal = "  id = jobs.submit(spec, " & Work.strip & ")\n"
    doAssert looseClosures(literal) == 1
    doAssert looseClosures("  id = jobs.submit(spec, aWork(x))\n") == 0
    let plain = "  let w = " & Work & "  id = jobs.submit(spec, w)\n"
    doAssert looseClosures(plain) == 1, "a plain local"
    let typed = "  let w: JobWork = " & Work & "  id = jobs.submit(spec, w)\n"
    doAssert looseClosures(typed) == 1, "a typed let"
    let tupled = "  let (w, n) = (" & Work.strip & ", 1)\n  id = jobs.submit(spec, w)\n"
    doAssert looseClosures(tupled) == 1, "a tuple unpack"
    let hidden = "  let w = " & Work & "  let v = if true: w else: nil\n" &
      "  id = jobs.submit(spec, v)\n"
    doAssert looseClosures(hidden) == 1, "a closure handed on under another name"
    doAssert looseClosures("  x.work = proc(c:JobContext) =\n    discard\n") == 1, "a field"
    doAssert looseClosures("proc start() =\n  proc run(ctx: JobContext) =\n    discard\n" &
      "  id = jobs.submit(spec, run)\n") == 1, "a named routine inside another"
    doAssert looseClosures("  id = jobs.submit(spec) do (ctx: JobContext):\n    discard\n") == 1,
      "a do block"
    doAssert looseClosures("proc checkCancelled*(ctx: JobContext) =\n  discard\n") == 0,
      "a routine at the left margin"
    doAssert looseClosures("  JobWork* = proc (ctx: JobContext) {.closure, gcsafe.}\n") == 0,
      "the type line"
    doAssert looseClosures("  One* = proc (env: ptr Env; ctx: JobContext) {.nimcall.}\n") == 0,
      "a proc type of two parameters"
    doAssert looseClosures("  # as proc (ctx: JobContext) does\n") == 0, "a comment"
    doAssert looseClosures("  undo (ctx: JobContext)\n") == 0, "a word that ends in do"
    doAssert looseClosures("  w = proc (ctx: jobs.JobContext) =\n    discard\n") == 1,
      "a qualified type"
    const Maker = "proc aWork(n: int): JobWork {.jobMaker.} =\n  result = " & Work
    doAssert jobClosures(Maker) == @[1]
    doAssert looseClosures(Maker) == 0, "a maker's own closure"
    doAssert looseClosures(Maker & "\nproc other() =\n  let w = " & Work) == 1,
      "a closure after a maker's body"
    doAssert looseClosures(Maker.replace(" {.jobMaker.}", "")) == 1, "an unmarked maker's"
    let found = submitProblems([("ui/x.nim", literal)])
    doAssert found.anyIt("ui/x.nim: writes 1 closure(s)" in it), $found
    let held = submitProblems([("ui/y.nim", typed)])
    doAssert held.anyIt("ui/y.nim: writes 1 closure(s)" in it), $held

  block unnamed_pin:
    doAssert pins("  st.holdRef(id, fresh)\n  for p in [a, b]: st.holdRef(job, p)\n") ==
      @["fresh", "p"]
    let unnamed = pinProblems([("core/x.nim", "  st.holdRef(id, fresh)\n")])
    doAssert unnamed.anyIt("`fresh` is new on PinnedRefs" in it), $unnamed

  block cyclic_sink:
    doAssert acyclicIn("  AObj* {.acyclic.} = object of RootObj\n  A* = ref AObj\n", "A")
    doAssert acyclicIn("  A {.acyclic.} = ref object\n", "A")
    doAssert not acyclicIn("  AObj* = object of RootObj\n  A* = ref AObj\n", "A")
    doAssert not acyclicIn("  A* = ref object\n  AObj* {.acyclic.} = object\n", "A")
    var files = sources()
    for f in files.mitems:
      if f[0] == "core/vibfolderjobs.nim":
        f[1] = f[1].replace("FolderQcSinkObj* {.acyclic.} =", "FolderQcSinkObj* =")
    let cyclic = pinProblems(files)
    doAssert cyclic.anyIt("`FolderQcSink`, a pinned sink, is not `{.acyclic.}`" in it), $cyclic

  block maker_with_ref_is_refused:
    let dir = getTempDir() / ("viewseg-jobmaker-" & $getCurrentProcessId())
    createDir(dir)
    defer: removeDir(dir)
    let (refused, code) = checked(dir, "refused.nim", RefusedMakers)
    doAssert code != 0, "a maker that takes a `ref` compiled"
    let said = refused.splitLines.filterIt("Error:" in it)
    for want in RefusedSaying:
      doAssert said.anyIt(want in it), "not said: " & want & "\n" & refused
    doAssert said.len == RefusedSaying.len, refused
    let (allowed, fine) = checked(dir, "allowed.nim", AllowedMakers)
    doAssert fine == 0, allowed

  privateAccess(AppState)
  let root = getTempDir() / ("viewseg-jobrefs-" & $getCurrentProcessId())
  createDir(root)
  let config = root / "config"
  createDir(config)
  let junk = root / "notes.txt"
  writeFile(junk, "x")
  let missing = root / "missing.vib"
  let choice = FolderChoice(files: @[junk])

  block work_holds_no_ref:
    var st = openState(config)
    defer: finish(st)
    let listed = FolderListSink()
    let judged = FolderQcSink()
    let read = ShotLogSink()
    let list = folderListWork(choice, addr listed[])
    let judge = folderQcWork(VibQcAsk(), VibJobWeights(), @[], addr judged[], usMetric)
    let imported = importShotLog(Sample, ShotLogMap(), false, addr read[])
    doAssert isUniqueRef(listed), "the listing's work holds its sink"
    doAssert isUniqueRef(judged), "the QC run's work holds its sink"
    doAssert isUniqueRef(read), "the import's work holds its sink"
    doAssert list != nil and judge != nil and imported != nil
    let batch = BatchSink()
    let preview = VendorPreview()
    let wrote = outputBatchWork(BatchAsk(), RecordsAccess(), @[], addr batch[])
    let previewed = vendorPreviewWork(nil, SignatureFacts(), FileEdits(), false, @[],
      VendorRegistry(), "", addr preview[])
    doAssert isUniqueRef(batch), "the output batch's work holds its sink"
    doAssert isUniqueRef(preview), "the vendor name preview's work holds its sink"
    doAssert wrote != nil and previewed != nil
    st.jobs.holdLane()
    let input = new ShotInput
    let table = ShotTableSink()
    privateAccess(ShotTable)
    var t = ShotTable()
    let job = t.holdSessionTable(st.jobs, input, table)
    t.sink = nil
    doAssert isUniqueRef(input), "the table job holds the staged file"
    doAssert isUniqueRef(table), "the table job holds its sink"
    doAssert st.jobs.cancel(job), "the queued table job was not taken off"

  block list_replaced:
    # the window's listing (`submitList`): a new choice replaces its sink while it runs
    var st = openState(config)
    defer: finish(st)
    armHook(hjVibratorList)
    var sink = FolderListSink()
    let job = st.jobs.submit(folderListSpec(choice), folderListWork(choice, addr sink[]))
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the list job did not reach its phase"
    var first = sink
    sink = FolderListSink()
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.ended(job)), "the replaced list job did not end"
    doAssert pinned, "the state did not hold the listing's sink while it ran"
    doAssert first.unique, "the state still holds the listing's sink after it"
    if not first.isNil: doAssert first.files.len == 1, "the list job did not fill the sink"

  block batch_replaced:
    # the Output window's run (`submitRun`): stopped, and its sink replaced by the next
    # run's while the stopped one still runs (a run left behind by a leave is listed as
    # cancelled while its work goes on, and the window may then start another)
    var st = openState(config)
    defer: finish(st)
    let source = root / "batch"
    createDir(source)
    let ask = BatchAsk(root: source, destRoot: root / "written",
      items: @[BatchItem(source: source / "gone.sgy", relative: "gone.sgy")])
    armHook(hjBatch)
    let other = st.jobs.submit(JobSpec(title: "hold", lane: jlInteractive), holdWork())
    doAssert waitUntil(st.jobs.ended(other) or seen.load == 1) and st.jobs.ended(other),
      "the phase hook held an unrelated job"
    var sink = BatchSink()
    let job = st.jobs.submit(outputBatchSpec(ask),
      outputBatchWork(ask, st.recordsAccess, @[], addr sink[]))
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the output batch did not reach its first file"
    doAssert st.jobs.cancel(job), "the running output batch was not asked to stop"
    var first = sink
    sink = BatchSink()
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.ended(job)), "the stopped output batch did not end"
    doAssert pinned, "the state did not hold the stopped output batch's sink while it ran"
    doAssert first.unique, "the state still holds the stopped output batch's sink after it"
    if not first.isNil:
      doAssert first.result.cancelled and first.result.skipped == 1,
        "the stopped output batch did not fill its sink: " & $first.result

  block preview_replaced:
    # the Output window's name preview (`vendorPreview`): a new key asks again and the
    # window's state takes a new sink while the old key's job waits for its lane
    var st = openState(config)
    defer: finish(st)
    var f = openSeismic(Shots, keys = true)
    defer: f.close()
    st.jobs.holdLane()
    var sink = VendorPreview()
    let job = st.jobs.submit(vendorPreviewSpec("shots.sgy", Shots),
      vendorPreviewWork(addr f, SignatureFacts(), FileEdits(), false, @[], VendorRegistry(),
      "old key", addr sink[]))
    st.holdRef(job, sink)
    doAssert st.jobs.info(job).get.state == jsQueued, "the preview did not wait behind the lane"
    var first = sink
    sink = VendorPreview()
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.ended(job)), "the replaced preview did not end"
    doAssert st.jobs.info(job).get.state == jsDone, "the replaced preview did not run"
    doAssert pinned, "the state did not hold the replaced preview's sink while it waited"
    doAssert first.unique, "the state still holds the replaced preview's sink after it"
    if not first.isNil:
      doAssert first.ready and first.key == "old key", "the preview did not fill its sink"

  block qc_replaced:
    var st = openState(config)
    defer: finish(st)
    armHook(hjVibratorQc)
    let files = @[FolderListed(path: missing)]
    var first = st.judgeFiles(VibQcConfig(), files, FolderChoice())
    let job = st.folderRun(frVibrator).job
    doAssert waitUntil(seen.load == 1), "the QC run did not reach its phase"
    discard st.judgeFiles(VibQcConfig(), files, FolderChoice())
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the replaced QC run did not end"
    doAssert st.jobs.info(job).get.state == jsDone, "the first QC run did not run to its end"
    doAssert pinned, "the state did not hold the first QC run's sink while it ran"
    doAssert first.unique, "the state still holds the first QC run's sink after it"
    if not first.isNil: doAssert first.result.rows.len == 1, "the QC job did not fill the sink"

  block agent_listing_replaced:
    var st = openState(config)
    defer: finish(st)
    privateAccess(typeof(st.vibProfileOverlay))
    st.vibProfileOverlay.on = true
    armHook(hjVibratorList)
    st.apply Command(kind: ckRunVibratorQc, vibFolder: root)
    let job = st.folderRun(frVibrator).listJob
    doAssert job != NoJob, "the agent's run did not list"
    doAssert waitUntil(seen.load == 1), "the agent's listing did not reach its phase"
    var first = FolderListSink(st.folderRun(frVibrator).listSink)
    st.apply Command(kind: ckCancelJob, job: job)
    st.apply Command(kind: ckRunVibratorQc, vibFolder: root)
    doAssert st.folderRun(frVibrator).listJob notin [NoJob, job],
      "the agent's run did not start again"
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the agent's listings did not end"
    doAssert pinned, "the state did not hold the stopped listing's sink while it ran"
    doAssert first.unique, "the state still holds the stopped listing's sink after it"

  block import_cleared:
    var st = openState(config)
    defer: finish(st)
    privateAccess(typeof(st.shotWork[0]))
    armHook(hjShotImport)
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert waitUntil(seen.load == 1), "the import command did not reach reading"
    var first = st.shotWork[0].sink
    st.apply Command(kind: ckClearShotLog)
    doAssert st.shotWork.len == 0, "Clear shot log kept the import"
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the cleared import did not end"
    doAssert pinned, "the state did not hold the cleared import's sink while it read"
    doAssert first.unique, "the state still holds the cleared import's sink after it"

  block session_staged_held:
    var st = openState(config)
    defer: finish(st)
    var staged: ShotLogSink = nil
    var table: ShotTableSink = nil
    st.stageSession(staged, table)
    let pinned = not staged.unique
    letGo(staged)
    table = nil
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0 and st.shotTableView != nil and
      st.shotTableView.view.rows.len == 6), "the table for this run only was not shown"
    doAssert pinned, "the state did not hold the staged file while its table job waited"
    doAssert staged.unique, "the state still holds the staged file after its table job"

  block session_left:
    # a project opened: the table for this run only goes with the session before
    var st = openState(config)
    defer: finish(st)
    var staged: ShotLogSink = nil
    var table: ShotTableSink = nil
    st.stageSession(staged, table)
    st.apply Command(kind: ckNewProject, projectPath: root / "Job")
    privateAccess(ShotTable)
    doAssert waitUntil((discard st.drainInbox(); st.shotTable.sink == nil)),
      "opening a project kept the table for this run only"
    let pinned = not table.unique
    letGo(table)
    staged = nil
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the table job of the session left did not end"
    doAssert pinned, "the state did not hold the table's sink while its job waited"
    doAssert table.unique, "the state still holds the table's sink after its job"

  block ask_staged_held:
    # a shot import's ask (`submit`): Clear shot log drops the staged file and the
    # ask's sink while the ask waits at its phase; the pins keep both
    var st = openState(config)
    defer: finish(st)
    st.apply Command(kind: ckNewProject, projectPath: root / "Ask")
    doAssert st.settle(st.inProject and st.recordsStatus.state == ssReady and
      st.jobs.active.len == 0), "the project did not open"
    privateAccess(typeof(st.shotWork[0]))
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.shotWork.len == 1, "the import was not submitted"
    let read = st.shotWork[0].job
    doAssert waitUntil(st.jobs.ended(read)), "the import did not end"
    armHook(hjShotAsk)
    doAssert waitUntil((discard st.drainInbox(); seen.load == 1)),
      "the ask did not reach its phase"
    privateAccess(ShotImport)
    privateAccess(typeof(st.shotImport.staged[0]))
    doAssert st.shotImport.staged.len == 1 and st.shotImport.staged[0].read.staged != nil,
      "the ask has no staged file"
    var first = st.shotImport.staged[0].read.staged
    var sink = st.shotImport.staged[0].sink
    doAssert sink != nil, "the ask has no sink"
    st.apply Command(kind: ckClearShotLog)
    doAssert st.shotImport.staged.len == 0, "Clear shot log kept the import"
    let pinned = not first.unique
    let sinkHeld = not sink.unique
    letGo(first)
    letGo(sink)
    gate.open()
    doAssert st.settle(st.jobs.active.len == 0), "the cleared ask did not end"
    doAssert pinned, "the state did not hold the staged file while its ask read it"
    doAssert sinkHeld, "the state did not hold the ask's sink while it ran"
    doAssert first.unique, "the state still holds the staged file after its ask"
    doAssert sink.unique, "the state still holds the ask's sink after it"

  block write_owner_dropped:
    # a file written (`outputWork`): the owner drops its sink while the job writes
    var st = openState(config)
    defer: finish(st)
    var f = openSeismic(Shots, keys = true)
    defer: f.close()
    let dest = root / "written.sgy"
    armHook(hjWrite)
    var sink = OutputSink()
    let wrote = outputWork(addr f, Shots, dest, OutputOptions(), FileEdits(), @[Shots],
      addr sink[])
    doAssert isUniqueRef(sink), "the write holds its sink"
    let job = st.jobs.submit(outputSpec(Shots, dest), wrote)
    st.holdRef(job, sink)
    doAssert waitUntil(seen.load == 1), "the write did not reach writing"
    doAssert st.jobs.cancel(job), "the running write was not asked to stop"
    var first = sink
    sink = OutputSink()
    let pinned = not first.unique
    letGo(first)
    gate.open()
    doAssert st.settle(st.jobs.ended(job)), "the write did not end"
    doAssert pinned, "the state did not hold the write's sink while it wrote"
    doAssert first.unique, "the state still holds the write's sink after it"

  block import_fills:
    var st = openState(config)
    defer: discard st.shutdown()
    st.apply Command(kind: ckImportShotLog, logPath: Sample)
    doAssert st.settle(st.jobs.active.len == 0 and st.shotTableView != nil and
      st.shotTableView.view.rows.len == 6), "the import did not fill the table"

  block record_check_holds_stations:
    privateAccess(SurveyState)
    for ending in CheckEnd:
      var pinned: ref SurveyGeometry = nil
      var pinnedRecorded: ref RecordedPositions = nil
      withFixtures fx:
        let sps = fx.surveySps()
        var st = initAppState(indexCache = fx.dir / "cache")
        defer:
          gate.open()
          setJobHook(nil)
          if ending != ceQuit: discard st.shutdown()
        if ending == ceLeave:
          st.rememberFilesIn(fx.dir / "config")
          st.apply Command(kind: ckNewProject, projectPath: fx.dir / "project")
          doAssert st.settle(st.inProject and st.jobs.active.len == 0)
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveyShotSegy("held.sgy"))
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        let before = st.joinReport.serial
        st.apply Command(kind: ckJoin, joinFile: st.sessions[0].id,
          joinFiles: @[JoinFile(path: sps.s, kind: jkSps), JoinFile(path: sps.r, kind: jkSps),
            JoinFile(path: sps.x, kind: jkSps)], joinOptions: JoinOptions(),
          joinUnits: JoinUnits(survey: suMetres))
        doAssert st.settle(st.joinReport.serial > before and st.joinUnderWay.job == NoJob and
          st.jobs.active.len == 0),
          "the join did not end"
        let stations = st.stationsOf(0)
        doAssert stations != nil, "the file has no stations"
        let (relations, _) = st.qcRelations(st.shownDomain)
        doAssert relations != nil, "the file has no relations"
        let layer = st.survey.layers.findTraces(st.sessions[0].id)
        doAssert layer >= 0, "the file has no Recorded layer"
        let recorded = st.survey.layers.layers[layer].recorded
        armHook(hjRecord)
        var s = st.settings
        s.map.filters = {mfPositionOff}
        st.apply Command(kind: ckSettings, settings: s)
        let job = st.recordQc.job
        doAssert job != NoJob and waitUntil(seen.load == 1), "the check did not start"
        doAssert (job, stations) in st.survey.qcHeld,
          "the record check does not hold the stations it reads"
        doAssert st.survey.batchSurvey.pins.anyIt(it.job == job and it.pin == RootRef(recorded)),
          "the record check does not hold the Recorded positions it reads"
        s.map.filters.incl mfUndecodable
        st.apply Command(kind: ckSettings, settings: s)
        let next = st.recordQc.job
        doAssert next != NoJob and next != job and job in st.recordQc.replaced
        doAssert (job, relations) in st.survey.qcHeld
        doAssert (next, stations) in st.survey.qcHeld
        if ending == ceQuit:
          pinned = stations
          pinnedRecorded = recorded
          doAssert not st.shutdown(wait = initDuration(milliseconds = 50))
          doAssert st.jobs.workingOn(job)
          gate.open()
          doAssert waitUntil(not st.jobs.workingOn(job))
        else:
          armHook(hjRecord) # Keep both workers out while only the first is abandoned.
          doAssert st.jobs.tend(getMonoTime() + CancelGrace)
          doAssert waitUntil(seen.load == 1)
          discard st.drainInbox()
          doAssert st.jobs.workingOn(job) and job notin st.recordQc.replaced
          doAssert (job, stations) notin st.survey.qcHeld
          doAssert (next, stations) in st.survey.qcHeld
          doAssert not st.survey.leftChecks.anyIt(it.job == next), "the new check was abandoned"
          if ending == ceLeave:
            st.apply Command(kind: ckCloseProject)
            doAssert not st.inProject
          else:
            st.apply Command(kind: ckClose, file: st.sessions[0].id)
          discard st.drainInbox()
          doAssert st.sessions.len == 0 and st.jobs.workingOn(job)
          for geometry in [stations, relations]:
            doAssert st.survey.leftChecks.anyIt(it.job == job and it.relations == geometry),
              "the abandoned check lost its survey input"
          doAssert st.survey.batchSurvey.pinsLeft.anyIt(it.job == job and it.pin == RootRef(
              recorded)),
            "the abandoned check lost its Recorded positions"
          gate.open()
          doAssert st.settle(not st.jobs.workingOn(job) and not st.jobs.workingOn(next))
          doAssert not st.survey.leftChecks.anyIt(it.job == job)
          doAssert st.survey.qcHeld.len == 0
          doAssert not st.survey.batchSurvey.pinsLeft.anyIt(it.job == job), "the positions stay held"
      if ending == ceQuit:
        doAssert not isUniqueRef(pinned), "quit released the running check's stations"
        doAssert not isUniqueRef(pinnedRecorded), "quit released the running check's Recorded positions"

when isMainModule:
  main()
