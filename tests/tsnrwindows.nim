## The signal-to-noise ratio of each trace about the record's first-break model time
## (`core/snrwindows`, measured at the end of `breaksOfRecord`): a known ratio read within 1 dB,
## noise alone read as 0 dB, a trace with no room before its break, killed and dead traces with
## no number and the reason, one value for an unrotated node's components, the record's median,
## and the same values whichever of the overlay, the record's check or the folder scan picks.
##
## The fullest node rule measured 32 rows with all crosslines dead. Dropping the axis or
## count check accepted a duplicate inline or four rows. Rejecting one flat axis lost the
## node's value, omitting the zero-total check lost its reason. Checking the whole chunk
## rejected a NaN outside both windows. Omitting the finite reference row gave "no room".
## Returning early when both times were absent hid row 5's reason and the median.
## Using the displayed fit for SNR gave "pick choice moved SNR".
## Removing the late read checks separately lost an unreadable row, kept picks after a cut
## or read again after a cut during the smoothed SNR pass for As recorded picks.
## Leaving that smoothed pass out of the progress total gave "as recorded: progress (2050, 2050)
## then (1537, 2050)" on a record of three chunks.
## Giving an incomplete node the reason of a component not measured gave "missing crosslines
## measured 0" (rows 9 and 11 said "another component of its node is not measured").
## Seen to fail: with the estimator `seExcess`, "noise alone: median -12.0 dB, expected 0 (not
## +3)"; with the reference 300 ms before the model time, "strong traces: median 16.2 dB, expected
## 20.0"; with the pick as the reference, "trace 14: no room before the first break" (a trace
## without a pick has a value); without the no-room reason, "trace 1: constant samples before the
## first break"; without the killed reason, "killed trace 5 measured: nan no first-break model
## time"; without the dead reason, "dead trace 7: no first-break model time"; without the check
## for samples that are not numbers, "trace 10: no room after the first break"; with every row its
## own unit, "node 0: 11.2 15.7 14.9"; without the whole-node check, "trace 1:  nan" (no reason);
## without the incomplete-node check, "node 2 with a dead component: 17.1"; without the
## no-station reason, "a geophone of no known station: 19.4"; with the measurement skipped when
## a pool is shared, "the scan's value of trace 0 differs: nan against 11.2"; with the readout's
## words left out, "SNR not measured: no room before the first break" not in the readout.
## With the default dB floor, the quiet and silent traces both read -40 dB and both counted
## in the median. Without the zero-signal check the silent trace read -inf dB.
## The axis-only rule rejected three unnamed components with distinct ordinals.
## Counting dead rows or ordinal zero rejected a complete unnamed node. Ignoring the trace code
## or sensor type accepted a different kind of trace. Using the unnamed branch for all nodes
## mislabeled missing crosslines. Restricting it to three rows mislabeled two unnamed traces.
## Dropping the station count accepted four traces, dropping distinct ordinals accepted a
## duplicate, and dropping the record count accepted four record ordinals.
## Each measured unit is carried once (`carriesOf`): with every component of a named node
## carrying, "carried: @[scNode, scNode, scNode, ...]"; with an unnamed node carried by its
## ordinal 1 alone, "carried: @[..., scNone, scNode, scNone, ...]" (its first copy, ordinal 3,
## is the one the job keeps).
## Taking the first measured value as the median failed on unordered trace values.

import std/[algorithm, assertions, json, math, os, random, strutils]
import parseSEG
from parseSEG/model/traceindex import mindex
import processSEG/core/[pool, types]
import processSEG/qc/[exclusion, snr]
import processSEG/synth
import viewSEG/core/[firstbreakjobs, firstbreaks, mapkinds, snrwindows]
import viewSEG/core/state
from viewSEG/core/edits import FileEdits
from viewSEG/remote/agenttables import Page, PickColumns, PickContext, picksTable
from viewSEG/core/cutfile import cutWords
from viewSEG/core/filesystem import FsOp, foMapped, setFsHook
import utils/[fixtures, noisefiles, waiting]

