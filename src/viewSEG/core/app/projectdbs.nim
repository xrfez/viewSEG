## The data of the Project databases window (Project > Database > Project databases...): this
## computer's project databases (`records/projectdbfiles`), read on a job, and the deletion of
## one the user confirmed, on a job too, so nothing of either runs on the UI thread. Session
## only, not saved: each opening of the window reads again. Built as `core/app/comparestate`
## is: its procs take the window's state and the jobs, the poster and the log they need, never
## the program's state.
##
## A deletion is refused for the open project's database, while a project is opening (its
## database may be the one), while the list is being read (the listing has databases open
## read-only) and while another deletion runs; the store's own check refuses any database the
## program has open. Its outcome is said in Messages, and the window reads the list again.
## The state read shares the window's list. An agent cannot delete one: nothing is deleted
## without the user's click and the question.

import std/[os, strutils, times]
import ../[inbox, jobs, log]
import ../records/[projectdbfiles, travelnames]

type
  ProjectDbs* = object
    ## What the window shows and the jobs that read or delete.
    list: ProjectDbList ## the last listing's answer
    listed: bool        ## a listing has come
    listing: JobId = NoJob
    removing: JobId = NoJob
    removingKey: string ## the database the deletion under way removes
    removals: int       ## the deletions ended
    revision: int

const LogSource = "project databases"

func shownName*(d: ProjectDb): string =
  ## The project's name as displayed, or the database key if no name is known.
  if d.name.len > 0: d.name else: d.key

proc openedText*(ns: int64): string =
  ## The displayed last-opened time (Unix nanoseconds) as a local date and time.
  ## An unknown time is empty.
  if ns <= 0: return
  try:
    result = (ns div 1_000_000_000).fromUnix.local.format("yyyy-MM-dd HH:mm")
  except CatchableError:
    result = $ns

func dbs*(p: ProjectDbs): lent seq[ProjectDb] {.inline.} =
  ## The databases of the last listing, by key.
  p.list.dbs

func listWhy*(p: ProjectDbs): string {.inline.} =
  ## Why the last listing could not read the folder; "" when it could.
  p.list.why

func listed*(p: ProjectDbs): bool {.inline.} =
  ## Whether a listing has come.
  p.listed

func listing*(p: ProjectDbs): bool {.inline.} =
  ## Whether a listing is under way.
  p.listing != NoJob

const NotReadText* = "Not read yet: the Project databases window has not listed them."
  ## What the state read says while no listing has been asked for or has come.

func listStatus*(p: ProjectDbs): string =
  ## The window's words on the list: why it could not be read, that it is being read, or that
  ## no database exists. A read error of an earlier listing takes precedence while a new one
  ## runs. "" when the list has rows or none was asked for yet; a list refreshed while it has
  ## rows keeps them and says "Reading..." until the new one comes.
  if p.listWhy.len > 0: "The list could not be read: " & p.listWhy
  elif p.listing != NoJob: "Reading..."
  elif p.listed and p.dbs.len == 0: "No project database on this computer."
  else: ""

func readStatus*(p: ProjectDbs): string =
  ## `listStatus` for the state read: while no listing was asked for or has come, it says so
  ## (`NotReadText`) instead of being empty.
  if p.listed or p.listing != NoJob or p.listWhy.len > 0: p.listStatus else: NotReadText

func removing*(p: ProjectDbs): bool {.inline.} =
  ## Whether a deletion is under way.
  p.removing != NoJob

func removals*(p: ProjectDbs): int {.inline.} =
  ## How many deletions ended this session: the window reads the list again when it changes.
  p.removals

func dbsRevision*(p: ProjectDbs): int {.inline.} =
  ## A number that changes whenever anything the window shows changes.
  p.revision

func openKeyOf*(recordsPath: string): string =
  ## The key of the open project's database, from the path of the records database open now;
  ## "" when that is not a project's.
  let dir = recordsPath.parentDir
  if dir.parentDir.lastPathPart == ProjectsFolder and isProjectKey(dir.lastPathPart):
    result = dir.lastPathPart

