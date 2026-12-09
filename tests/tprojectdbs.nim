## This computer's project databases (`<config>/records/projects/<key>/records.vsdb`):
##
## - every open of a project records its name, its folder and the time in its working
##   database's meta: a new project, one opened from the window, one an agent opens, the
##   default project, and the same project opened again (a later time); a name over 65536
##   bytes or a negative time is refused and writes nothing;
##
## Seen to fail: with the stamp left out of the store thread's open (`stampOpened` not called),
## "no name recorded" for the new project; with the length check left out of `stampOpened`, the
## long name was written ("expected raising 'StoreError'"), and the same with the negative time's.

import std/[os, strutils, times]
import viewSEG/core/state {.all.}
import viewSEG/core/[agentlevel, project, projectnif]
import viewSEG/core/app/defaultproject
import viewSEG/core/store/db
import viewSEG/core/records/[queries, schema, travelnames]
import utils/[defaultproj, fixtures, records, waiting]

import std/importutils
privateAccess(AppState)

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)

proc openProject(st: var AppState; job: string; origin = coWindow) =
  st.apply Command(kind: ckOpenProject, projectPath: job, origin: origin)
  doAssert st.settle(st.inProject and st.project.dir == job and
    st.projectOpening.len == 0 and st.recordsReady), "the project did not open: " & job

proc newProject(st: var AppState; job, field: string) =
  st.apply Command(kind: ckNewProject, projectPath: job, dataFolders: @[field])
  doAssert st.settle(st.inProject and st.projectOpening.len == 0 and st.recordsReady),
    "the project did not open"

proc projectDb(config, job: string): string =
  var problems: seq[string] = @[]
  let doc = readProject(readFile(documentOf(job)), ProjectFileName, problems)
  doAssert isProjectId(doc.id), $doc.id & " " & $problems
  localDir(config, projectKey(doc.id, canonicalFolder(job))) / WorkingName

proc metaOf(path: string): TravelMeta =
  var c = open(path, RecordsAppId, Migrations, dmReadOnly)
  try:
    result = c.readTravelMeta
  finally:
    c.close()

proc stamped(path, folder, name: string; after: int64) =
  let m = metaOf(path)
  doAssert m.projectName.len > 0, "no name recorded in " & path
  doAssert m.projectName == name, m.projectName & " is not " & name
  doAssert m.projectFolder == folder, m.projectFolder & " is not " & folder
  doAssert m.lastOpenedAt >= after, $m.lastOpenedAt & " is before " & $after
  doAssert m.unreadable == {}, $m.unreadable

proc main*() =
  withFixtures fx:
    let field = fx.dir / "field"
    createDir(field)
    let config = fx.dir / "config"
    let job = fx.dir / "Job"
    let other = fx.dir / "Other"

    block stamp:
      let t0 = nsOf(getTime())
      var st = start(config)
      st.newProject(job, field)
      st.newProject(other, field)
      st.shutdown()
      stamped(projectDb(config, job), job, "Job", t0)
      stamped(projectDb(config, other), other, "Other", t0)
      let first = metaOf(projectDb(config, job)).lastOpenedAt
      sleep 5
      var again = start(config)
      again.openProject(job)
      again.apply Command(kind: ckAgentLevel, agentLevel: alKeep)
      again.openProject(other, coAgent)
      again.shutdown()
      stamped(projectDb(config, job), job, "Job", first + 1)
      stamped(projectDb(config, other), other, "Other", first + 1)
      let defaultDir = makeDefaultProject(config / "own")
      stamped(defaultRecordsIn(config / "own"), defaultDir, DefaultProjectName, t0)

    block stampLimits:
      let path = fx.dir / "limits.vsdb"
      var c = open(path, RecordsAppId, Migrations, dmReadWrite)
      try:
        c.stampOpened(OpenStamp(folder: "/a", name: "A", at: 1))
        doAssertRaises(StoreError):
          c.stampOpened(OpenStamp(folder: "/a", name: 'n'.repeat(65537), at: 2))
        doAssertRaises(StoreError):
          c.stampOpened(OpenStamp(folder: "/a", name: "B", at: -1))
        let m = c.readTravelMeta
        doAssert m.projectName == "A" and m.lastOpenedAt == 1 and m.unreadable == {}, $m
      finally:
        c.close()

when isMainModule:
  main()
