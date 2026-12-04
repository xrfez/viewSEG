## The retained X identity of the last survey submitted to the records store.

type SurveyCount* = object
  written: string

proc forget*(c: var SurveyCount) =
  ## The survey has been cleared or its project has been left.
  reset(c)

proc noteWritten*(c: var SurveyCount; identity: string) =
  ## The receiver counts just submitted belong to these X files.
  c.written = identity

func sameWritten*(c: SurveyCount; identity: string): bool {.inline.} =
  ## Whether the X files match the last survey submitted to the store.
  identity.len > 0 and c.written == identity
