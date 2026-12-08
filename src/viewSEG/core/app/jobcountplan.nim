## Turns one file's counted rows into the store's commit of that file
## (`commitOf`): each owner row, each of its calls as a destination row naming
## that owner, and each owner's fold per bin, as the file's build counted them.
## An invalid shot's calls carry no bin. Every owner names all the files of the
## add that hold it (`JobOwnerAdd`, D475), so the store decides once per owner
## from the whole add. The holders are the owner keys gathered before any file
## is asked.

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

func kindOf*(rows: JobFileRows): JobGatherKind {.inline.} =
  ## The gathers `rows` were counted as.
  if rows.shotGathers: jgkShot else: jgkReceiver

func ownerKey*(rows: JobFileRows; o: JobOwner): (int64, float64, float64) =
  ## The key `holders` and `JobOwnerAdd` share: a shot by its time, a receiver by
  ## its station.
  if rows.shotGathers: (o.shot, 0.0, 0.0) else: (0'i64, o.receiver.line, o.receiver.point)

func ownerRow(rows: JobFileRows; o: JobOwner): JobKeyedRow =
  if rows.shotGathers: JobKeyedRow(shot: o.shot, counts: o.counts)
  else: JobKeyedRow(line: o.receiver.line, point: o.receiver.point, counts: o.counts)

func ownerKey*(kind: JobGatherKind; row: JobKeyedRow): (int64, float64, float64) =
  ## The key of an owner row of a commit of `kind`, as `ownerKey` of its file's rows.
  if kind == jgkShot: (row.shot, 0.0, 0.0) else: (0'i64, row.line, row.point)

proc partsOf*(rows: JobFileRows): JobFileCommit =
  ## The owner, destination and fold rows of `rows` as a commit holds them, and its
  ## kind. Nothing else is filled: `commitOf` and `withHolders` complete it.
  result = JobFileCommit(kind: rows.kindOf)
  for o in rows.owners:
    result.owners.add rows.ownerRow(o)
  for call in rows.calls:
    if call.owner >= 0:
      result.destinations.add(if rows.shotGathers:
          JobKeyedRow(line: call.receiver.line, point: call.receiver.point,
            counts: call.counts, bin: call.bin, owner: call.owner)
        else:
          JobKeyedRow(shot: call.shot, counts: call.counts, bin: call.bin, owner: call.owner))
  for b in rows.bins:
    result.bins.add JobBinDelta(bin: b.bin, fold: b.fold, owner: b.owner)

proc withHolders*(file: var JobFileCommit;
    holders: Table[(int64, float64, float64), seq[ContentId]]) =
  ## Names, for each owner row of `file`, every file of the add that holds it.
  file.adding.setLen 0
  for row in file.owners:
    let key = ownerKey(file.kind, row)
    file.adding.add JobOwnerAdd(shot: key[0], line: key[1], point: key[2],
      files: holders.getOrDefault(key))

proc commitOf*(rows: JobFileRows; content: ContentId; token: int64; ordinal, files: int;
    generation, shotRevision, grid: int64; spec: JobGridSpec; switches: JobSwitches;
    holders: Table[(int64, float64, float64), seq[ContentId]]): JobFileCommit =
  ## `rows` as the store's commit of one selection step. `files` is how many files
  ## the add will ask; `ordinal` counts from 0 over those files only. `holders`
  ## names every file of the add that holds each owner.
  result = rows.partsOf
  result.token = token
  result.shotRevision = shotRevision
  result.generation = generation
  result.ordinal = ordinal
  result.files = files
  result.switches = switches
  result.content = content
  result.grid = grid
  result.gridSpec = spec
  result.withHolders(holders)

proc stepsOf*(c: CountedSelection; token: int64; switches: JobSwitches): seq[AddStep] =
  ## One step per file of `c`, in selection order. Only a readable file is
  ## numbered, from 0 over the readable files. The holders are every readable
  ## file's owner keys, so each commit names the whole add.
  var holders = initTable[(int64, float64, float64), seq[ContentId]]()
  var asked = 0
  for f in c.files:
    if f.readable:
      inc asked
      for o in f.rows.owners:
        holders.mgetOrPut(f.rows.ownerKey(o), @[]).add f.content
  var ordinal = 0
  for f in c.files:
    if not f.readable:
      result.add AddStep(path: f.path, readable: false)
      continue
    result.add AddStep(path: f.path, readable: true,
      commit: commitOf(f.rows, f.content, token, ordinal, asked, c.generation,
        c.shotRevision, c.grid, c.gridSpec, switches, holders))
    inc ordinal
