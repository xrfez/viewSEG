## The retained X identity of the last survey submitted to the records store, and that
## survey's relation records: the old plans a later fill compares its own with.

import parseSEG

type SurveyCount* = object
  written: string
  geometry: ref SurveyGeometry

proc forget*(c: var SurveyCount) =
  ## The survey has been cleared, its project has been left, or the records database
  ## was replaced by an Import.
  reset(c)

proc noteWritten*(c: var SurveyCount; identity: string; geometry: ref SurveyGeometry) =
  ## The receiver counts just submitted belong to these X files, and to the relation
  ## records of `geometry` (shared, not changed).
  c.written = identity
  c.geometry = geometry

func writtenGeometry*(c: SurveyCount): ref SurveyGeometry {.inline.} =
  ## The relation records last submitted; nil when none this session.
  c.geometry

func sameWritten*(c: SurveyCount; identity: string): bool {.inline.} =
  ## Whether the X files match the last survey submitted to the store.
  identity.len > 0 and c.written == identity
