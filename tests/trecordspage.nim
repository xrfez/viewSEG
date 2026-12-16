## The File memory window's look at the records database itself (`core/app/recordspage`),
## through `core/state`, with what is remembered in a folder of the test's:
##
## - "look at records database" reads, on a job, what the database holds: its files, those
##   with edits kept, the places they were seen and the size of its file; an agent's look
##   reads too;
## - with nothing remembered in the run, the look is refused in words;
## - the look's compaction plan holds the contents not seen for the age limit (365 days) and
##   lists them; the file open now, whose content keeps nothing (seen in a run
##   before), is not in it;
## - a removal is refused for an agent, for a plan other than the one shown, while a
##   job that writes runs or another removal is under way, for an empty plan, with no
##   database, and while a file open now is still being identified, each in words and
##   nothing removed; confirmed, it removes the plan in one write (the file keeps its size
##   and reuses the space), says so in Messages, and the file open keeps its content;
## - a file checked by its hash does not hold a compaction back: what it is checked against
##   is spared, and its kills come back once its hash confirms it;
## - a confirmed compaction is sent at once, never behind a long background job: an old
##   file in the plan opened straight after the confirm, its hash check held, is looked up
##   after the compaction, shows no edit the compaction removed, and a kill made on it is
##   kept;
## - the age limit is a setting kept across a restart (365 days to begin with); each open
##   of the database with a limit has the plan read by itself, and one holding an older file
##   said and offered (a plan by hand never is), nothing removed; with 0 nothing is read by
##   itself, a plan by hand holds no old file, and nothing is removed.
##
## Seen to fail: with the refusal taken out of `look` (the job asks a store that is not
## there), "a look with no database was not refused"; with no content spared for the
## files open (`spareIds` given nothing), "the open file's content is in the plan"; with a
## candidate left out of `spareIds`, "a content being checked was not spared"; with the
## agent's refusal taken out of `compact`, "an agent compacted"; with the plan's revision
## not compared, "a compaction of another plan than the one shown ran"; with the write
## jobs not looked at, "a compaction ran beside a job that writes"; with an empty plan not
## refused, "an empty plan was compacted"; with the store not compared, "a compaction with
## no database was not refused"; with the identifying refusal taken out of `compact`,
## "a file still being identified was compacted"; with the refusal of a compaction under
## way taken out, "a second compaction was sent while one was under way"; with the
## answer's request not compared, "Removed old records: 2 files forgotten"
## (another answer was taken as the removal's); with no check of the answer at all, the
## wait for one removal ended (other answers were counted as removals); with the
## removal sent by a job of the background lane, as it once was, "the removal waited
## behind a background job" and, without that check, "the file shows kills the removal
## removed"; with `rsChecking` counted as identifying, "a file checked by its hash holds
## Remove old records back"; with the removal rebuilt in place after the delete, the
## freelist did not grow; with the quit not running the queued removal, "the removal was
## not committed"; with `autoLook`
## not stopping at 0
## days, "a plan was made with no age limit"; with the offer not asking for an old file,
## "a plan with no file older than the limit was offered"; with a look by hand offered too,
## "a look by hand was offered". Moving the planned IDs into the request before taking
## their length fails with "the compaction did not report the spared plan entry".
## Looking for the wrong spared count also fails here and shows the Messages log.

import std/[monotimes, options, os, sequtils, strutils, times]
import viewSEG/core/[edits, identity, jobs, state]
import viewSEG/core/store/db
import viewSEG/core/records/[schema, storeprotocol, storethread]
import utils/[fixtures, records, steps, waiting]

var held: Gate ## holds the test's job that writes

