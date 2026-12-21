## Survey file previews for the Import survey window. The job reads the head again,
## returning SEG P1 lines as they are and using the SPS reader for other survey files.
## The preview's data and its reading are in `core/app/surveypreview`.

import std/[importutils, options]
import parseSEG
import ../[appstate, filekinds, jobs, project]
import ../app/[surveydraft, surveypreview, surveyrequest]
from ../reads/files import heldSurveyAt

privateAccess(AppState)

proc forgetSummary*(state: var AppState; job: JobId) {.inline.} =
  ## Retire a background preview when its file row or reading changes.
  state.surveyPreview.forget(state.jobs, job)

proc requestSurveyPreview*(state: var AppState; path: string; kind: FileKind;
    choices = none(SpsChoices); maxLines: Positive = 200;
    maxBytes: Positive = PreviewHeadBytes; summaryOnly = false): JobId =
  ## Preview the survey file at absolute `path`. A summary-only request runs
  ## alongside the selected file. Otherwise replace the selected preview.
  ## The file row supplies `kind`. SEG P1 lines are shown as they are, without
  ## SPS fields or verdicts. For other files, use explicit choices when supplied,
  ## then the row's draft, the project's kept choices or the
  ## specification for a new file. Use larger limits for a longer preview. An edit
  ## submits the preview job again. `previewSummary` gives each request's counts
  ## or problem. `latestSurveyPreviewProblem` gives the selected row's column error.
  let held = state.heldSurveyAt(path)
  let kept =
    if held >= 0:
      let entry = state.project.doc.survey[held]
      choicesFor(entry.kind, entry.choices)
    else: SpsChoices()
  let selected = choices.get(state.surveyDraft.choices(path).get(kept))
  let spec = initSurveyFileSpec(path, kind, selected)
  state.surveyPreview.request(state.jobs, state.inbox, path, kind, spec.options, maxLines, maxBytes,
    summaryOnly)