const
  Count = 48
  Samples = 1000
  Dt = 2.0
  Sigma = 0.1    ## the noise's standard deviation
  SignalHz = 25.0
  Strong = 100.0 ## signal over noise of the strong traces (20 dB)
  Weak = 1.0     ## of the weak traces (0 dB): (signal + noise) / noise reads 3.0 dB
  LateT0 = 1     ## its samples start at `LateStartMs`: no room before its break
  LateStartMs = 60.0
  Dead = 7       ## dead in the headers
  NanTrace = 10  ## row for a non-finite sample at column `nanAt`
  Quiet = 38
  Silent = 41

type
  Kind = enum kStrong, kWeak, kNoise
  Fault = enum fNone, fDeadAxis, fRepeatAxis, fExtraAxis, fFlatAxis, fFlatNode, fQuietAfter

func kindOf(i: int): Kind = Kind(i mod 3)

func offsetOf(i: int; count = Count): float64 =
  ## The offset of trace `i` of `count`: any count spans the offsets of `Count` traces.
  100.0 + 50.0 * float64(i * Count) / float64(count)

func arrivalMs(x: float64): float64 = 20.0 + 0.4 * x

proc snrShot(fx: Fixtures; name: string; nodes = false; stations = true;
    nanAt = -1; fault = fNone; count = Count): string =
  ## `count` traces of white noise (`Sigma`), with a sine of `SignalHz` from the first break on:
  ## every third trace strong, the next weak, the next noise alone. With `nodes`, every three
  ## traces are an unrotated node's vertical, crossline and inline components at one station,
  ## whose coordinates are in the headers when `stations`.
  result = fx.dir / name
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 signal-to-noise test"]))
  var buf = newSeq[float32](Samples)
  for i in 0 ..< count:
    var k = initTraceKeys()
    (k.record, k.channel, k.intervalUs, k.status) = (1.0, float64(i + 1), Dt * 1000, tsLive)
    k.t0Ms = if i == LateT0: LateStartMs else: 0.0
    k.offset = offsetOf(i, count)
    if nodes:
      k.traceCode = int16(12 + i mod 3)
      k.offset = offsetOf(i - i mod 3)
      if fault == fExtraAxis and i == 13: k.offset = offsetOf(9)
      if stations:
        (k.srcX, k.srcY, k.rcvX, k.rcvY) = (1000.0, 500.0, 1000.0 + k.offset, 500.0)
    if fault == fRepeatAxis and i == 10: k.traceCode = 14
    if i == Dead or (fault == fDeadAxis and i mod 3 == 1): k.status = tsDead
    let ratio = case kindOf(i)
      of kStrong: Strong
      of kWeak: Weak
      of kNoise: 0.0
    let amp = Sigma * sqrt(2 * ratio)
    let at = arrivalMs(k.offset)
    for j in 0 ..< Samples:
      let t = k.t0Ms + float64(j) * Dt
      buf[j] = if t >= at: float32(amp * sin(2 * PI * SignalHz * (t - at) / 1000)) else: 0
    buf.addNoise(Sigma, int64(i + 1))
    if fault == fQuietAfter and i in [Quiet, Silent]:
      # Change amplitude inside the gap so a small error in the fit misses both windows.
      let after = if i == Quiet: 1e-4'f32 else: 0'f32
      for j in 0..<Samples:
        let magnitude = if j < int((at - 10) / Dt): 1'f32 else: after
        buf[j] = if j mod 2 == 0: magnitude else: -magnitude
    if nanAt >= 0 and i == NanTrace: buf[nanAt] = NaN
    if (fault == fFlatAxis and i == 10) or (fault == fFlatNode and i in 9..11):
      for j in 0 ..< int(at / Dt): buf[j] = 0
    w.writeTrace(k, buf)
  let log = w.close()
  doAssert log.len == 0, $log

