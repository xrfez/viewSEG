## The request of an SPS file's preview for the Import survey window: which choices it
## starts with (the project's copy of the file keeps its own) and the peeks job that
## reads the head again. The preview's data and its reading are in `core/app/surveypreview`.

import std/[importutils, options]
import parseSEG
import ../[appstate, jobs, project]
import ../app/[surveypreview, surveyrequest]

privateAccess(AppState)

proc initialPreviewChoices(project: ProjectState; path: string): SpsChoices =
  ## The choices the project keeps for `path`, or the specification's.
  for copy in project.doc.survey:
    if copyOf(project.dir, copy, path):
      return choicesFor(copy.kind, copy.choices)
  result = SpsChoices()

proc requestSurveyPreview*(state: var AppState; path: string; choices = none(SpsChoices);
    maxLines: Positive = 200; maxBytes: Positive = PreviewHeadBytes): JobId =
  ## Request a preview of the SPS file at absolute `path`, replacing the previous request.
  ## With no explicit choices, use the project's choices for that file, or the
  ## specification for a new file. Use larger limits for a longer preview. An edit
  ## submits the preview job again. `latestSurveyPreviewProblem` provides the column
  ## validation message.
  let selected = if choices.isSome: choices.get else: initialPreviewChoices(state.project, path)
  let spec = initSurveyFileSpec(path, choices = selected)
  state.surveyPreview.request(state.jobs, state.inbox, path, spec.options, maxLines, maxBytes)
