## Missing traces and Trace quality protect the input data, open files, records database,
## project files, legacy survey copies and shot-log sources when exporting reports. A matching
## name beside the project folder alone does not protect a file.

import std/os
import project, session, state, survey

func exportTaken*(st: AppState; read: openArray[string] = []): ProtectedFiles =
  ## The files an export does not write over, each normalised (`normalizedPath`): `read`
  ## (the files a scan read, already normalised), every open file, the records database,
  ## the open project's files (`ownFiles`), every shot-log file read for the shot table
  ## (`readFiles`), and every survey file on the map. Touches
  ## no disk.
  result = ownFiles(st.projectDir, st.project.doc)
  for path in read: result.protect path
  for session in st.sessions: result.protect session.diskPath
  if st.recordsFile.len > 0: result.protect st.recordsFile
  for path in st.shotTableState.readFiles: result.protect path
  for layer in st.survey.layers:
    if layer.origin == loSurveyFile and layer.path.len > 0: result.protect layer.path
