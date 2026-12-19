## The question a project opened with no records database of its own asks when this computer
## holds the database of the same project id whose recorded folder is gone: the folder was
## renamed or moved on this computer (`findGoneDb`, noted by the open's job). Built as
## `core/app/comparestate` is: its procs take the question's state and the jobs, the poster
## and the log they need, never the program's state.
##
## While the question is open, and while the take its yes starts runs, the project's records
## database waits: none is open (`waits`). Yes renames the database's folder to this folder's
## key on a job (`moveProjectDb`, through `fs`), and the project's database opens then, its
## survey and records with it. No opens the project's own database (a new empty one, unless
## one arrived meanwhile); the one kept stays where it was and is offered again at a later
## open while only the empty working database and its WAL and SHM are there, and an earlier
## move's folder beside it (`.before-take`) holds no more. An archive or any other entry in
## either blocks the offer, as does an entry of the kept database's folder that is not a
## plain file. Of several databases of the project whose
## folders are gone and that can be taken, the one opened last is offered: one the take would
## refuse is neither offered nor counted.
## Leaving the project drops the question. An agent sees it and cannot answer it: taking a
## database is the user's click only, as deleting one is (`core/app/projectdbs`).

import std/os
import ../[inbox, jobs, log]
import ../records/[projectdbfiles, travelnames]

type
  DbFind* = object
    ## The question, and the take its yes started.
    dir: string    ## the project folder asked for; "" when nothing is asked or taken
    found: FoundDb ## what the open's job found for it
    taking: JobId = NoJob
    revision: int

const LogSource = "project databases"

func asking*(f: DbFind): bool {.inline.} =
  ## Whether the question waits for the user's answer.
  f.dir.len > 0 and f.taking == NoJob

func taking*(f: DbFind): bool {.inline.} =
  ## Whether the take of the offered database runs.
  f.taking != NoJob

func waits*(f: DbFind; dir: string): bool {.inline.} =
  ## Whether the records database of the project folder `dir` waits for the question or the
  ## take: none is opened for it until then.
  f.dir.len > 0 and f.dir == dir

func revision*(f: DbFind): int {.inline.} =
  ## Changes with every question asked, answered or ended.
  f.revision

func question*(f: DbFind): string =
  ## The question's words; "" when nothing is asked.
  if not f.asking: return
  result = "This project's database was kept for " & f.found.offered.folder &
    ", which is gone. Use it here?"
  if f.found.gone > 1:
    result.add "\n\nThis computer holds " & $f.found.gone & " databases of this project " &
      "whose folders are gone and that can be used here: this is the one of them opened last."

proc offer*(f: var DbFind; dir: string; found: sink FoundDb; config, recordsPath: string) =
  ## Asks the question for the project folder `dir` just opened when its job `found` a
  ## database to offer; not for the database open now (`recordsPath`): it cannot be renamed
  ## while it is open. Anything asked before is dropped.
  f.dir = ""
  if found.offered.key.len > 0 and
      localDir(config, found.offered.key) / WorkingName != recordsPath:
    (f.dir, f.found) = (dir, found)
  inc f.revision

proc drop*(f: var DbFind) =
  ## Forgets the question, at a leave: a take under way ends on its own, and its outcome is
  ## not waited for.
  if f.dir.len > 0: inc f.revision
  f.dir = ""
  f.taking = NoJob

proc takeWork(config: string; found: FoundDb; to: Poster): JobWork {.jobMaker.} =
  ## Posts `mkDbTaken`: what the take did.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "renaming its folder"
    let moved = moveProjectDb(config, found.offered, found.into)
    to.post Msg(job: ctx.id, kind: mkDbTaken, dbTaken: moved)

proc answer*(f: var DbFind; yes: bool; jobs: var Jobs; to: Poster; log: var MessageLog;
    config: string): bool =
  ## The user's answer to the question: yes starts the take, no ends the question. True when
  ## the project's records database opens now (no). Nothing is done while nothing is asked.
  if not f.asking: return false
  inc f.revision
  if yes:
    let paths = @[localDir(config, f.found.offered.key) / WorkingName,
      localDir(config, f.found.into) / WorkingName]
    f.taking = jobs.submit(JobSpec(title: "Take the project's records database",
      lane: jlInteractive, cancellable: false, userWrite: true, exclusive: paths),
      takeWork(config, f.found, to))
    result = false
  else:
    log.add(sevInfo, LogSource, "This project uses its own records database. The one kept " &
      "for " & f.found.offered.folder & " stays where it is on this computer and may be " &
      "offered again at the next open.")
    f.dir = ""
    result = true

proc take*(f: var DbFind; log: var MessageLog; m: sink Msg): bool =
  ## The take's outcome, said in Messages. True when the project's records database opens
  ## now. After a refusal, the usual project database open determines which store is used.
  ## An outcome that is no longer waited for is dropped.
  if m.job == NoJob or m.job != f.taking: return false
  let folder = f.found.offered.folder
  if m.dbTaken.why.len > 0:
    log.add(sevWarning, LogSource, "The records database kept for " & folder & " could not " &
      "be taken: " & m.dbTaken.why & ".")
  else:
    log.add(sevInfo, LogSource, "This project uses the records database kept for " & folder &
      ": its folder was renamed to " & m.dbTaken.into & ".")
  f.dir = ""
  f.taking = NoJob
  inc f.revision
  result = true
