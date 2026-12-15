## Decode one piece of survey text. The caller owns the file, chunk boundaries and
## placement. The parser's records and diagnostics stay together until consumed.

import parseSEG
import app/surveyrequest
import filekinds, jobs

type
  SurveyRead* = object   ## Records and diagnostics in their original format.
    case kind*: FileKind ## The format supplied by the file spec.
    of SpsKinds:
      sps*: SpsFile      ## One SPS chunk, header prefix or complete file.
    of fkP1:
      p1*: P1File        ## All logical files in the P1 text.
    else: discard

proc readSurvey*(spec: SurveyFileSpec; text: string): SurveyRead =
  ## Parse text as the kind the caller names: told from the file's bytes for a map load
  ## or a join, the kind its import told for a project's copy (checked against the
  ## copy's first bytes by `writeStore`), SPS for H records and a header. A kind that
  ## is not a survey's is a programming error. Invalid SPS ranges raise ValueError. Record problems stay in
  ## the file's log.
  let kind = spec.kind
  case kind
  of SpsKinds:
    result = SurveyRead(kind: kind, sps: parseSps(text, spec.path, spec.options))
  of fkP1:
    let opts = P1Options(layout: spec.options.layout, forceLayout: spec.options.forceLayout)
    result = SurveyRead(kind: fkP1, p1: parseP1(text, spec.path, opts))
  else:
    raiseAssert "a survey read of " & spec.path & " as " & $kind

proc readHeaderRecords*(text: string): SpsFile =
  ## The SPS H records a caller picked out of a file's head, decoded as the
  ## specification writes them. No file's column choices apply to H records.
  initSurveyFileSpec().readSurvey(text).sps

proc surveyProgress*(ctx: JobContext; done, total: int64) =
  ## Report bytes at a chunk boundary. Cancel here, on the job thread, even if
  ## the file grew past its initial size.
  if not ctx.progress(done, max(total, done)):
    raise newException(JobCancelledError, "cancelled")
