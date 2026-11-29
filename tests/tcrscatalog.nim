## The list of coordinate systems from the real library (`crsCatalogRows`), each
## system's unit taken from the library and never from its name, the search over
## it, the proposals for the land survey's headers, and the job that reads it
## into the state (`needCrsCatalog`): loading, then ready.
##
## Not on Windows: nimProjStatic is built for Windows only with zig.
##
## Seen to fail: with the unit read from the name's "(ftUS)" (else metres),
## EPSG:2223 (feet, "(ft)") was metres; with the job started at every ask,
## "asked twice, one job"; with the cancelled job left unavailable for good,
## `cancelled` found no new job.

import std/[monotimes, os, strutils, times]
import viewSEG/core/[coords, crsnames, crsrows, jobs, join, state, surveycrs]
import viewSEG/view/crslist
import utils/waiting

var hold: Gate

template settle(st: var AppState; cond: untyped): bool =
  waitUntil((discard st.drainInbox(); cond))

proc onWorker(body: proc () {.nimcall.}) =
  var th: Thread[proc () {.nimcall.}]
  createThread(th, proc (b: proc () {.nimcall.}) {.thread.} =
    {.cast(gcsafe).}:
      b(), body)
  joinThread(th)

func find(rows: seq[CrsRow]; number: int): int =
  for i, r in rows:
    if r.number == number: return i
  -1

proc rowsOnWorker(): seq[CrsRow] =
  # the rows made on a worker thread, taken back through a global
  {.cast(gcsafe).}:
    result = crsCatalogRows()

var cached: seq[CrsRow]

proc realRows() =
  let t0 = getMonoTime()
  cached = rowsOnWorker()
  echo "tcrscatalog: ", cached.len, " systems with units in ",
    (getMonoTime() - t0).inMilliseconds, " ms"
  var projected = 0
  for r in cached:
    if r.kind == rkProjected and not r.deprecated: inc projected
  doAssert projected > 5000, $projected
  for (number, unit, name) in [(2278, cuFtUs, "US survey foot"), (2223, cuFt, "foot"),
      (32140, cuMetres, "metre"), (32040, cuFtUs, "US survey foot"),
      (4326, cuOther, "degree")]:
    let i = cached.find(number)
    doAssert i >= 0, $number
    doAssert cached[i].unit == unit and cached[i].unitName == name, $cached[i]
    doAssert cached[i].code == "EPSG:" & $number
  doAssert cached[cached.find(2278)].name == "NAD83 / Texas South Central (ftUS)"
  doAssert cached[cached.find(32040)].name == "NAD27 / Texas South Central",
    "no unit in its name"
  doAssert cached[cached.find(4326)].kind == rkGeographic
  doAssert cached[cached.find(2278)].hasArea and cached[cached.find(2278)].areaName.len > 0
  doAssert cached[cached.find(2278)].projectionMethod.len > 0
  var deprecated = 0
  for r in cached:
    if r.deprecated: inc deprecated
  doAssert deprecated > 0

proc proposals() =
  let head = readFile(currentSourcePath().parentDir.parentDir / "samples" / "land" / "land.s")
  let h = headCrsOf(head, jkSps)
  let entries = cached.catalogEntries
  doAssert headUnitOf(head, jkSps).unit == suUsFeet
  doAssert proposeCrs(h.datum, h.zone.splitWhitespace, cuFtUs, entries) == 2278
  doAssert proposeCrs("NAD27", ["Texas", "South", "Central"], cuFtUs, entries) == 32040,
    "NAD27 Texas South Central is in US survey feet in the catalog"
  doAssert proposeCrs("NAD27", ["Texas", "South", "Central"], cuMetres, entries) == 0
  doAssert proposeCrs("NAD83", ["Texas", "South", "Central"], cuMetres, entries) == 32140

proc search() =
  let t0 = getMonoTime()
  var found = 0
  for q in ["texas south central", "nad83 utm 14n", "2278", "", "wgs 84 zone"]:
    found += searchCrs(cached, q).len
  let each = (getMonoTime() - t0).inMicroseconds div 5
  echo "tcrscatalog: a search over ", cached.len, " rows takes about ", each, " us"
  doAssert found > 0
  let hit = searchCrs(cached, "texas south central ftus")
  var numbers: seq[int]
  for i in hit: numbers.add cached[i].number
  doAssert 2278 in numbers and 32040 in numbers, "the unit counts, not the name: " & $numbers
  var one: seq[int]
  for i in searchCrs(cached, "nad27 texas south central ftus"): one.add cached[i].number
  doAssert one == @[32040], $one
  doAssert cached[searchCrs(cached, "EPSG:2278")[0]].number == 2278
  doAssert searchCrs(cached, "").len == MaxCrsMatches

proc main*() =
  onWorker(realRows)
  onWorker(proposals)
  onWorker(search)

  block job:
    var st = initAppState()
    doAssert st.crsCatalog.status == catIdle
    st.needCrsCatalog()
    doAssert st.crsCatalog.status == catLoading
    let jobs = st.jobs.list.len
    st.needCrsCatalog()
    doAssert st.jobs.list.len == jobs, "asked twice, one job"
    doAssert st.settle(st.crsCatalog.status != catLoading)
    doAssert st.crsCatalog.status == catReady, st.crsCatalog.reason
    doAssert st.crsCatalog.rows.len == cached.len
    doAssert st.crsCatalog.rows[st.crsCatalog.rows.find(32040)].unit == cuFtUs
    let once = st.jobs.list.len
    st.needCrsCatalog()
    doAssert st.jobs.list.len == once, "read once"
    discard st.shutdown()

  block cancelled:
    # The lane is held by another job, so the list waits queued; cancelled, it is
    # unavailable, and asked again it is made again, once.
    var st = initAppState()
    hold.close()
    discard st.jobs.submit(JobSpec(title: "Holds the lane", lane: jlInteractive),
      proc (ctx: JobContext) {.gcsafe.} =
      {.cast(gcsafe).}:
        hold.waitAt(ctx))
    st.needCrsCatalog()
    var id = NoJob
    for j in st.jobs.list:
      if j.spec.title == "List the coordinate systems": id = j.id
    doAssert id != NoJob and st.jobs.cancel(id)
    doAssert st.settle(st.crsCatalog.status == catUnavailable)
    doAssert st.crsCatalog.retry and st.crsCatalog.reason.len > 0
    let before = st.jobs.list.len
    st.needCrsCatalog()
    doAssert st.crsCatalog.status == catLoading
    doAssert st.jobs.list.len == before + 1, "one new job"
    st.needCrsCatalog()
    doAssert st.jobs.list.len == before + 1, "not two"
    hold.open()
    doAssert st.settle(st.crsCatalog.status == catReady), st.crsCatalog.reason
    doAssert st.crsCatalog.rows.len == cached.len
    discard st.shutdown()
  echo "tcrscatalog: ok"

when isMainModule:
  main()
