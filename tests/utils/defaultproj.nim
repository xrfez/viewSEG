## The default project of a settings folder, made before a window starts there, for a test
## that puts something in it first (a layout, what is remembered): the folder of a project is
## made empty, so nothing can be written there before the project is.

import std/os
import viewSEG/core/[project, projectnif, state, threads]
import viewSEG/core/app/defaultproject
import viewSEG/core/records/travelnames
import waiting

proc defaultLayoutIn*(config: string): string =
  ## The window layout of a run whose settings folder is `config`: its default project's.
  config / DefaultProjectName / ProjectLayoutName

proc makeDefaultProject*(config: string): string =
  ## Makes the default project of the settings folder `config` as a start does, without a
  ## window, and returns its folder. Leaves the calling thread marked as the UI thread.
  markUiThread()
  createDir(config)
  var st = initAppState()
  st.rememberFilesIn(config)
  st.keepDefaultProjectIn(config)
  st.openDefaultProject()
  doAssert st.settle(st.inProject and st.jobs.active.len == 0),
    "the default project was not made in " & config
  result = st.project.dir
  discard st.shutdown()

proc defaultRecordsIn*(config: string): string =
  ## The records database of the default project of the settings folder `config`, once
  ## `makeDefaultProject` made it: what a run there remembers about its files.
  let dir = config / DefaultProjectName
  var problems: seq[string] = @[]
  let doc = readProject(readFile(documentOf(dir)), ProjectFileName, problems)
  doAssert isProjectId(doc.id), doc.id & " " & $problems
  localDir(config, projectKey(doc.id, canonicalFolder(dir))) / WorkingName
