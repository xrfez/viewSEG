## The status bar's readout: each default field formatted from a pick of a
## known trace, every field blank (not "NaN", not 0) when its keys are not
## known, when no trace is under the cursor and when the cursor is off the
## plot; half-known pairs, zoomed-out amplitudes, the UTC times, and the
## number formats. The raw amplitude, off by default: turned on, the tiles
## carry the file's own samples, before polarity, edits and gain, and the
## readout reads them (`rawAmplitude`).
##
## Seen to fail: with `numberText` also exported from `references` (and so from
## `state`), this file did not compile ("ambiguous call; both readout.numberText
## and references.numberText"); with `numberText` printing NaN, `otherFields`
## showed "nan"
## for an unknown inline number; with `pair` dropping the known half,
## `halfKnownPairs` read "" for a point alone; with the times shown in local
## time (run with TZ=Asia/Tokyo), `defaultFields` read 20:33:20.123; with
## the raw samples cut after `prepare` (the processed ones), `rawAmplitude`
## found "the raw sample of trace 3 at 100 is -3.296956, the file's
## -0.98078525" (after AGC); with `shotTime` giving the keys' own time, "sample 0 reads
## 2026-03-01 00:00:00.500"; with no time given where `timeZeroOfRecord` has none,
## `defaultFields` read an empty shot time; with no read again
## when the field is turned on, "no raw samples in the tile". With `Pick.laterMs` left 0,
## `rowsCountFromTheirOwnStart` read "shot.sgd: the auxiliary row's sample 0 reads
## 2026-03-01 00:00:00.002"; with the milliseconds cut, `millisecondsAreRounded` read
## "2026-03-01 00:00:00.000 for 1 ms".

## Without the per-trace session starts, trace 6 read the same midnight as trace 1.
## With `takeOwnStarts` naming no trace, or `newSession` not keeping them, "segment 1 has no
## start of its own"; with `hasOwnStart` not asking a view's raw file, "a correlated view lost
## the raw file's starts"; with the caption always "shot", `segmentedReadout` failed.
## Without carrying the source indices into an in-memory copy, `correlatedReadout`
## reads "shot" for trace 1, which has a start of its own.

import std/[assertions, json, math, os, sequtils, strutils]
import parseSEG
import viewSEG/core/[pick, readout, session, state, zoom]
from viewSEG/core/correlateread import initCorrelateView
from viewSEG/core/filejobs import openSession
from viewSEG/core/references import StoredReference
from viewSEG/core/shotlog import toPosixSeconds
from viewSEG/core/vendormaps import publishVendors
from viewSEG/remote/agenttables import geometryPart, Page, TableAsk
from utils/kindfiles import clockRegistry, clockStart, writeClockRecording
import utils/[fixtures, shotclocks, waiting, tilefixtures]

proc knownPick(): Pick =
  ## The cursor at 1284 ms over trace 13 (index 12) of shot 11.
  result = noPick()
  result.inside = true
  result.at = DataPoint(x: 12.2, tMs: 1284)
  result.sample = 642
  result.found = true
  result.position = 12
  result.trace = 12
  result.amplitude = 0.041234567
  result.keys.channel = 13
  result.keys.rcvLine = 100
  result.keys.rcvPoint = 113
  result.keys.srcLine = 1
  result.keys.srcPoint = 1001.5
  result.keys.record = 11
  result.keys.offset = 312.5
  result.keys.time = 1478000000.123456 # 2016-11-01 11:33:20.123 UTC
  result.keys.ensemble = 2050
  result.keys.inline = NaN
  result.keys.srcX = 500_137.5
  result.keys.srcY = 6_000_000
  result.keys.rcvZ = 101.25
  result.keys.component = 2
  result.keys.status = tsLive

