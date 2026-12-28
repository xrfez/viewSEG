## Tracks the outcome of Create for the New project window.

import std/options
from ../jobs import JobId, NoJob, `==`

type NewProjectAttempt* = object
  ## The latest window submission, its job and its answer.
  attempt: int
  job: JobId = NoJob
  answer: Option[string]

proc begin*(a: var NewProjectAttempt; attempt: int) =
  ## Clears the previous answer when Create submits a new draft.
  if attempt > a.attempt: a = NewProjectAttempt(attempt: attempt)

func outcome*(a: NewProjectAttempt; attempt: int): Option[string] =
  ## Some empty text means success, some non-empty text means refusal.
  ## None means this attempt has no answer.
  result = none(string)
  if attempt == a.attempt: result = a.answer

proc follow*(a: var NewProjectAttempt; attempt: int; job: JobId) =
  ## Associates a submitted job with its window request.
  if attempt != 0 and attempt == a.attempt: a.job = job

proc finish*(a: var NewProjectAttempt; attempt: int; reason: string) =
  ## Answers a request refused before it had a job.
  if attempt != 0 and attempt == a.attempt: a.answer = some(reason)

proc finish*(a: var NewProjectAttempt; job: JobId; reason: string) =
  ## Answers the window request associated with this completed job.
  if job == a.job:
    a.job = NoJob
    a.answer = some(reason)

proc answerLeave*(a: var NewProjectAttempt; resuming: int) =
  ## Releases a draft whose confirmation to leave the current project was dismissed.
  if a.attempt != 0 and a.job == NoJob and a.answer.isNone and resuming != a.attempt:
    a.answer = some("Project creation was cancelled.")
