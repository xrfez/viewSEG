## The request of an SPS file's preview for the Import survey window: which choices it
## starts with (the held original's import choices) and the peeks job that
## reads the head again. The preview's data and its reading are in `core/app/surveypreview`.

import std/[importutils, options]
import parseSEG
import ../[appstate, jobs, project]
import ../app/[surveypreview, surveyrequest]
from ../reads/files import heldSurveyAt

privateAccess(AppState)

proc requestSurveyPreview*(state: var AppState; path: string; choices = none(SpsChoices);
    maxLines: Positive = 200; maxBytes: Positive = PreviewHeadBytes): JobId =
  ## Request a preview of the SPS file at absolute `path`, replacing the previous request.
  ## With no explicit choices, use the project's choices for that file, or the
  ## specification for a new file. Use larger limits for a longer preview. An edit
  ## submits the preview job again. `latestSurveyPreviewProblem` provides the column
  ## validation message.
  let held = state.heldSurveyAt(path)
  let selected =
    if choices.isSome: choices.get
    elif held >= 0:
      let entry = state.project.doc.survey[held]
      choicesFor(entry.kind, entry.choices)
    else: SpsChoices()
  let spec = initSurveyFileSpec(path, choices = selected)
  state.surveyPreview.request(state.jobs, state.inbox, path, spec.options, maxLines, maxBytes)