proc breaksOf(path: string; killed: openArray[int] = []): FirstBreaks =
  var f = openSeismic(path, keys = true)
  result = breaksOfRecord(addr f, path, 0 ..< f.len, killed)
  f.close()

func medianOf(b: FirstBreaks; kind: Kind): float64 =
  var xs: seq[float64] = @[]
  for i in 0 ..< Count:
    if kindOf(i) == kind and not b.snrDb[i].isNaN: xs.add b.snrDb[i]
  snrSummary(xs).medianDb

func same(a, b: float64): bool = (a.isNaN and b.isNaN) or a == b

proc setFilters(st: var AppState; filters: set[MapFilter]) =
  var s = st.settings
  s.map.filters = filters
  st.apply Command(kind: ckSettings, settings: s)

proc shownBreaks(path: string; overlay: bool; basis = pbSmoothed): FirstBreaks =
  ## The first breaks the state keeps for `path`: picked by the overlay's job, or by the
  ## record's check (the map's noise filters) with the overlay off.
  var st = initAppState()
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
    st.jobs.active.len == 0)
  var d = st.panel(MainPanel).layers[0].display
  d.firstBreaks = overlay
  d.breakPickOn = basis
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
  if not overlay:
    st.setFilters({mfNoisy, mfWeak, mfLouder, mfNotJudged, mfBreakOffModel})
  doAssert st.settle(st.firstBreaks.len == 1 and st.firstBreaks[0].state == bkDone and
    st.jobs.active.len == 0), "no first breaks were kept"
  result = st.firstBreaks[0]
  st.shutdown()

when not defined(windows):
  var mappedReads {.threadvar.}: int

  proc countReads(op: FsOp; path: string) =
    if op == foMapped: inc mappedReads

