## What the tests of a project's station moves and trace rules share: a project whose file
## has no id, and another connection that holds a records database's write lock.

import std/[os, strutils]
import viewSEG/core/[project, state]
import viewSEG/core/records/schema
import viewSEG/core/store/db
import waiting

proc cutId*(job: string) =
  ## Takes the id out of the project file of the project folder `job`.
  var text = readFile(documentOf(job))
  let at = text.find("(id ")
  doAssert at >= 0, text
  let ending = text.find(')', at)
  doAssert ending > at, text
  text.delete(at .. ending)
  writeFile(documentOf(job), text)

proc makeProject*(job, config: string) =
  ## Makes a project in `job`, with the settings in `config`.
  createDir(config)
  var st = initAppState()
  st.rememberFilesIn(config)
  st.apply Command(kind: ckNewProject, projectPath: job)
  doAssert st.settle(st.inProject and not st.listSync.opening), "the project was not made"
  st.shutdown()

proc makeIdless*(job, config: string) =
  ## Makes a project in `job`, with the settings in `config`, and takes its id away.
  makeProject(job, config)
  cutId(job)

proc lockWrites*(recordsFile: string): Database =
  ## Another connection holding the write lock of `recordsFile`: the program's writes of
  ## it fail until `unlockWrites`.
  result = open(recordsFile, RecordsAppId, Migrations, dmReadWrite)
  result.exec("BEGIN IMMEDIATE")

template unlockWrites*(other: untyped) =
  other.exec("COMMIT")
  other.close()
