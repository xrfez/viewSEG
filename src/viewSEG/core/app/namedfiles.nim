## Checks the files named in each browse independently of the replaceable Files listing.

import std/tables
from ../command import SurveyRefusal
from ../filejobs import sniff
from ../filekinds import isSurvey
import ../[inbox, jobs]

type NamedFiles* = object
  ## Outstanding probes and the survey admission decision at each request.
  pending: Table[JobId, SurveyRefusal]

proc probeWork(paths: seq[string]; toWindow: bool; to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    var files: seq[string] = @[]
    for path in paths:
      ctx.checkCancelled()
      # sniff skips folders and other non-regular paths. The scan reports unreadable files.
      if sniff(path).isSurvey: files.add path
    if not ctx.commit(): raise newException(JobCancelledError, "cancelled")
    if files.len > 0:
      to.post Msg(kind: mkNamedSurvey, job: ctx.id, namedPaths: files, toWindow: toWindow)

proc probe*(named: var NamedFiles; jobs: Jobs; to: Poster; paths: seq[string];
    toWindow: bool; refusal: SurveyRefusal) =
  ## Posts the survey files among the canonical paths in request order, with their destination.
  # Declares no file, as the scan: closing or reopening one must neither cancel it nor wait for it.
  let job = jobs.submit(JobSpec(title: "Check for survey files", lane: jlInteractive, auto: true),
    probeWork(paths, toWindow, to))
  named.pending[job] = refusal

proc take*(named: var NamedFiles; job: JobId; refusal: var SurveyRefusal): bool {.inline.} =
  ## Takes the original refusal for a probe whose result still belongs to this project.
  named.pending.pop(job, refusal)

proc finish*(named: var NamedFiles; job: JobId) {.inline.} =
  ## Releases a request that ended without posting survey files.
  named.pending.del(job)

proc cancel*(named: var NamedFiles; jobs: Jobs) =
  ## Cancels every outstanding probe and discards replies already in the inbox.
  for job in named.pending.keys:
    discard jobs.cancel(job)
  named.pending.clear()