proc main*() =
  block recordMedian:
    var rng = initRand(2048)
    for n in [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 1000]:
      var values = newSeq[float64](n)
      for x in values.mitems: x = float64(rng.rand(-5..5))
      for missing in [false, true]:
        if missing:
          for i in countup(0, values.high, 3): values[i] = NaN
        let original = values
        var measured: seq[float64] = @[]
        for x in values:
          if not x.isNaN: measured.add x
        let s = snrSummary(values)
        doAssert s.traces == n and s.measured == measured.len
        if measured.len == 0:
          doAssert s.medianDb.isNaN
        else:
          measured.sort()
          let m = measured.len div 2
          let expected = if measured.len mod 2 == 1: measured[m]
                         else: (measured[m - 1] + measured[m]) / 2
          doAssert s.medianDb == expected, "wrong record median"
        for i, x in original:
          doAssert values[i] == x or (values[i].isNaN and x.isNaN), "trace order changed"

  block aKnownRatioAndNoiseAlone:
    withFixtures fx:
      let b = breaksOf(fx.snrShot("known.sgy"))
      doAssert b.hasModel and b.snrGapMs in 20.0 .. 100.0, "gap " & $b.snrGapMs
      let strong = 10 * log10(1 + Strong)
      let weak = 10 * log10(1 + Weak)
      let (ms, mw, mn) = (b.medianOf(kStrong), b.medianOf(kWeak), b.medianOf(kNoise))
      doAssert abs(mn) <= 1, "noise alone: median " & $mn & " dB, expected 0 (not +3)"
      doAssert abs(ms - strong) <= 1, "strong traces: median " & $ms & " dB, expected " & $strong
      doAssert abs(mw - weak) <= 1, "weak traces: median " & $mw & " dB, expected " & $weak
      for i in 0 ..< Count:
        if i notin [LateT0, Dead]:
          doAssert not b.snrDb[i].isNaN, "trace " & $i & ": " & $b.snrWhy[i]
          doAssert b.snrWhy[i] == snMeasured
      doAssert b.snr.measured == Count - 2 and b.snr.traces == Count, $b.snr
      doAssert b.snr.medianDb == snrSummary(b.snrDb).medianDb
      let say = b.readoutText(0)
      doAssert "SNR " in say and ("record median SNR" & ' ') in say and
        ($(Count - 2) & " of " & $Count & " measured") in say, say

  block quietAndSilentAfterTheBreak:
    withFixtures fx:
      let b = breaksOf(fx.snrShot("quiet.sgy", fault = fQuietAfter))
      var measured: seq[float64] = @[]
      for i, db in b.snrDb:
        if i notin [LateT0, Dead, Silent]: measured.add db
      let median = snrSummary(measured).medianDb
      const Reason = "constant samples after the first break"
      doAssert abs(b.snrDb[Quiet] + 80) <= 1 and b.snrWhy[Quiet] == snMeasured and
        b.snrDb[Silent].isNaN and $b.snrWhy[Silent] == Reason and
        b.snr.measured == measured.len and b.snr.medianDb == median,
        "quiet " & $b.snrDb[Quiet] & ", silent " & snrText(b.snrDb[Silent], b.snrWhy[Silent]) &
        ", " & $b.snr & ", expected median " & $median
      doAssert ("SNR not measured: " & Reason) in b.readoutText(Silent)
      let table = picksTable(b, [], FileEdits(), PickContext(dtMs: Dt), "all", Page(limit: Count))
      let rows = table["rows"]
      let column = PickColumns.find("snrDb")
      doAssert rows[Quiet][column].getFloat == b.snrDb[Quiet]
      doAssert rows[Silent][column].kind == JNull and
        ("no SNR: " & Reason) in rows[Silent][PickColumns.find("why")].getStr
      doAssert Reason in table["nulls"]["snrDb"].getStr

  block noRoomBeforeTheBreak:
    withFixtures fx:
      let b = breaksOf(fx.snrShot("late.sgy"))
      doAssert b.snrDb[LateT0].isNaN and b.snrWhy[LateT0] == snNoRoom,
        "trace " & $LateT0 & ": " & $b.snrWhy[LateT0] & " " & $b.snrDb[LateT0]
      doAssert "SNR not measured: no room before the first break" in b.readoutText(LateT0),
        b.readoutText(LateT0)

  block killedAndDeadHaveNoNumber:
    withFixtures fx:
      let b = breaksOf(fx.snrShot("killed.sgy"), [5])
      doAssert b.snrDb[5].isNaN and b.snrWhy[5] == snKilled,
        "killed trace 5 measured: " & $b.snrDb[5] & " " & $b.snrWhy[5]
      doAssert b.snrDb[Dead].isNaN and b.snrWhy[Dead] == snDead,
        "dead trace " & $Dead & ": " & $b.snrWhy[Dead]
      doAssert b.snr.measured == Count - 3, $b.snr
      doAssert snrText(b.snrDb[5], b.snrWhy[5]) == "SNR not measured: killed"
      doAssert "missing" notin snrText(NaN, snDead)

      for i in [5, Dead]:
        doAssert b.pickMs[i].isNaN and b.modelMs[i].isNaN
        let words = b.readoutText(i)
        doAssert snrText(NaN, b.snrWhy[i]) in words and b.snr.summaryWords in words,
          "no SNR readout for row " & $i
      doAssert b.readoutText(-1) == "" and b.readoutText(Count) == ""

  block samplesThatAreNotNumbers:
    withFixtures fx:
      let b = breaksOf(fx.snrShot("nan.sgy", nanAt = 300))
      doAssert b.snrDb[NanTrace].isNaN and b.snrWhy[NanTrace] == snNotFinite,
        "trace " & $NanTrace & ": " & $b.snrWhy[NanTrace]
      doAssert b.snrWhy[NanTrace + 1] == snMeasured, "only the trace with the NaN"

  block eachNodeNeedsAllThreeAxes:
    withFixtures fx:
      let dead = breaksOf(fx.snrShot("axis.sgy", nodes = true, fault = fDeadAxis))
      doAssert dead.hasModel and dead.snrWhy[10] == snDead
      doAssert dead.snr.measured == 0 and dead.snrWhy[9] == snNodeAxes and
        dead.snrWhy[11] == snNodeAxes, "missing crosslines measured " & $dead.snr.measured
      let repeated = breaksOf(fx.snrShot("repeat.sgy", nodes = true, fault = fRepeatAxis))
      for i in 9..11:
        doAssert repeated.snrDb[i].isNaN and repeated.snrWhy[i] == snNodeAxes,
          "duplicate inline measured"

      let extra = breaksOf(fx.snrShot("extra.sgy", nodes = true, fault = fExtraAxis))
      doAssert extra.snrWhy[9] == snNodeAxes, "four axes measured: " & $extra.snrWhy[9]

  block unnamedNodesNeedThreeDistinctLiveOrdinals:
    proc stationReason(ordinals: openArray[uint8]; extraOrdinal = 0'u8; extraStatus = tsLive;
        traceCode = 1'i16; sensorType = 0'u8): SnrReason {.nimcall.} =
      var keys: seq[TraceKeys] = @[]
      var k = initTraceKeys()
      (k.status, k.traceCode, k.rcvPoint) = (tsLive, 1'i16, 1.0)
      for ordinal in ordinals:
        k.component = ordinal
        keys.add k
      (keys[0].traceCode, keys[0].sensorType) = (traceCode, sensorType)
      k.rcvPoint = 2
      for ordinal in [1'u8, 2, 3]:
        k.component = ordinal
        keys.add k
      (k.rcvPoint, k.component, k.status) = (3.0, extraOrdinal, extraStatus)
      keys.add k
      let counts = newSeq[int](keys.len)
      let meta = initChunkMeta(rowsOf(keys, counts), Dt)
      var roles = newSeq[TraceRole](keys.len)
      traceRolesInto(meta, gdCommonSource, [], roles)
      result = incompleteOf(unitsOf(roles), roles, keys)[0]

    doAssert stationReason([1'u8, 2, 3]) == snMeasured, "three unnamed components rejected"
    doAssert stationReason([1'u8, 2]) == snNodeUnnamed, "two ordinals lost the unnamed reason"
    doAssert stationReason([1'u8, 2, 2]) == snNodeUnnamed, "duplicate unnamed ordinal measured"
    doAssert stationReason([1'u8, 2, 3, 1]) == snNodeUnnamed, "four unnamed traces measured"
    doAssert stationReason([1'u8, 2, 3], 4) == snNodeUnnamed, "four record ordinals measured"
    doAssert stationReason([1'u8, 2, 3], 4, tsDead) == snMeasured, "dead ordinal counted"
    doAssert stationReason([1'u8, 2, 3], traceCode = 10) == snNodeUnnamed,
      "other trace code measured as unnamed"
    doAssert stationReason([1'u8, 2, 3], sensorType = 9) == snNodeUnnamed,
      "other sensor type measured as unnamed"

  block noiseIsSummedAcrossTheNode:
    withFixtures fx:
      let one = breaksOf(fx.snrShot("one.sgy", nodes = true, fault = fFlatAxis))
      for i in 9..11:
        doAssert abs(one.snrDb[i] - 16.74) < 0.1 and one.snrDb[i] == one.snrDb[9] and
          one.snrWhy[i] == snMeasured, "one flat axis gave " & $one.snrDb[i]
      let all = breaksOf(fx.snrShot("all.sgy", nodes = true, fault = fFlatNode))
      for i in 9..11:
        doAssert all.snrDb[i].isNaN and all.snrWhy[i] == snFlat, "flat node lost reason"

  block onlyTheRowsOwnWindowsCount:
    withFixtures fx:
      let b = breaksOf(fx.snrShot("outside.sgy", nanAt = 700))
      doAssert b.modelMs[NanTrace] + SnrSignalMs < 700 * Dt
      doAssert abs(b.snrDb[NanTrace] - 3.12) < 0.1 and b.snrWhy[NanTrace] == snMeasured,
        "outside NaN gave " & $b.snrDb[NanTrace]

  block anUnrotatedNodeHasOneValue:
    withFixtures fx:
      let path = fx.noisyShot("nodes.sgy", comps = 3)
      let b = breaksOf(path)
      doAssert b.hasModel
      var nodes = 0
      for node in 0 ..< NoisyTraces div 3:
        let (a, c, d) = (b.snrDb[3 * node], b.snrDb[3 * node + 1], b.snrDb[3 * node + 2])
        if not a.isNaN:
          inc nodes
          doAssert a == c and a == d, "node " & $node & ": " & $a & " " & $c & " " & $d
      doAssert nodes >= NoisyTraces div 6, "nodes measured: " & $nodes
      # a component killed: the node has no value
      let k = breaksOf(path, [7])
      doAssert k.snrWhy[7] == snKilled
      for r in [6, 8]:
        doAssert k.snrDb[r].isNaN and k.snrWhy[r] == snNodePart,
          "node 2 with a killed component: " & $k.snrDb[r] & " " & $k.snrWhy[r]
      # a component dead in the headers: still one of its node's, which has no value
      let d = breaksOf(fx.snrShot("deadnode.sgy", nodes = true))
      doAssert d.hasModel and d.fittedFrom == "the vertical traces", d.fittedFrom
      doAssert d.snrWhy[Dead] == snDead
      for r in [6, 8]:
        doAssert d.snrDb[r].isNaN and d.snrWhy[r] == snNodeAxes,
          "node 2 with a dead component: " & $d.snrDb[r] & " " & $d.snrWhy[r]
      doAssert not d.snrDb[9].isNaN and d.snrDb[9] == d.snrDb[10] and d.snrDb[9] == d.snrDb[11],
        "node 3: " & $d.snrDb[9] & " " & $d.snrDb[10] & " " & $d.snrDb[11]
      # no station to tell the nodes apart: no geophone is measured alone
      let u = breaksOf(fx.snrShot("nostation.sgy", nodes = true, stations = false))
      doAssert u.hasModel
      for r in [9, 10, 11]:
        doAssert u.snrDb[r].isNaN and u.snrWhy[r] == snNoStation,
          "a geophone of no known station: " & $u.snrDb[r] & " " & $u.snrWhy[r]

  block everyCallerGetsTheSameValue:
    withFixtures fx:
      let path = fx.noisyShot("callers.sgy")
      let overlay = shownBreaks(path, overlay = true)
      let check = shownBreaks(path, overlay = false)
      # the folder scan's call: its own pool shared by the records it judges
      var f = openSeismic(path, keys = true)
      var workers = newProcessPool(2)
      let scan = breaksOfRecord(addr f, path, 0 ..< f.len, [],
        proc (done, total: int): bool = true, shared = addr workers)

      f.close()
      doAssert overlay.snr.measured > NoisyTraces div 2, $overlay.snr
      for i in 0 ..< NoisyTraces:
        doAssert same(check.snrDb[i], overlay.snrDb[i]) and check.snrWhy[i] == overlay.snrWhy[i],
          "the check's value of trace " & $i & " differs: " & $check.snrDb[i] & " against " &
          $overlay.snrDb[i]
        doAssert same(scan.snrDb[i], overlay.snrDb[i]) and scan.snrWhy[i] == overlay.snrWhy[i],
          "the scan's value of trace " & $i & " differs: " & $scan.snrDb[i] & " against " &
          $overlay.snrDb[i]

  block oneReferenceForBothPickChoices:
    withFixtures fx:
      let path = fx.snrShot("basis.sgy")
      var f = openSeismic(path, keys = true)
      var workers = newProcessPool(2)
      let scan = breaksOfRecord(addr f, path, 0 ..< f.len, [], shared = addr workers)
      f.close()
      for overlay in [true, false]:
        let raw = shownBreaks(path, overlay, pbAsRecorded)
        doAssert raw.pickedOn == pbAsRecorded and scan.pickedOn == pbSmoothed
        doAssert raw.snr == scan.snr and raw.snrGapMs == scan.snrGapMs, "pick choice moved SNR"
        for i in 0 ..< Count:
          doAssert same(raw.snrDb[i], scan.snrDb[i]) and raw.snrWhy[i] == scan.snrWhy[i],
            "pick choice moved row " & $i

  block progressNeverGoesBack:
    # As recorded picks take one more, smoothed, pass for the reference: it is counted
    withFixtures fx:
      let path = fx.snrShot("progress.sgy", count = 2 * BreakChunk + 1) # three chunks
      var f = openSeismic(path, keys = true)
      defer: f.close()
      for basis in [pbSmoothed, pbAsRecorded]:
        var calls: seq[(int, int)] = @[]
        proc record(done, total: int): bool =
          calls.add (done, total)
          result = true
        let b = breaksOfRecord(addr f, path, 0 ..< f.len, [], record, pick = basis)
        doAssert b.twoPass and b.snr.measured > 0 and calls.len > 0
        for c in 1 ..< calls.len:
          doAssert calls[c][1] == calls[0][1] and calls[c][0] >= calls[c - 1][0] and
            calls[c][0] <= calls[c][1], $basis & ": progress " & $calls[c - 1] & " then " &
            $calls[c]

  block unreadableOnlyDuringSnr:
    withFixtures fx:
      let path = fx.snrShot("late-row.sgy")
      var f = openSeismic(path, keys = true)
      defer: f.close()
      let file = addr f
      # Give just one row an undecodable codec after both pick passes.
      var injected = false
      proc failRow(done, total: int): bool =
        if done == total and not injected:
          file[].mindex.codecs.add TraceCodec(kind: skSegy)
          file[].mindex.entries[10].record = uint32(file[].index.codecs.high)
          injected = true
        result = true
      let b = breaksOfRecord(file, path, 0 ..< f.len, [], failRow)
      doAssert injected and b.state == bkDone and b.twoPass and b.skipped[10] == srNone
      doAssert b.snrWhy[10] == snUnreadable and b.snrDb[10].isNaN, "lost unreadable row"
      doAssert b.snrWhy[9] == snMeasured and b.snrWhy[11] == snMeasured

  when not defined(windows): # Windows will not shrink a mapped file.
    block cutAfterBothPickPasses:
      withFixtures fx:
        for basis in [pbSmoothed, pbAsRecorded]:
          let path = fx.snrShot("late-cut.sgy")
          var f = openSeismic(path, keys = true)
          defer: f.close()
          let prefix = readFile(path)[0 ..< int(f.traceEntry(10).offset)]
          var cut = false
          proc cutFile(done, total: int): bool =
            if done == 2 * f.len and not cut: # after the second pick pass
              writeFile(path, prefix)
              cut = true
            result = true
          mappedReads = 0
          setFsHook(countReads)
          defer: setFsHook(nil)
          let b = breaksOfRecord(addr f, path, 0 ..< f.len, [], cutFile, pick = basis)
          doAssert cut and b.twoPass
          doAssert b.state == bkFailed and b.picked == 0, "kept picks after cut"
          doAssert cutWords(false) in b.why and path.extractFilename in b.why, b.why
          doAssert mappedReads == 3, "read again after cut"

  block eachUnitIsCarriedOnce:
    # a station's mean counts each measured unit once (`carriesOf`): a named node by its
    # vertical alone, whatever order its axes come in; every component of an unnamed node,
    # since the job keeps the one copy of their shared component whichever ordinal is first;
    # a hydrophone and each rotated axis their own
    var keys: seq[TraceKeys] = @[]
    var rotated: seq[bool] = @[]
    proc add(keys: var seq[TraceKeys]; rotated: var seq[bool]; point: float64; code: int16;
        ordinal: uint8; turned = false) {.nimcall.} =
      var k = initTraceKeys()
      (k.status, k.traceCode, k.component, k.rcvPoint) = (tsLive, code, ordinal, point)
      keys.add k
      rotated.add turned
    for code in [14'i16, 12, 13]: keys.add(rotated, 1, code, uint8(code))
    for ordinal in [3'u8, 1, 2]: keys.add(rotated, 2, 1, ordinal)
    keys.add(rotated, 3, 11, 11)
    for code in [12'i16, 13, 14]: keys.add(rotated, 4, code, uint8(code), turned = true)
    let meta = initChunkMeta(rowsOf(keys, newSeq[int](keys.len)), Dt)
    var roles = newSeq[TraceRole](keys.len)
    traceRolesInto(meta, gdCommonSource, rotated, roles)
    let carries = carriesOf(unitsOf(roles), roles, keys)
    doAssert carries == @[scNone, scNode, scNone, scNode, scNode, scNode, scOwn, scOwn, scOwn,
      scOwn], "carried: " & $carries
    # a record's measured nodes: only the vertical of each carries its value
    withFixtures fx:
      let b = breaksOf(fx.snrShot("carried.sgy", nodes = true))
      var nodes = 0
      for node in 0 ..< Count div 3:
        let rows = [3 * node, 3 * node + 1, 3 * node + 2]
        if not b.snrDb[rows[0]].isNaN:
          inc nodes
          doAssert [b.snrCarry[rows[0]], b.snrCarry[rows[1]], b.snrCarry[rows[2]]] ==
            [scNode, scNone, scNone], "node " & $node & " carried " & $b.snrCarry[rows[0]] &
            " " & $b.snrCarry[rows[1]] & " " & $b.snrCarry[rows[2]]
        else:
          for r in rows:
            doAssert b.snrCarry[r] == scNone, "unmeasured row " & $r & " carried"
      doAssert nodes >= Count div 6, "nodes measured: " & $nodes
      let single = breaksOf(fx.snrShot("single.sgy"))
      for i in 0 ..< Count:
        doAssert (single.snrCarry[i] == scOwn) == not single.snrDb[i].isNaN,
          "trace " & $i & ": " & $single.snrDb[i] & " carried " & $single.snrCarry[i]

  block theWindowsAndTheirWords:
    let p = snrParams(40)
    doAssert p.signalStartMs == 0 and p.signalEndMs == SnrSignalMs and
      p.noiseStartMs == -540 and p.noiseEndMs == -40 and p.estimator == seRatio
    doAssert readSpan(1000, 0, 2, 40, 1000) == 229 .. 751
    doAssert readSpan(NaN, 0, 2, 40, 1000).len == 0
    doAssert readSpan(5000, 0, 2, 40, 1000).len == 0, "a model past the trace's end"
    doAssert reasonOf(WindowPowers(signal: 1, noise: NaN)) == snNoRoom
    doAssert reasonOf(WindowPowers(signal: NaN, noise: 1)) == snNoRoomAfter
    doAssert reasonOf(WindowPowers(signal: 1, noise: 0)) == snMeasured
    doAssert reasonOf(WindowPowers(signal: 1, noise: 1)) == snMeasured
    let s = snrSummary([1.0, NaN, 3.0, 10.0, 2.0])
    doAssert s.medianDb == 2.5 and s.measured == 4 and s.traces == 5, $s
    doAssert s.summaryWords == "record median SNR 2.5 dB, 4 of 5 measured", s.summaryWords
    doAssert snrSummary([NaN]).summaryWords == "no trace of the record measured for SNR"

when isMainModule:
  main()
