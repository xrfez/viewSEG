## A stacked SEG-Y file (sorting code 4) is one record for each section: two
## inlines of 20 traces are two records of 20, each called a stacked section,
## labelled by inline and crossline (else CDP), with no source or receiver, no
## declared count, no side of a relation file, no place in the shot list and no
## automatic gain.
##
## Seen to fail: with the stacked branch of `gatherWord` saying "record", of
## `recordRows`' side saying `sdShot`, of `defaultFields` grouped with
## `gkUnknown`'s; with `gkStack` given the file's traces per ensemble, left in
## the shot list, left to `sideOf` in `gatherSides` or left out of `gainNow`.

import std/[math, os, strutils, tables]
import parseSEG
import viewSEG/core/[gainlabel, panels, properties, state]
import utils/[fixtures, waiting]

const
  Inlines = 2
  Crosslines = 20
  Samples = 100

proc stackedSegy(dir: string): string =
  result = dir / "stack.sgy"
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 4, measurementSystem: 1))
  var buf = newSeq[float32](Samples)
  for i in 0 ..< Inlines:
    for j in 0 ..< Crosslines:
      var k = initTraceKeys()
      (k.inline, k.crossline) = (float64(11 + i), float64(101 + j))
      k.ensemble = float64(1 + i * Crosslines + j)
      (k.t0Ms, k.intervalUs, k.status) = (0.0, 2000.0, tsLive)
      for n in 0 ..< Samples: buf[n] = float32(sin(0.1 * float64(n)))
      w.writeTrace(k, buf)
  doAssert w.close().len == 0
  # one data trace per ensemble, as a stacked file declares it (bytes 3213-3214)
  var f = open(result, fmReadWriteExisting)
  f.setFilePos(3212)
  let one = [0'u8, 1]
  doAssert f.writeBytes(one, 0, 2) == 2
  f.close()

func value(lines: seq[SummaryLine]; label: string): string =
  for l in lines:
    if l.label == label: return l.value

proc laidOut(st: AppState; gather: int): bool =
  let p = st.panel(MainPanel)
  p.laidOut and p.layout.traces > 0 and p.layers[0].source.gather == gather

proc done(x: ShotIndex; n: int): bool =
  x.shotFiles == n and x.pending.len == 0 and x.jobPaths.len == 0 and x.job == NoJob

proc main*() =

  withFixtures fx:
    let folder = fx.dir / "stack"
    createDir(folder)
    let path = stackedSegy(folder)

    block twoStackedSections:
      var st = initAppState()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.laidOut(0))
      let s = st.sessions[0]
      doAssert s.records.len == Inlines, $s.records.len
      for i, r in s.records:
        doAssert r.kind == gkStack and r.traces == Crosslines and r.first == i * Crosslines
        doAssert r.side == sdNeither, $r.side
        doAssert r.declared == -1 and r.missing == -1, $r
        doAssert r.record.isNaN and r.ensemble.isNaN and r.srcPoint.isNaN and r.rcvPoint.isNaN
      doAssert s.recordColumns == {}, $s.recordColumns
      let lines = summaryLines(s, 0)
      doAssert lines.value("Kind") == "stacked section", lines.value("Kind")
      for label in ["FFID", "CDP", "Source", "Receiver"]:
        doAssert lines.value(label).len == 0, label
      let p = st.panel(MainPanel)
      doAssert p.kind == gkStack
      doAssert p.shownFields == @[headerRef(hfInline), headerRef(hfCrossline)], $p.shownFields
      doAssert gainNow(p.layers[0].display, p.kind) == "now: none, stacked data"
      doAssert gainBarLabel(p.layers[0].display, p.kind) == "Gain: auto (none)"
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.laidOut(1))
      st.shutdown()

    block labelsWithoutLineNumbers:
      let known = {hfEnsemble, hfRcvLine, hfRcvPoint, hfRecord, hfChannel}
      doAssert defaultFields(known, gkStack) == @[headerRef(hfEnsemble)]
      doAssert defaultFields(known - {hfEnsemble}, gkStack) == @[headerRef(hfTrace)]

    block rowsReadWithoutKeys:
      var f = openSeismic(path)
      defer: f.close()
      let rows = recordRows(f, [Gather(kind: gkStack, traces: 0 ..< Crosslines)])
      doAssert rows[0].side == sdNeither, $rows[0].side

    block notAShot:
      let sps = fx.mapSps()
      var st = initAppState(indexCache = fx.dir / "cache")
      st.apply Command(kind: ckBrowse, paths: @[folder])
      doAssert st.settle(not st.fileList.scanning and st.fileList.entries.len == 1)
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s, sps.r])
      doAssert st.settle(st.shots.done(1)), "the stacked file's shots: " & $st.shots.shotFiles
      for _, file in st.shots.files:
        doAssert file.problem.len == 0 and file.shots.len == 0, $file
      st.shutdown()

when isMainModule:
  main()
