## The File memory window's look at the records database itself (`core/app/recordspage`),
## through `core/state`, with what is remembered in a folder of the test's:
##
## - "look at records database" reads, on a job, what the database holds: its files, those
##   with edits kept, the places they were seen and the size of its file; an agent's look
##   reads too;
## - with nothing remembered in the run, the look is refused in words.
##
## Seen to fail: with the refusal taken out of `look` (the job asks a store that is not
## there), "a look with no database was not refused".

import std/[options, os, strutils, times]
import viewSEG/core/[edits, state]
import viewSEG/core/store/db
import viewSEG/core/records/schema
import utils/[fixtures, records, waiting]

proc seed(config: string; n: int; seen: Time): seq[ContentId] =
  ## `n` contents with a kill each, last seen at `seen` at a path of their own, written by a
  ## connection of the test's (no run has the database open).
  createDir(config / RecordsFolder)
  var d = open(recordsFileIn(config), RecordsAppId, Migrations)
  try:
    d.writing ch:
      for i in 0 ..< n:
        let id = d.upsertContent(ch, int64(1000 + i), uint64(1000 + i), none(uint64), 0,
          nsOf(seen))
        doAssert d.upsertSighting(ch, id, config / ("f" & $i & ".sgy"), "f" & $i & ".sgy",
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
      st.shutdown()

  echo "trecordspage: ok"

when isMainModule:
  main()
