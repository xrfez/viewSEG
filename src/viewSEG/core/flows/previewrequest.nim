## The request of an SPS file's preview for the Import survey window: which choices it
## starts with (the project's copy of the file keeps its own) and the job or the in-memory
## parse that answers. The preview's data and its reading are in `core/app/surveypreview`.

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
    maxLines: Positive = 200; maxBytes: Positive = PreviewHeadBytes;
    reread = false): JobId =
  ## Queue a preview of the SPS file at absolute `path`, replacing the previous request.
  ## With no explicit choices, use the project's choices for that file, or the
  ## specification for a new file. Use larger limits for a longer preview. A file read
  ## with the same byte limit is not read again: its kept head is parsed in memory
  ## (`reread` forces the read, for a file changed on disk).
  let selected = if choices.isSome: choices.get else: initialPreviewChoices(state.project, path)
  let spec = initSurveyFileSpec(path, choices = selected)
  state.surveyPreview.request(state.jobs, state.inbox, path, spec.options, maxLines, maxBytes,
    reread)
