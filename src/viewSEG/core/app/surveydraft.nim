## Temporary SPS readings for the rows in Import survey. Absence lets the
## project supply its saved reading, even after an explicit reset was forgotten.
import std/[options, tables]
from surveyrequest import SpsChoices

type SurveyDraft* = object ## Edits indexed by the original file's absolute path.
  entries: Table[string, Option[SpsChoices]]

func choices*(draft: SurveyDraft; path: string): Option[SpsChoices] {.inline.} =
  ## The explicit edit, including an explicit return to the specification.
  draft.entries.getOrDefault(path)

func changed*(draft: SurveyDraft; path: string; start: SpsChoices): bool {.inline.} =
  ## Whether the current reading differs from the project's or a new file's start.
  draft.choices(path).get(start) != start

proc edit*(draft: var SurveyDraft; path: string; choices: Option[SpsChoices]) =
  ## Replace a file's entire reading, or forget it when the row leaves.
  if choices.isSome:
    draft.entries[path] = choices
  else:
    draft.entries.del(path)

proc backToSpecification*(draft: var SurveyDraft; path: string) {.inline.} =
  ## Override even a kept reading with the specification.
  draft.edit(path, some(SpsChoices()))

proc forget*(draft: var SurveyDraft) {.inline.} =
  ## Discard all edits when clearing the survey or changing projects.
  draft.entries.clear()
