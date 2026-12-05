## The grid folder request owned by a coordinate-system chooser.

import std/options
import ../[crsjobs, gridfolders, inbox, jobs]

type GridFolderState* = object
  ## Tracks a request and owns its results. Each request has its own inbox.
  inbox: Inbox
  job: Option[JobId]
  creating: bool
  counts: seq[GridFileCount]
  problem: string

func counting*(s: GridFolderState): bool {.inline.} =
  ## Whether the folder counts are still pending.
  s.job.isSome

func creating*(s: GridFolderState): bool {.inline.} =
  ## Whether the project's folder is still being created.
  s.creating

func counts*(s: GridFolderState): lent seq[GridFileCount] {.inline.} =
  ## Counts for the folders in request order, once available.
  s.counts

func problem*(s: GridFolderState): lent string {.inline.} =
  ## Why creation or the job itself failed, or empty.
  s.problem

proc resetGrids*(s: var GridFolderState; jobs: Jobs) =
  ## Cancels the current request and drops its results.
  discard jobs.cancel(s.job.get(NoJob))
  s = GridFolderState()

proc requestGrids*(s: var GridFolderState; jobs: Jobs; folders: seq[string]; create = "") =
  ## Requests fresh counts, optionally creating `create` before counting.
  ## Replaces the last request and drops any late results from it.
  s.resetGrids(jobs)
  s = GridFolderState(inbox: initInbox(), creating: create.len > 0)
  s.job = some(jobs.submit(JobSpec(title: (if s.creating: "Make the project grids folder"
    else: "Count the grid files"), lane: jlPeeks, reads: folders, auto: true,
    showWaitingRemove: not s.creating),
    gridFoldersWork(folders, create, s.inbox.poster)))

proc pollGrids*(s: var GridFolderState; jobs: Jobs): tuple[opened, refusal: string] =
  ## Takes available results without waiting. Returns the requested folder's path
  ## or the reason creation was refused, once when the creation reply arrives.
  if not s.counting: return
  # Read the job state first. If it has already ended, all its results are in the inbox.
  let info = jobs.info(s.job.get).get(JobInfo(state: jsCancelled))
  var messages: seq[Msg]
  s.inbox.drainInto(messages)
  for m in messages.mitems:
    case m.kind
    of mkGridCreated:
      s.creating = false
      s.problem = move m.gridFolderProblem
      if s.problem.len == 0:
        result.opened = move m.gridFolderPath
      else:
        result.refusal = s.problem
    of mkGridCounts:
      s.counts = move m.gridCounts
      s.job.reset()
      return
    else: discard
  if info.state in {jsCancelled, jsFailed}:
    s.job.reset()
    s.creating = false
    s.problem = if info.state == jsFailed: info.error
      else: "The grid folder job was stopped."
