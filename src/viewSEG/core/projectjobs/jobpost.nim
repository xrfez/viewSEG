## What a project's jobs share when they post news or name a path: posting
## `mkProject`, writing a file whole, and resolving a path's links.
## `core/projectjobs` calls these and passes none of them on.

import ../filesystem
import ../inbox
import ../jobs
import ../project

proc post*(to: Poster; job: JobId; news: sink ProjectNews) =
  ## Posts `news` for `job` (`mkProject`).
  to.post Msg(job: job, kind: mkProject, news: news)

proc writeWhole*(path, text: string) =
  ## `text` written to `path` atomically (`fs.writeTextAtomic`).
  fs.writeTextAtomic(path, text)

proc realPath*(path: string): string =
  ## `path` with its links resolved when it exists, as given when it does
  ## not or when the links cannot be resolved (best effort): a job compares
  ## a project's folder with its data folders by these (a link to a data
  ## folder is that folder). Worker-only: it reads the disk.
  result = path
  if fs.dirExists(path) or fs.fileExists(path):
    try: result = fs.expandFilename(path)
    except OSError: discard

proc postResult*(to: Poster; ctx: JobContext; news: sink ProjectNews; failure: string) =
  ## Posts `news` for `ctx` and, when `failure` is not empty, raises it as already reported.
  discard ctx.progress(1, 1)
  to.post(ctx.id, news)
  if failure.len > 0:
    raise newException(ReportedJobError, failure)
