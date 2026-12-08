## The files a report's Export CSV never writes over, whatever name the user gives it: the
## data files its scan read, the files open in viewSEG, and the project's own, which are the
## records database and its copy in the project folder, every shot-log file and every survey
## file the project holds or was read from. A same-named file only beside the project folder
## is not one of them. Missing traces and Trace quality ask here when Export CSV... is
## clicked, on every tab, and compare the destination with the answer.

import std/os
import project, session, state, survey

func exportTaken*(st: AppState; read: openArray[string] = []): seq[string] =
  ## The files an export does not write over, each normalised (`normalizedPath`): `read`
  ## (the files a scan read, already normalised), every open file, the records database,
  ## the open project's files (`ownFiles`, with the copies of its shot logs), the file every
  ## loaded shot log was read from, and every survey file on the map. Touches
  ## no disk.
  result = @read
  for session in st.sessions: result.add normalizedPath(session.diskPath)
  if st.recordsFile.len > 0: result.add normalizedPath(st.recordsFile)
  result.add ownFiles(st.projectDir, st.project.doc)
  for i in 0 ..< st.shotLogCount:
    if st.shotLogSource(i).len > 0: result.add normalizedPath(st.shotLogSource(i))
  for layer in st.survey.layers:
    if layer.origin == loSurveyFile and layer.path.len > 0: result.add normalizedPath(layer.path)