proc main*() =

  block segmentedReadout:
    withFixtures fx:
      let path = fx.dir / "continuous.sgd"
      writeClockRecording(path, toSeq(0..<6).mapIt(clockStart(it)))
      publishVendors(clockRegistry(fx.dir / "maps"))
      defer: publishVendors(VendorRegistry())
      let s = openSession(path)
      defer: discard s.close()
      for (i, expected) in [(0, "2026-03-01 00:00:00.000"), (5, "2026-03-01 00:00:00.400")]:
        var p = knownPick()
        p.keys = s.file.traceKeys(i)
        p.at.tMs = 0
        doAssert p.text(rfShotTime) == expected, "segment " & $(i + 1) & " shot time " &
          p.text(rfShotTime)
        doAssert p.text(rfCursorUtc) == expected, "segment " & $(i + 1) & " cursor UTC " &
          p.text(rfCursorUtc)
        doAssert s.hasOwnStart(i), "segment " & $(i + 1) & " has no start of its own"
      doAssert not s.hasOwnStart(-1) and not s.hasOwnStart(6), "a trace outside the file"
      let built = initCorrelateView(s.filePtr, [1'f32, -1], 2.0, [])
      doAssert built.refusal.len == 0, built.refusal
      let view = s.asCorrelatedView(built.view)
      defer: discard view.close()
      doAssert view.hasOwnStart(5), "a correlated view lost the raw file's starts"
      doAssert caption(rfShotTime, ownStart = true) == "start" and caption(rfShotTime) == "shot"

  block startUnread:
    # A trace without the field keeps the record's time, and a file whose map was not there
    # when it was opened keeps every header time: those are the shot's.
    withFixtures fx:
      let path = fx.dir / "continuous.sgd"
      writeClockRecording(path, [clockStart(0), clockStart(1), 0'i64, clockStart(3)])
      let plain = openSession(path)
      doAssert not (plain.hasOwnStart(0) or plain.hasOwnStart(3)), "a start with no map"
      discard plain.close()
      publishVendors(clockRegistry(fx.dir / "maps"))
      defer: publishVendors(VendorRegistry())
      let s = openSession(path)
      defer: discard s.close()
      doAssert s.hasOwnStart(1) and not s.hasOwnStart(2) and s.hasOwnStart(3),
        "the trace without the field"

  block rev3Shot:
    # A shot record whose traces time their first sample is not a continuous record.
    withFixtures fx:
      let path = fx.dir / "shot.sgd"
      var w = openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000, numSamples: 8))
      var k = initTraceKeys()
      (k.record, k.channel, k.status, k.t0Ms, k.intervalUs) = (1.0, 1.0, tsLive, -6.0, 2000.0)
      w.writeStamped(k, MidnightUs, newSeq[float32](8))
      doAssert w.close().len == 0
      let s = openSession(path)
      defer: discard s.close()
      doAssert s.file.traceKeys(0).timeOrigin == toFirstSample, "not a timed first sample"
      doAssert not s.hasOwnStart(0), "a shot's trace has a start of its own"

  block correlatedReadout:
    withFixtures fx:
      let path = fx.dir / "continuous.sgd"
      writeClockRecording(path, [clockStart(2), 0'i64, clockStart(5), clockStart(1),
        clockStart(3), clockStart(4)])
      publishVendors(clockRegistry(fx.dir / "maps"))
      defer: publishVendors(VendorRegistry())
      var st = initAppState()
      defer: st.shutdown()
      st.rememberFilesIn(fx.dir / "config")
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.settle(st.referencesLoaded)
      st.apply Command(kind: ckStoreReference, refStore: StoredReference(name: "sweep",
        trace: st.sessions[0].base, fromMs: 0, toMs: 16))
      doAssert st.settle(st.references.entries.len == 1), "the sweep was not stored"
      st.apply Command(kind: ckSelectReference, refId: st.references.entries[0].id)
      st.apply Command(kind: ckCorrelate, panel: MainPanel, correlate: true)
      template plotPanel: untyped = st.panel(MainPanel)
      doAssert st.settle(st.sessions.len == 2 and st.shownFile(st.findPanel(MainPanel)) == 1 and
        plotPanel.laidOut),
        "the correlated record was not shown"
      let copy = st.sessions[1]
      doAssert copy.openKind == okCorrelatedCopy
      for i, expected in ["start", "shot", "start", "start", "start", "start"]:
        let got = caption(rfShotTime, ownStart = copy.hasOwnStart(i))
        doAssert got == expected, "trace " & $(i + 1) & " reads " & got & ", expected " & expected

      st.apply Command(kind: ckSort, panel: MainPanel,
        order: @[SortKey(field: hfTrace, descending: true)])
      doAssert st.settle(plotPanel.shown == @[5, 4, 3, 2, 1, 0]),
        "the copy order was " & $plotPanel.shown
      var view = fitAll(plotPanel.layout, 640, 200)
      view.traces = Span(lo: 0.5, hi: 4.5)
      st.apply Command(kind: ckView, panel: MainPanel, view: view)
      doAssert plotPanel.view.traces == view.traces, "the visible subset was not applied"
      let k = st.findPanel(MainPanel)
      doAssert st.settle(st.tiles(k).len > 0 and
        st.tiles(k).lastTile.request == plotPanel.pending and
        plotPanel.pending.gen == plotPanel.requestGen), "no tile of the reordered copy"
      for (row, trace, expected) in [(3, 2, "start"), (4, 1, "shot")]:
        let p = pickAt(st.tiles(k), plotPanel.layout, DataPoint(x: float64(row),
          tMs: view.timeMs.lo))
        doAssert p.trace == trace, "the pick reads the wrong trace"
        doAssert caption(rfShotTime, ownStart = copy.hasOwnStart(p.trace)) == expected

  block numberCharsCountsTheText:
    # `numberChars` (the display header's column widths) is `numberText`'s
    # length, whole numbers counted without making the text.
    for v in [0.0, -0.0, 1, -1, 9, 10, -10, 99, 100, 12345, -98765, 1e14, -1e14 + 1,
        999999999999999.0, 1e15, 2e20, 0.5, -0.5, 0.004, -0.004, 0.005, 3.999, 112.45, -10963.41,
        10.1, 1e16 + 0.5,
        NaN, Inf, -Inf]:
      doAssert numberChars(v) == numberText(v).len, $v & ": " & $numberChars(v) & " for " &
        numberText(v).escape

  block defaultFields:
    let p = knownPick()
    var shown: seq[string]
    for f in DefaultReadout:
      shown.add caption(f) & " " & p.text(f)
    doAssert shown == @["t 1284.0 ms", "trace 13", "chan 13", "rcv 100 / 113",
      "src 1 / 1001.5", "FFID 11", "offset 312.5", "amp 0.04123",
      "shot 2016-11-01 11:33:20.123"], $shown
    doAssert DefaultReadout == [rfTime, rfTrace, rfChannel, rfReceiver, rfSource, rfRecord,
      rfOffset, rfAmplitude, rfShotTime]

  block otherFields:
    let p = knownPick()
    doAssert p.text(rfCursorUtc) == "2016-11-01 11:33:21.407"
    doAssert p.text(rfSample) == "643"
    doAssert p.text(rfEnsemble) == "2050" and p.text(rfInline) == ""
    doAssert p.text(rfSourceXY) == "500137.5, 6000000"
    doAssert p.text(rfReceiverXY) == "" and p.text(rfReceiverZ) == "101.25"
    doAssert p.text(rfComponent) == "2" and p.text(rfStatus) == "live"
    for f in ReadoutField:
      doAssert caption(f).len > 0 and ($f).len > 0

  block timesCountFromTheTimeZero:
    # A SEG-D Rev 3 recording whose Timestamps give the first samples' times: trace 1's is
    # 00:00:00.000 and its shot is 500 ms earlier; and the same traces as SEG-Y, whose
    # header time is the time zero. The same field values, by the plot's tiles and by an
    # agent's table.
    let dir = getTempDir() / ("viewseg-readout-" & $getCurrentProcessId())
    removeDir(dir)
    createDir(dir)
    defer: removeDir(dir)
    const FirstUs = 1_772_323_200_000_000'i64 # 2026-03-01T00:00:00 UTC
    for name in ["shot.sgd", "shot.sgy"]:
      let path = dir / name
      let segd = name == "shot.sgd"
      var w = if segd: openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
          numSamples: 100))
        else: openSeismicWriter(path, SegyOutputOptions(traceSorting: 1, measurementSystem: 1))
      for i in 0 .. 1:
        var k = initTraceKeys()
        (k.status, k.record, k.channel, k.intervalUs) = (tsLive, 1.0, float64(i + 1), 2000.0)
        (k.srcLine, k.srcPoint, k.rcvLine, k.rcvPoint) = (1.0, 2.0, 3.0, float64(4 + i))
        k.t0Ms = 500
        let us = FirstUs + int64(i) * 1_000_000 - (if segd: 0 else: 500_000)
        k.time = toPosixSeconds(us)
        k.noteRecordedTime(if segd: toFirstSample else: toRecordTimeZero, us)
        w.writeTrace(k, newSeq[float32](100), channelType = sctSeismic)
      discard w.close()
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      st.apply Command(kind: ckView, panel: MainPanel,
        view: fitAll(st.panel(MainPanel).layout, 640, 200))
      doAssert st.settle(st.tiles(0).len > 0 and st.tiles(0).lastTile.keys.len > 0), "no tile"
      doAssert st.sessions[0].filePtr[].index.keys[0].t0Ms == 500, name
      if segd:
        doAssert st.sessions[0].filePtr[].index.keys[0].timeOrigin == toFirstSample
      var p = pickAt(st.tiles(0), st.panel(MainPanel).layout, DataPoint(x: 0, tMs: 500))
      p.inside = true
      doAssert p.found and p.trace == 0 and p.sample == 0, name & ": " & $p.trace & " " & $p.sample
      doAssert p.text(rfCursorUtc) == "2026-03-01 00:00:00.000", name & ": sample 0 reads " &
        p.text(rfCursorUtc)
      doAssert p.text(rfShotTime) == "2026-02-28 23:59:59.500", name & ": the shot time reads " &
        p.text(rfShotTime)
      let t = st.geometryPart(TableAsk(panel: int(MainPanel), page: Page(limit: 10)))
      doAssert t["available"].getBool, $t
      let col = t["columns"].elems.mapIt(it.getStr).find("shotTime")
      doAssert t["rows"][0][col].getFloat == toPosixSeconds(FirstUs - 500_000),
        name & ": the agent's shotTime is " & $t["rows"][0][col]
    # keys whose time has no recorded origin (SEG-2) keep the headers' time
    doAssert knownPick().text(rfShotTime) == "2016-11-01 11:33:20.123"

  block rowsCountFromTheirOwnStart:
    # A seismic trace that starts at 2 ms and an auxiliary one at 6 ms, of one shot at
    # midnight. The plot draws both from 2 ms, so the auxiliary row's sample 0 lies at 2 ms
    # and was recorded at 6 ms.
    withFixtures fx:
      for name in ["shot.sgd", "shot.sgy"]:
        let path = fx.dir / name
        let segd = name == "shot.sgd"
        var w = if segd: openSeismicWriter(path, SegdOutputOptions(sampleIntervalUs: 2000,
            numSamples: 100))
          else: openSeismicWriter(path, SegyOutputOptions(traceSorting: 1,
            measurementSystem: 1))
        for i, delay in [2.0, 6.0]:
          var k = initTraceKeys()
          (k.record, k.channel, k.t0Ms, k.intervalUs) = (1.0, float64(i + 1), delay, 2000.0)
          (k.status, k.traceCode) = if i == 0: (tsLive, 1'i16) else: (tsAuxiliary, 6'i16)
          let set = if i == 0: sctSeismic else: sctOther
          if segd: w.writeStamped(k, MidnightUs, newSeq[float32](100), set)
          else:
            k.time = toPosixSeconds(MidnightUs)
            w.writeTrace(k, newSeq[float32](100), channelType = set)
        doAssert w.close().len == 0
        var st = initAppState()
        defer: st.shutdown()
        st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
        doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
        st.apply Command(kind: ckFilter, panel: MainPanel,
          filter: TraceFilter(seismic: true, auxiliary: true))
        doAssert st.settle(st.panel(MainPanel).laidOut and
          st.panel(MainPanel).layout.traces == 2), name & ": no auxiliary row"
        let layout = st.panel(MainPanel).layout
        doAssert layout.t0Ms == 2, name & ": the plot starts at " & $layout.t0Ms
        st.apply Command(kind: ckView, panel: MainPanel, view: fitAll(layout, 640, 200))
        doAssert st.settle(st.tiles(0).len > 0 and st.tiles(0).lastTile.keys.len == 2),
          name & ": no tile"
        for (row, what, utc) in [(0, "seismic", "2026-03-01 00:00:00.002"),
            (1, "auxiliary", "2026-03-01 00:00:00.006")]:
          var p = pickAt(st.tiles(0), layout, DataPoint(x: float64(row), tMs: 2))
          p.inside = true
          doAssert p.found and p.trace == row and p.sample == 0, name & ": " & $p.trace
          doAssert p.text(rfShotTime) == "2026-03-01 00:00:00.000", name & ": the " & what &
            " row's shot time reads " & p.text(rfShotTime)
          doAssert p.text(rfCursorUtc) == utc, name & ": the " & what &
            " row's sample 0 reads " & p.text(rfCursorUtc)

  block everyClock:
    # Keys as each kind of file gives them, on a plot drawn from 2 ms: the shot at midnight,
    # the cursor on the row's sample 0. An unknown start counts as zero.
    const Midnight = "2026-03-01 00:00:00.000"
    type Clock = object
      what: string
      origin: TimeOrigin
      t0Ms: float64
      shotUs: int64
      shot, first: string
    let clocks = [
      Clock(what: "SEG-D Rev 1 and 2.1, whole seconds", origin: toHeaderSeconds,
        t0Ms: 6, shot: Midnight, first: "2026-03-01 00:00:00.006"),
      Clock(what: "SEG-D Rev 3 time zero", origin: toRecordTimeZero, t0Ms: 6,
        shotUs: 4_000, shot: "2026-03-01 00:00:00.004", first: "2026-03-01 00:00:00.010"),
      Clock(what: "SEG-D Rev 3 Timestamp", origin: toFirstSample, t0Ms: 6,
        shot: Midnight, first: "2026-03-01 00:00:00.006"),
      Clock(what: "SEG-Y whole seconds", origin: toHeaderSeconds, t0Ms: 6,
        shot: Midnight, first: "2026-03-01 00:00:00.006"),
      Clock(what: "SEG-Y with a fraction", origin: toHeaderSubsec, t0Ms: -6,
        shotUs: 4_000, shot: "2026-03-01 00:00:00.004", first: "2026-02-28 23:59:59.998"),
      Clock(what: "SEG-Y, unknown start", origin: toHeaderSeconds, t0Ms: NaN,
        shot: Midnight, first: Midnight),
      Clock(what: "SEG-2", origin: toNone, t0Ms: 6, shot: Midnight,
        first: "2026-03-01 00:00:00.006")]
    let layout = PanelLayout(traces: 1, samples: 10, dtMs: 2, t0Ms: 2)
    proc over(k: TraceKeys): Pick =
      let request = ReadRequest(count: 1, stride: 1, samples: 10, decimation: 1)
      let tile = Tile(request: request, dtMs: 2, t0Ms: 2, columns: 10,
        data: newSeq[float32](10), traces: @[0], keys: @[k])
      result = pickAt([tile], layout, DataPoint(x: 0, tMs: 2))
      result.inside = true
    for c in clocks:
      var k = initTraceKeys()
      k.t0Ms = c.t0Ms
      let us = MidnightUs + c.shotUs +
        (if c.origin == toFirstSample: int64(c.t0Ms * 1000) else: 0)
      k.time = toPosixSeconds(us)
      if c.origin != toNone: k.noteRecordedTime(c.origin, us)
      let p = over(k)
      doAssert p.found and p.sample == 0, c.what
      doAssert p.text(rfShotTime) == c.shot, c.what & ": shot time " & p.text(rfShotTime)
      doAssert p.text(rfCursorUtc) == c.first, c.what & ": sample 0 " & p.text(rfCursorUtc)
    var untimed = initTraceKeys()
    untimed.t0Ms = 6
    let p = over(untimed)
    doAssert p.found and p.text(rfShotTime) == "" and p.text(rfCursorUtc) == ""

  block unknownKeysAreBlank:
    # a trace under the cursor whose headers give nothing
    var p = knownPick()
    p.keys = initTraceKeys()
    for f in ReadoutField:
      let s = p.text(f)
      doAssert "nan" notin s.toLowerAscii and "inf" notin s.toLowerAscii, $f & ": " & s
      if f notin {rfTime, rfSample, rfAmplitude, rfTrace}:
        doAssert s == "", $f & " shows " & s
    doAssert p.text(rfTime) == "1284.0 ms" and p.text(rfTrace) == "13"

  block noTraceUnderTheCursor:
    var p = noPick()
    p.inside = true
    p.at = DataPoint(x: 30, tMs: 500)
    p.sample = 250
    for f in ReadoutField:
      if f notin {rfTime, rfSample}:
        doAssert p.text(f) == "", $f & " shows " & p.text(f)
    doAssert p.text(rfTime) == "500.0 ms" and p.text(rfSample) == "251"
    # off the plot: everything blank
    var off = knownPick()
    off.inside = false
    for f in ReadoutField:
      doAssert off.text(f) == "", $f & " shows " & off.text(f)
    # off the record's samples, and a value not held
    var edge = knownPick()
    edge.sample = -1
    edge.amplitude = NaN
    doAssert edge.text(rfSample) == "" and edge.text(rfAmplitude) == ""

  block halfKnownPairs:
    var p = knownPick()
    p.keys.rcvLine = NaN
    doAssert p.text(rfReceiver) == "113"
    p.keys.rcvLine = 100
    p.keys.rcvPoint = NaN
    doAssert p.text(rfReceiver) == "100 / ?"
    p.keys.srcLine = NaN
    p.keys.srcPoint = NaN
    doAssert p.text(rfSource) == ""

  block zoomedOutAmplitude:
    var p = knownPick()
    p.binned = 4
    doAssert p.text(rfAmplitude) == "0.04123 (peak of 4)"

  block numberFormats:
    doAssert numberText(12) == "12" and numberText(-3) == "-3" and numberText(1001.5) == "1001.5"
    doAssert numberText(0.126) == "0.13" and numberText(2.10) == "2.1" and numberText(NaN) == ""
    doAssert numberText(Inf) == "" and numberText(1e20) == "100000000000000000000"
    doAssert significant(0.041234567) == "0.04123" and significant(12345.678) == "1.235e+04"
    doAssert significant(1.0) == "1" and significant(-2.5) == "-2.5" and
      significant(1.5e9) == "1.5e+09" and significant(0) == "0" and significant(NaN) == ""
    doAssert utcText(0) == "1970-01-01 00:00:00.000" and utcText(NaN) == "" and
      utcText(1e300) == ""

  block millisecondsAreRounded:
    for ms in 0 .. 999:
      let got = utcText(toPosixSeconds(MidnightUs + ms * 1000))
      doAssert got == "2026-03-01 00:00:00." & align($ms, 3, '0'), got & " for " & $ms & " ms"
    doAssert utcText(toPosixSeconds(MidnightUs - 400)) == "2026-03-01 00:00:00.000"
    doAssert utcText(-0.25) == "1969-12-31 23:59:59.750"

  block cleanedFields:
    doAssert cleaned([rfTime, rfAmplitude, rfTime, rfShotTime, rfAmplitude]) ==
      @[rfTime, rfAmplitude, rfShotTime]
    doAssert cleaned(newSeq[ReadoutField]()).len == 0

  block rawAmplitude:
    doAssert rfRawAmplitude notin DefaultReadout, "the raw amplitude is off by default"
    proc answered(st: AppState): bool =
      let p = st.panel(MainPanel)
      template tiles: untyped = st.tiles(st.findPanel(MainPanel))
      tiles.len > 0 and tiles[tiles.high].request == p.pending and p.pending.gen == p.requestGen
    withFixtures fx:
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: fx.surveySegy())
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      let lay = st.panel(MainPanel).layout
      var d = st.panel(MainPanel).layers[0].display
      d.gain = dgAgc
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      st.apply Command(kind: ckView, panel: MainPanel, view: fitAll(lay, 640, 2 * lay.samples))
      doAssert st.settle(st.answered)
      doAssert st.tiles(0).lastTile.raw.len == 0, "raw samples carried while the field is off"
      var s = st.settings
      s.readout.add rfRawAmplitude
      st.apply Command(kind: ckSettings, settings: s)
      doAssert st.settle(st.answered and st.tiles(0).lastTile.raw.len > 0), "no raw samples in the tile"
      proc check(st: AppState; what: string) =
        template t: untyped = st.tiles(0).lastTile
        doAssert t.request.decimation == 1 and t.request.stride == 1, what
        for (row, i) in [(2, 100), (7, 250), (20, 400)]:
          let want = surveySample(0, row + 1, t.request.firstSample + i)
          let got = t.raw[row * t.columns + i]
          doAssert got == want, what & ": the raw sample of trace " & $(row + 1) & " at " & $i &
            " is " & $got & ", the file's " & $want
        var at = 300 # a loud sample of trace 8: the flat event
        while abs(surveySample(0, 8, t.request.firstSample + at)) < 0.1: inc at
        var p = pickAt(st.tiles(0), st.panel(MainPanel).layout, DataPoint(x: 7,
          tMs: float64(t.request.firstSample + at) * DtMs))
        p.inside = true
        doAssert p.raw == surveySample(0, 8, t.request.firstSample + at), what & ": " & $p.raw
        doAssert p.text(rfRawAmplitude) == significant(p.raw), what & ": " & p.text(rfRawAmplitude)
        doAssert p.amplitude != p.raw, what & ": the amplitude drawn is the raw one (AGC is on)"
      st.check("as recorded")
      st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
      doAssert st.settle(st.answered and st.tiles(0).len == 1)
      st.check("all reversed")
      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[st.sessions[0].base + 7], on: true)
      doAssert st.settle(st.answered and st.tiles(0).lastTile.isKilled(7))
      st.check("trace 8 killed")
      s.readout.setLen s.readout.len - 1
      st.apply Command(kind: ckSettings, settings: s)
      doAssert st.settle(st.answered and st.tiles(0).lastTile.raw.len == 0)
      st.shutdown()

when isMainModule:
  main()
