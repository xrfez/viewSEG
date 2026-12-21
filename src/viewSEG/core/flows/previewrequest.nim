## Survey file previews for the Import survey window. The job reads the head again,
## returning SEG P1 lines as they are and using the SPS reader for other survey files.
## The preview's data and its reading are in `core/app/surveypreview`.

import std/[importutils, options]
import parseSEG
import ../[appstate, filekinds, jobs, project]
import ../app/[surveycolumns, surveydraft, surveypreview, surveyrequest]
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
  ## specification for a new file. Use larger limits for a longer preview. A usable
  ## edit submits another job. Unreadable ranges return `NoJob` for a summary and
  ## keep the selected file's last lines and job ID if it has one.
  ## `latestSurveyPreviewProblem` gives the selected row's column error.
  let held = state.heldSurveyAt(path)
  let kept =
    if held >= 0:
      let entry = state.project.doc.survey[held]
      choicesFor(entry.kind, entry.choices)
    else: SpsChoices()
  let selected = choices.get(state.surveyDraft.choices(path).get(kept))
  let spec = initSurveyFileSpec(path, kind, selected)
  let problem = columnProblem(kind, selected.problems, selected.readAs)
  state.surveyPreview.request(state.jobs, state.inbox, path, kind, spec.options, problem, maxLines,
    maxBytes, summaryOnly)
