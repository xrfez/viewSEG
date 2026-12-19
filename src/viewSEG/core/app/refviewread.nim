## Identifies the read a reference View is expecting.

from ../jobs import JobId, NoJob, `==`

type RefViewRead* = object ## The job submitted for one reference View.
  job: JobId = NoJob

func initRefViewRead*(job: JobId): RefViewRead =
  ## Tracks the reply from `job` for the View that requested it.
  result = RefViewRead(job: job)

func answers*(read: RefViewRead; job: JobId): bool {.inline.} =
  ## Whether the reply from `job` is for this read.
  read.job == job
