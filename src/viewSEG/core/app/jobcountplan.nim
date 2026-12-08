## Turns a counted selection into the plan of one commit (`JobCountPlan`): per file,
## in selection order, a `JobFileCommit` built from that file's rows split by owner
## (`jobcountrows.finishJobFileRows`). Each owner row, each of its calls as a
## destination row naming that owner, and each owner's fold per bin go to the store as
## the file's build counted them; an invalid shot's calls carry no bin. Every owner
## names all the files of the selection that hold it (`JobOwnerAdd`, D475), so the
## store decides once per owner from the whole add. The plan keeps what the counts were
## made from; a capture whose inputs differ now is marked `changed`, and the commit
## refuses it.

import std/tables
from ../records/jobcountrows import JobFileRows, JobOwner
import ../records/[jobcountswitches, jobcountwrite, queries]
import jobcountcommit

type
  CountedFile* = object
    ## One file of a counted selection. `readable` false: the file gave no rows, and
    ## the commit records it and does not ask it.
    path*: string
    content*: ContentId
    readable*: bool
    rows*: JobFileRows

  CountedSelection* = object
    ## What a selection was counted as, and from what. `inputs` names every input the
    ## counts depend on (the files, the shot table, the survey, the kind); `generation`
    ## and `shotRevision` are the job tables' when they were read; `grid` is the
    ## `job_grid` row the bins are in (0: no fold is stored).
    kind*: JobGatherKind
    inputs*: string
    generation*, shotRevision*: int64
    grid*: int64
    gridSpec*: JobGridSpec ## stored with the first file when no grid is stored yet
    files*: seq[CountedFile]

func kindName(kind: JobGatherKind): string =
  if kind == jgkShot: "shot" else: "receiver"

func kindOf*(rows: JobFileRows): JobGatherKind {.inline.} =
  ## The gathers `rows` were counted as.
  if rows.shotGathers: jgkShot else: jgkReceiver

func ownerKey(rows: JobFileRows; o: JobOwner): (int64, float64, float64) =
  if rows.shotGathers: (o.shot, 0.0, 0.0) else: (0'i64, o.receiver.line, o.receiver.point)

func ownerRow(rows: JobFileRows; o: JobOwner): JobKeyedRow =
  if rows.shotGathers: JobKeyedRow(shot: o.shot, counts: o.counts)
  else: JobKeyedRow(line: o.receiver.line, point: o.receiver.point, counts: o.counts)

proc fileCommit(f: CountedFile; c: CountedSelection; token: int64; ordinal: int;
    switches: JobSwitches; holders: Table[(int64, float64, float64), seq[ContentId]]):
    JobFileCommit =
  ## File `f` as the store's commit of one selection step.
  result = JobFileCommit(token: token, shotRevision: c.shotRevision, generation: c.generation,
    ordinal: ordinal, files: c.files.len, kind: f.rows.kindOf, switches: switches,
    content: f.content, grid: c.grid, gridSpec: c.gridSpec)
  for o in f.rows.owners:
    let key = f.rows.ownerKey(o)
    result.owners.add f.rows.ownerRow(o)
    result.adding.add JobOwnerAdd(shot: key[0], line: key[1], point: key[2],
      files: holders.getOrDefault(key))
  for call in f.rows.calls:
    if call.owner >= 0:
      result.destinations.add(if f.rows.shotGathers:
          JobKeyedRow(line: call.receiver.line, point: call.receiver.point,
            counts: call.counts, bin: call.bin, owner: call.owner)
        else:
          JobKeyedRow(shot: call.shot, counts: call.counts, bin: call.bin, owner: call.owner))
  for b in f.rows.bins:
    result.bins.add JobBinDelta(bin: b.bin, fold: b.fold, owner: b.owner)

proc capturePlan*(c: CountedSelection; inputsNow: string; token: int64;
    switches: JobSwitches; heldKind = ""): JobCountPlan =
  ## The plan of committing `c` with `switches` as selection `token`. `inputsNow` names
  ## the inputs as they are now: different from `c.inputs`, the plan is `changed`.
  ## `heldKind` is the kind the project already counts ("" for none); the plan is of that
  ## kind, so files counted as the other kind are refused (`refuse`).
  result = JobCountPlan(kind: (if heldKind.len > 0: heldKind else: kindName(c.kind)),
    changed: c.inputs != inputsNow, generation: c.generation, shotRevision: c.shotRevision)
  var holders = initTable[(int64, float64, float64), seq[ContentId]]()
  for f in c.files:
    if f.readable:
      for o in f.rows.owners:
        holders.mgetOrPut(f.rows.ownerKey(o), @[]).add f.content
  for i, f in c.files:
    var commit = fileCommit(f, c, token, i, switches, holders)
    if not f.readable: commit.kind = c.kind
    result.members.add JobCountMember(path: f.path, readable: f.readable, commit: commit)
