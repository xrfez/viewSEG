## A project's files for a job-count add, written by the tests: a shot gather, the survey
## its gathers match, its shot row in the records database, and the stored sums to check.

import std/[math, os]
import parseSEG
import viewSEG/core/[filejobs, session, shotfollowtarget]
import viewSEG/core/records/schema
import viewSEG/core/store/db

proc writeShot*(path: string; time: float64) =
  ## A shot gather of record 7 (source 1/99) at `time`: four traces, receivers 10/1 .. 10/4.
  var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
    numSamples: 40, time: time))
  for p in 1 .. 4:
    var k = initTraceKeys()
    k.record = 7
    k.channel = float64(p)
    (k.srcLine, k.srcPoint, k.srcIndex) = (1.0, 99.0, 1'i16)
    (k.rcvLine, k.rcvPoint, k.rcvIndex) = (10.0, float64(p), 1'i16)
    k.intervalUs = 2000
    k.component = 1
    k.sensorType = 1
    var data = newSeq[float32](40)
    for i in 0 ..< 40: data[i] = float32(sin(float64(i + p) * 0.7))
    w.writeTrace(k, data)
  doAssert w.close().len == 0, "file was not written: " & path

type TimeAsk = object
  path: string
  outp: ptr int64

proc readTime(ask: TimeAsk) {.thread.} =
  let s = openSession(ask.path)
  ask.outp[] = queryOfTrace(s.file, 0, s.file.index.keys[0]).timeUs.get

proc shotTime*(path: string): int64 =
  ## Off this thread: a door that follows another runs after the UI thread is marked.
  var got = 0'i64
  var th: Thread[TimeAsk]
  createThread(th, readTime, TimeAsk(path: path, outp: addr got))
  joinThread(th)
  got

proc writeSurvey*(dir: string): seq[string] =
  ## S, R and X for source 1/99 and receivers 10/1 .. 10/4, so the preview's gathers match.
  let header = SpsHeader(code: "00", description: "SPS format version num.", data: "SPS 2.1;")
  proc point(kind: SpsPointKind; line, pt, x, y: float64): SpsPoint =
    SpsPoint(kind: kind, line: line, point: pt, index: 1, code: "G1", easting: x,
      northing: y, dayOfYear: -1, hour: -1, minute: -1, second: -1)
  var s, r = SpsFile(headers: @[header])
  s.points.add point(pkSource, 1, 99, 500, 0)
  for p in 1 .. 4:
    r.points.add point(pkReceiver, 10, float64(p), float64(p) * 25, 100)
  var x = SpsFile(headers: @[header])
  x.relations.add SpsRelation(fieldRecord: 7, recordIncrement: 1, instrumentCode: '1',
    srcLine: 1, srcPoint: 99, srcIndex: 1, fromChannel: 1, toChannel: 4,
    channelIncrement: 1, rcvLine: 10, fromReceiver: 1, toReceiver: 4, rcvIndex: 1)
  result = @[dir / "door.s", dir / "door.r", dir / "door.x"]
  doAssert writeSps(s, result[0]).len == 0
  doAssert writeSps(r, result[1]).len == 0
  doAssert writeSps(x, result[2]).len == 0

proc seedShot*(path: string; time: int64; valid = 1) =
  ## A shot row, written as a shot log import leaves it: the store only writes traces onto
  ## a row that is already there. `valid` 0 is a void shot.
  let db = open(path, RecordsAppId, Migrations)
  let st = db.prepare("INSERT INTO job_source(time_utc_us, source_line, shot_point, " &
    "point_index, valid, status_text, status_known, source_type, source_id) " &
    "VALUES(?1, 1, 99, 1, ?2, '', 0, '', '')")
  st.bindInt(1, time)
  st.bindInt(2, valid)
  doAssert st.step() == false

proc storedSums*(path: string): tuple[traces, bins: int64] =
  ## The traces of the stored shots and the stored fold, summed.
  let db = open(path, RecordsAppId, Migrations, dmReadOnly)
  let traces = db.prepare("SELECT COALESCE(SUM(traces), 0) FROM job_source")
  doAssert traces.step()
  result.traces = traces.columnInt(0)
  let bins = db.prepare("SELECT COALESCE(SUM(fold), 0) FROM job_bin")
  doAssert bins.step()
  result.bins = bins.columnInt(0)
