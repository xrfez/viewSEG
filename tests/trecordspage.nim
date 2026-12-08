## The File memory window's look at the records database itself (`core/app/recordspage`),
## through `core/state`, with what is remembered in a folder of the test's:
##
## - "look at records database" reads, on a job, what the database holds: its files, those
##   with edits kept, the places they were seen and the size of its file; an agent's look
##   reads too;
## - with nothing remembered in the run, the look is refused in words;
## - the look's compaction plan holds the contents not seen for the age limit (365 days) and
##   says what it frees; the file open now, whose content keeps nothing (seen in a run
##   before), is not in it;
## - a compaction is refused for an agent, for a plan other than the one shown, while a
##   job that writes runs, for an empty plan and with no database, each in words and
##   nothing removed; confirmed, it removes the plan, rebuilds the database in place, says
##   so in Messages, and the file open keeps its content.
##
## Seen to fail: with the refusal taken out of `look` (the job asks a store that is not
## there), "a look with no database was not refused"; with no content spared for the
## files open (`inUseContents` empty), "the open file's content is in the plan"; with the
## agent's refusal taken out of `compact`, "an agent compacted"; with the plan's revision
## not compared, "a compaction of another plan than the one shown ran"; with the write
## jobs not looked at, "a compaction ran beside a job that writes"; with an empty plan not
## refused, "an empty plan was compacted"; with the store not compared, "a compaction with
## no database was not refused".

import std/[options, os, sequtils, strutils, times]
import viewSEG/core/[edits, identity, jobs, state]
import viewSEG/core/store/db
import viewSEG/core/records/schema
import utils/[fixtures, records, waiting]

var held: Gate ## holds the test's job that writes

proc seed(config: string; n: int; seen: Time): seq[ContentId] =
  ## `n` contents with a kill each, last seen at `seen` at a path of their own, written by a
  ## connection of the test's (no run has the database open).
  createDir(config / RecordsFolder)
  var d = open(recordsFileIn(config), RecordsAppId, Migrations)
  try:
    d.writing ch:
      for i in 0 ..< n:
        let id = d.upsertContent(ch, int64(1000 + i), uint64(seen.toUnix + i), none(uint64), 0,
          nsOf(seen))
        let name = "f" & $seen.toUnix & "-" & $i & ".sgy"
        doAssert d.upsertSighting(ch, id, config / name, name,
          nsOf(seen), nsOf(seen))
        var l = EditLists()
        l.lists[teKilled] = @[i]
        discard d.writeEdits(ch, id, 0, toEditsRow(l, nsOf(seen)))
        result.add id
  finally:
    d.close()

proc start(config: string): AppState =
  result = initAppState()
  result.rememberFilesIn(config)
  doAssert result.settle(result.recordsReady), "the records database did not open"

proc said(st: AppState; words: string): bool =
  for e in st.log:
    if words in e.text: return true

proc looked(st: var AppState; by = coWindow) =
  ## A look, and its answer taken.
  let before = st.recordsPage.pageRevision
  st.apply Command(kind: ckLookDatabase, origin: by)
  doAssert st.settle(not st.recordsPage.looking and st.recordsPage.pageRevision > before + 1)

proc main*() =
  withFixtures fx:
    let config = fx.dir / "config"
    discard seed(config, 3, getTime())

    block counts:
      var st = start(config)
      st.looked()
      let c = st.recordsPage.dbCounts
      doAssert st.recordsPage.counted and st.recordsPage.lookWhy == "", st.recordsPage.lookWhy
      doAssert c.contents == 3 and c.withEdits == 3 and c.sightings == 3 and c.bytes > 0, $c
      st.looked(coAgent)
      doAssert st.recordsPage.counted and st.recordsPage.dbCounts.contents == 3
      st.shutdown()

    block nothing_remembered:
      var st = initAppState()
      st.apply Command(kind: ckLookDatabase)
      doAssert not st.recordsPage.looking and
        st.said("Ignored \"look at records database\": the records database is not open"),
        "a look with no database was not refused"
      st.apply Command(kind: ckCompactDatabase)
      doAssert not st.recordsPage.compacting and
        st.said("Ignored \"compact records database\": the records database is not open"),
        "a compaction with no database was not refused"
      st.shutdown()

    block compaction:
      let old = seed(config, 2, getTime() - initDuration(days = 800))           # beside the 3 recent
                                                                                # the file opened next was seen before and keeps nothing: its content is in no plan
                                                                                # while it is open
      let path = fx.surveySegy()
      var modified: Time
      let open = seedContentWithChoice(config, quickIdentity(path, modified), path, modified,
        none(uint64))
      var st = start(config)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.decided(path) and
        ContentId(st.remembering(path).content) == open), "not bound: " & path
      st.looked()
      let page = st.recordsPage
      doAssert page.planned and page.dbCounts.contents == 6, $page.dbCounts
      doAssert page.dbCounts.withEdits == 5, "the open file's content keeps something"
      doAssert open notin page.plan.mapIt(it.id), "the open file's content is in the plan"
      doAssert page.plan.mapIt(it.id) == old, $page.plan.mapIt(it.id)
      doAssert page.planFrees >= 0 and page.planBefore > 0 # (two small rows free no page)

      proc refused(st: var AppState; cmd: Command; words, failure: string; left = 6) =
        st.apply cmd
        doAssert st.said(words) and not st.recordsPage.compacting, failure
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert countsIn(config).contents == left, failure

      let shown = st.recordsPage.planRevision
      st.refused(Command(kind: ckCompactDatabase, planRevision: shown, origin: coAgent),
        "an agent cannot remove it", "an agent compacted")
      st.refused(Command(kind: ckCompactDatabase, planRevision: shown - 1),
        "the compaction plan changed since it was shown",
        "a compaction of another plan than the one shown ran")
      held.close()
      let writer = st.jobs.submit(JobSpec(title: "Write something", lane: jlBackground,
        userWrite: true), proc (ctx: JobContext) {.gcsafe.} = held.waitAt(ctx))
      st.apply Command(kind: ckCompactDatabase, planRevision: shown)
      doAssert st.said("a job that writes runs (Write something)") and
        not st.recordsPage.compacting, "a compaction ran beside a job that writes"
      held.open()
      doAssert st.settle(not st.jobs.workingOn(writer) and st.jobs.active.len == 0)
      doAssert countsIn(config).contents == 6, "a compaction ran beside a job that writes"

      st.apply Command(kind: ckCompactDatabase, planRevision: shown)
      doAssert st.recordsPage.compacting
      doAssert st.settle(not st.recordsPage.compacting and st.recordsPage.compactions == 1)
      doAssert st.said("Compacted the records database: 2 files forgotten"), $st.log.mapIt(
        it.text)
      let after = countsIn(config)
      doAssert after.contents == 4 and after.freeBytes == 0, $after
      doAssert rowsIn(config).allIt(it.id notin old)
      doAssert st.recordsPage.planned and st.recordsPage.plan.len == 0 and
        st.recordsPage.dbCounts.contents == 4
      doAssert ContentId(st.remembering(path).content) == open and
        rowsIn(config).anyIt(it.id == open), "the open file lost its content"
      st.refused(Command(kind: ckCompactDatabase, planRevision: st.recordsPage.planRevision),
        "the compaction plan removes nothing", "an empty plan was compacted", left = 4)
      doAssert st.recordsPage.compactions == 1, "an empty plan was compacted"
      st.shutdown()

  echo "trecordspage: ok"

when isMainModule:
  main()