proc beatAt(g: var Gate; ctx: JobContext) =
  ## `waitAt`, reporting as a long job does, so that its lane is never handed on.
  let deadline = getMonoTime() + Patience * 2
  while not g.isOpen:
    ctx.setPhase "checking traces"
    doAssert getMonoTime() < deadline, "the gate never opened"
    sleep 1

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
  installSteps()
  block spare_ids:
    let ids = spareIds([1'i64], [2'i64],
      [OpenContent(content: 3, candidates: @[4'i64])])
    doAssert ids == @[ContentId(1), ContentId(2), ContentId(3), ContentId(4)],
      "a content being checked was not spared"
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
        st.said("Ignored \"remove old records\": the records database is not open"),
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
      doAssert st.settle(st.recordsPage.offers == 1 and not st.recordsPage.looking)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.decided(path) and
        ContentId(st.remembering(path).content) == open), "not bound: " & path
      st.looked()
      let page = st.recordsPage
      doAssert page.planned and page.dbCounts.contents == 6, $page.dbCounts
      doAssert page.offers == 1, "a look by hand was offered"
      doAssert page.dbCounts.withEdits == 5, "the open file's content keeps something"
      doAssert open notin page.plan.mapIt(it.id), "the open file's content is in the plan"
      doAssert page.plan.mapIt(it.id) == old, $page.plan.mapIt(it.id)
      doAssert page.planBefore > 0

      proc refused(st: var AppState; cmd: Command; words, failure: string; left = 6) =
        st.apply cmd
        doAssert st.said(words) and not st.recordsPage.compacting, failure
        doAssert st.settle(st.jobs.active.len == 0)
        doAssert countsIn(config).contents == left, failure

      let shown = st.recordsPage.planRevision
      st.refused(Command(kind: ckCompactDatabase, planRevision: shown, origin: coAgent),
        "an agent cannot remove it", "an agent compacted")
      st.refused(Command(kind: ckCompactDatabase, planRevision: shown - 1),
        "the plan changed since it was shown",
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

      # another request of the store, answered just before the compaction, is not its answer
      discard st.recordsAccess.link.send(fenceRequest(st.recordsAccess.store))
      st.apply Command(kind: ckCompactDatabase, planRevision: shown)
      doAssert st.recordsPage.compacting
      st.apply Command(kind: ckCompactDatabase, planRevision: shown) # before its answer
      doAssert st.said("Ignored \"remove old records\": a removal of old records is under way"),
        "a second compaction was sent while one was under way"
      doAssert st.settle(not st.recordsPage.compacting and st.recordsPage.compactions == 1 and
        not st.recordsPage.looking)
      doAssert st.said("Removed old records: 2 files forgotten"), $st.log.mapIt(it.text)
      doAssert st.said("The file keeps its size and reuses the space")
      let after = countsIn(config)
      doAssert after.contents == 4, $after
      doAssert rowsIn(config).allIt(it.id notin old)
      doAssert st.recordsPage.planned and st.recordsPage.plan.len == 0 and
        st.recordsPage.dbCounts.contents == 4
      doAssert ContentId(st.remembering(path).content) == open and
        rowsIn(config).anyIt(it.id == open), "the open file lost its content"
      st.refused(Command(kind: ckCompactDatabase, planRevision: st.recordsPage.planRevision),
        "the plan removes nothing", "an empty plan was compacted", left = 4)
      doAssert st.recordsPage.compactions == 1, "an empty plan was compacted"
      st.shutdown()

    block still_identifying:
      # the plan is read first (the file is not open, so its old content is in it); then
      # the file is shown and its identification held: Compact is refused and its edits stay
      let home = fx.dir / "ident"
      let path = fx.surveySegy()
      var modified: Time
      var kept = EditLists()
      kept.lists[teKilled] = @[1, 2]
      let open = seedContentWithChoice(home, quickIdentity(path, modified), path,
        getTime() - initDuration(days = 800), none(uint64), edits = kept)
      const phase = "reading its first and last bytes"
      var st = start(home)
      st.looked()
      doAssert open in st.recordsPage.plan.mapIt(it.id), "the old content is not in the plan"
      let shown = st.recordsPage.planRevision
      holdStep(phase)
      try:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert waitUntil((discard st.drainInbox(); inStep(phase).len == 1)),
          "the identification was not held"
        doAssert st.recordState(path) == rsReading and st.fileIdentifying
        st.apply Command(kind: ckCompactDatabase, planRevision: shown)
        doAssert st.said("Ignored \"remove old records\": " & IdentifyingWhy),
          "a file still being identified was compacted"
        doAssert not st.recordsPage.compacting and st.recordsPage.compactions == 0,
          "an answer that was not the compaction's was taken as it"
        doAssert editsAt(home, path).lists[teKilled] == @[1, 2], "its edits were removed"
        doAssert countsIn(home).contents == 1, "a compaction removed the open file"
      finally:
        releaseStep(phase)
      st.shutdown()

    block opened_after_confirm:
      # a long background job runs (not one that writes), Compact is confirmed, and an old
      # file with kills, in the plan, is opened at once, its hash check held: its lookup comes
      # after the compaction, so it opens as it is on disk; what it shows is what the
      # database keeps, and a kill made on it is kept
      let home = fx.dir / "behind"
      let path = fx.surveySegy()
      var modified: Time
      var kept = EditLists()
      kept.lists[teKilled] = @[1, 2]
      let old = seedContentWithChoice(home, quickIdentity(path, modified), home / "moved.sgy",
        getTime() - initDuration(days = 800), some(fullHash(path)), edits = kept)
        # seen at another path: the open checks it by its hash, and that is held
      const hashing = "reading every byte"
      var st = start(home)
      st.looked()
      doAssert old in st.recordsPage.plan.mapIt(it.id), "the old content is not in the plan"
      held.close()
      holdStep(hashing)
      let quality = st.jobs.submit(JobSpec(title: "Trace quality", lane: jlBackground),
        proc (ctx: JobContext) {.gcsafe.} = held.beatAt(ctx))
      try:
        st.apply Command(kind: ckCompactDatabase, planRevision: st.recordsPage.planRevision)
        doAssert st.recordsPage.compacting, "the compaction was refused"
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.recordState(path) in {rsNew, rsConfirmed} or
          inStep(hashing).len == 1),
          "the file was not identified: " & $st.recordState(path)
        doAssert st.settle(not st.recordsPage.compacting),
          "the compaction waited behind a background job"
      finally:
        held.open()
        releaseStep(hashing)
      doAssert st.settle(not st.jobs.workingOn(quality) and st.jobs.active.len == 0 and
        not st.recordsPage.looking and st.decided(path))
      doAssert st.recordsPage.compactions == 1 and st.said("1 file forgotten"),
        $st.log.mapIt(it.text)
      doAssert editsAt(home, path).lists[teKilled].len == 0, "the plan was not removed"
      doAssert not st.hasEditAt(path, 1, teKilled) and not st.hasEditAt(path, 2, teKilled),
        "the file shows kills the compaction removed"
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 3], on: true)
      doAssert st.settle(st.allWritten and editsAt(home, path).lists[teKilled] == @[3]),
        "a kill made after the compaction was not kept: " & dumpRows(home)
      st.shutdown()

    block checked_by_hash:
      # a file checked by the hash of every byte (held here; one stopped or failed stands
      # the same) does not hold Compact back: what it is checked against is spared, and once
      # its hash confirms it, it shows its kills, kept in the database
      let home = fx.dir / "checked"
      let path = fx.surveySegy()
      var modified: Time
      var kept = EditLists()
      kept.lists[teKilled] = @[1, 2]
      let old = seedContentWithChoice(home, quickIdentity(path, modified), home / "moved.sgy",
        getTime() - initDuration(days = 800), some(fullHash(path)), edits = kept)
      const hashing = "reading every byte"
      var st = start(home)
      st.looked()
      doAssert old in st.recordsPage.plan.mapIt(it.id), "the old content is not in the plan"
      holdStep(hashing)
      try:
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(inStep(hashing).len == 1 and st.recordState(path) == rsChecking),
          "the file is not checked by its hash: " & $st.recordState(path)
        doAssert not st.fileIdentifying, "a file checked by its hash holds Compact back"
        st.apply Command(kind: ckCompactDatabase, planRevision: st.recordsPage.planRevision)
        doAssert st.recordsPage.compacting, "a file checked by its hash holds Compact back"
        doAssert st.settle(st.recordsPage.compactions == 1 and not st.recordsPage.looking)
        doAssert st.said("0 files forgotten"), $st.log.mapIt(it.text)
        doAssert st.said("1 of the plan stayed"),
          "the compaction did not report the spared plan entry: " & $st.log.mapIt(it.text)
      finally:
        releaseStep(hashing)
      doAssert st.settle(st.recordState(path) == rsConfirmed and st.jobs.active.len == 0),
        "not confirmed: " & $st.recordState(path)
      doAssert st.hasEditAt(path, 1, teKilled) and st.hasEditAt(path, 2, teKilled) and
        rowsIn(home).anyIt(it.id == old), "the content checked against was removed"
      st.shutdown()

    block quit_at_once:
      # confirm, then quit without waiting for the answer: the removal is one write the
      # stop runs to its commit. The file opens whole, the rows are gone, the freelist
      # grew and the file did not shrink. A later write reuses the freed pages.
      # Seen to fail with the removal rebuilt in place after the delete: the freelist did
      # not grow (a vacuum gives the pages back).
      let home = fx.dir / "quit"
      createDir(home / RecordsFolder)
      var old: seq[ContentId] = @[]
      var d = open(recordsFileIn(home), RecordsAppId, Migrations)
      let seen = getTime() - initDuration(days = 800)
      try:
        d.writing ch:
          for i in 0 ..< 40:
            let id = d.upsertContent(ch, int64(10_000 + i), uint64(i + 1), none(uint64), 0,
              nsOf(seen))
            let name = "old-" & $i & ".sgy"
            doAssert d.upsertSighting(ch, id, home / name, name, nsOf(seen), nsOf(seen))
            discard d.writeEdits(ch, id, 0, EditsRow(changedAt: nsOf(seen), killed: 1,
              lists: "(editParts " & "x".repeat(4000) & ")"))
            old.add id
      finally:
        d.close()
      var st = start(home)
      st.looked()
      doAssert st.recordsPage.plan.len == 40, "the old contents are not in the plan"
      let before = countsIn(home)
      st.apply Command(kind: ckCompactDatabase, planRevision: st.recordsPage.planRevision)
      doAssert st.recordsPage.compacting, "the removal was not sent"
      doAssert st.shutdown(), "the quit did not finish"
      let after = countsIn(home)
      doAssert after.contents == 0, "the removal was not committed"
      doAssert rowsIn(home).allIt(it.id notin old), "a planned row was left"
      doAssert after.freeBytes > before.freeBytes, "freelist did not grow: " &
        $before.freeBytes & " then " & $after.freeBytes
      doAssert after.bytes >= before.bytes, "the file shrank: " & $before.bytes & " to " &
        $after.bytes
      var conn = open(recordsFileIn(home), RecordsAppId, Migrations, dmReadWrite)
      try:
        doAssert conn.integrityCheck().len == 0, "the file was left half-done"
        let freed = conn.counts.freeBytes
        conn.writing ch:
          for i in 0 ..< 40:
            let id = conn.upsertContent(ch, int64(30_000 + i), uint64(i + 1), none(uint64),
              0, 2000)
            discard conn.writeEdits(ch, id, 0, EditsRow(changedAt: 2000, killed: 1,
              lists: "(editParts " & "y".repeat(4000) & ")"))
        doAssert conn.counts.freeBytes < freed, "a later write did not reuse free pages: " &
          $freed & " then " & $conn.counts.freeBytes
      finally:
        conn.close()

    block age_limit:
      # the age limit is a setting kept from run to run (365 days to begin with); at each
      # open of the database a plan holding a file older than it is said and offered, and
      # nothing removed; with 0, nothing is looked at by itself and nothing removed
      let home = fx.dir / "aged"
      discard seed(home, 2, getTime() - initDuration(days = 800))
      discard seed(home, 1, getTime())
      proc run(home: string): AppState =
        result = initAppState()
        result.keepSettingsIn(home, loadSettings(home / SettingsFileName))
        result.rememberFilesIn(home)
        doAssert result.settle(result.recordsReady)
      proc restart(st: var AppState; days: int) =
        var s = st.settings
        s.recordsAgeDays = days
        st.apply Command(kind: ckSettings, settings: s)
        st.shutdown()
        st = run(home)
        doAssert st.settings.recordsAgeDays == days, "the age limit was not kept"
        doAssert st.settle(st.jobs.active.len == 0 and not st.recordsPage.looking)

      var st = run(home)
      doAssert st.settings.recordsAgeDays == 365
      doAssert st.settle(st.recordsPage.offers == 1 and not st.recordsPage.looking),
        "no plan was offered"
      doAssert st.said("2 files were not seen since") and st.recordsPage.plan.len == 2
      doAssert countsIn(home).contents == 3, "an automatic plan removed something"
      st.restart(3000)
      doAssert st.recordsPage.pageRevision > 0 and st.recordsPage.offers == 0,
        "a plan with no file older than the limit was offered"
      st.restart(0)
      doAssert st.recordsPage.pageRevision == 0 and st.recordsPage.offers == 0,
        "a plan was made with no age limit"
      st.looked() # by hand: with no age limit, only what keeps nothing
      doAssert st.recordsPage.plan.len == 0, "an old file is in a plan with no age limit"
      doAssert countsIn(home).contents == 3, "a plan with no age limit removed something"
      st.shutdown()

  echo "trecordspage: ok"

when isMainModule:
  main()