proc listWork(config: string; open: OpenProject; recent: seq[string];
    to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkProjectDbs`: the list, read again.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading the project databases"
    let list = listProjectDbs(config, open, recent)
    to.post Msg(job: ctx.id, kind: mkProjectDbs, projectDbs: ProjectDbsMail(list: list))

proc list*(p: var ProjectDbs; jobs: var Jobs; to: Poster; config, recordsPath, name,
    folder: string; recent: seq[string]) =
  ## Reads this computer's project databases under the configuration folder `config` again,
  ## on a job; the database at `recordsPath` (the one open now) is the open project's, named
  ## `name` with the folder `folder`; `recent` are the recent project folders, which name a
  ## database that records no name. A listing asked for while one is under way takes its
  ## place: the earlier one's answer is dropped.
  let open = OpenProject(key: openKeyOf(recordsPath), name: name, folder: folder)
  p.listing = jobs.submit(JobSpec(title: "List this computer's project databases",
    lane: jlInteractive, cancellable: false), listWork(config, open, recent, to))
  inc p.revision

func find(p: ProjectDbs; key: string): int =
  result = -1
  for i, d in p.list.dbs:
    if d.key == key: return i

func whyNotRemove*(p: ProjectDbs; key: string): string =
  ## Why the window cannot delete the listed database `key` now; "" when it can.
  let i = p.find(key)
  if p.removing != NoJob: "a project database is being deleted"
  elif p.listing != NoJob: "the list is being read"
  elif i < 0: "it is not in the list: refresh it"
  elif p.list.dbs[i].place == dpThis: "it is the open project's database"
  else: ""

proc removeWork(config, key: string; to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkProjectDbs`: what the removal did.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "deleting"
    let removed = removeProjectDb(config, key)
    to.post Msg(job: ctx.id, kind: mkProjectDbs,
      projectDbs: ProjectDbsMail(removal: true, removed: removed))

proc remove*(p: var ProjectDbs; jobs: var Jobs; to: Poster; log: var MessageLog;
    config, key, recordsPath: string; opening: bool) =
  ## Deletes the listed project database `key` under `config`, with every side file and its
  ## folder, on a job, once the user has confirmed it. Refused (said in the log) for the
  ## database open now (`recordsPath`), while a project is `opening`, and for what
  ## `whyNotRemove` names.
  var why = p.whyNotRemove(key)
  if why.len == 0 and key == openKeyOf(recordsPath): why = "it is the open project's database"
  if why.len == 0 and opening: why = "a project is opening"
  if why.len > 0:
    log.add(sevWarning, LogSource, "The project database was not deleted: " & why & ".")
    return
  p.removing = jobs.submit(JobSpec(title: "Delete a project database", lane: jlInteractive,
    cancellable: false, userWrite: true), removeWork(config, key, to))
  p.removingKey = key
  inc p.revision

func named(p: ProjectDbs; key: string): string =
  ## The words that name the database `key` in Messages.
  let i = p.find(key)
  if i >= 0 and p.list.dbs[i].name.len > 0: "of " & p.list.dbs[i].name & " (" & key & ")"
  else: key

proc say(log: var MessageLog; r: DbRemoval; name: string) =
  if r.why.len > 0:
    log.add(sevWarning, LogSource, "The project database " & name & " was not deleted: " &
      r.why & ". Nothing was removed.")
  elif r.left.len > 0:
    log.add(sevWarning, LogSource, "The project database " & name & " was deleted, but " &
      $r.left.len & (if r.left.len == 1: " file is" else: " files are") & " left: " &
      r.left.join("; ") & ". What is left is still listed.")
  else:
    log.add(sevInfo, LogSource, "Deleted the project database " & name & ": " &
      $r.removed.len & (if r.removed.len == 1: " file." else: " files."))

proc take*(p: var ProjectDbs; log: var MessageLog; m: sink Msg) =
  ## A job's answer: a listing replaces the list; a deletion's outcome is said. One that is
  ## no longer waited for is dropped.
  if m.projectDbs.removal:
    if m.job == NoJob or m.job != p.removing: return
    p.removing = NoJob
    inc p.removals
    log.say(m.projectDbs.removed, p.named(p.removingKey))
  else:
    if m.job == NoJob or m.job != p.listing: return
    p.listing = NoJob
    p.list = move m.projectDbs.list
    p.listed = true
  inc p.revision
