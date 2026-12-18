## A headless run in a new project of its own, for a test of what the project's
## `layout.nif` keeps: with no project open, the arrangement and the window book are not
## saved anywhere.

import std/os
import viewSEG/core/[project, state]
import waiting

proc startInProject*(cfg: string): AppState =
  ## A run whose settings folder is `cfg`, in the new project `<cfg>-job` with the data
  ## folder `<cfg>-field`.
  createDir(cfg)
  result = initAppState()
  result.keepLayoutsIn(cfg, [])
  let field = cfg & "-field"
  createDir(field)
  result.apply Command(kind: ckNewProject, projectPath: cfg & "-job", dataFolders: @[field])
  doAssert settle(result, result.inProject), "the project did not open in " & cfg

proc layoutFile*(st: AppState): string =
  ## The window layout of the project open in `st`.
  st.project.dir / ProjectLayoutName
