## Following an auxiliary and a seismic trace into a receiver gather, a CMP gather and
## a receiver gather assembled from two files. Searching the plot alone lost the pilot
## in both files and omitted its name in the assembled gather. Using the channel for a
## receiver gather on disk followed the wrong shot.

import std/[assertions, os, strutils]
import parseSEG
import viewSEG/core/[panels, selection, session, state]
import utils/[fixtures, lastrecords, waiting]

proc fileGather(dir: string; sorting: int16) =
  # Shot 101 changes channel between the two gathers. Each also has a pilot.
  let path = dir / ("gathers-" & $sorting & ".sgy")
  var writer = openSeismicWriter(path, SegyOutputOptions(traceSorting: sorting))
  for g in 0..1:
    for c in 1..3:
      var k = initTraceKeys()
      (k.record, k.ensemble, k.channel) = (float64(g + 1), float64(g + 1), float64(c))
      k.intervalUs = 2000
      k.srcPoint = float64(100 + (if g == 0: c else: 3 - c))
      k.status = tsLive
      if c == 3: (k.status, k.traceCode) = (tsAuxiliary, 6'i16)
      writer.writeTrace(k, @[1'f32, 2, 3, 4])
  doAssert writer.close().len == 0

  var st = initAppState()
  defer: st.shutdown()
  st.rememberFilesIn(dir / "config")
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
  doAssert st.settle(st.mainView.shown == @[0, 1])
  let kind = if sorting == 6: gkReceiver else: gkCmp
  doAssert st.mainView.kind == kind
  st.apply Command(kind: ckSelect, traces: @[st.at(0, 0), st.at(0, 2)], mode: smReplace)
  st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
  st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
  doAssert st.settle(st.mainView.shown == @[3, 4] and not st.plots[0].waiting)
  let seismic = if kind == gkReceiver: 1 else: 0
  doAssert st.plots[0].traces == @[st.at(1, seismic), st.at(1, 2)],
    $kind & " gather followed " & $st.plots[0].traces

proc acrossFiles(fx: Fixtures) =
  let first = fx.mapShotSegd(0, 0)
  discard fx.mapShotSegd(0, 1)
  var st = initAppState()
  defer: st.shutdown()
  st.rememberFilesIn(fx.dir / "config")
  st.apply Command(kind: ckBrowse, paths: @[fx.dir])
  doAssert st.settle(not st.fileList.scanning and st.fileList.folder == fx.dir)
  st.apply Command(kind: ckShowFile, panel: MainPanel, path: first)
  doAssert st.settle(st.mainView.shown.len > 0)
  st.apply Command(kind: ckSelect, traces: @[st.at(0, 0), st.at(0, 1)], mode: smReplace)
  st.apply Command(kind: ckOpenPlot, plotView: avSpectrogram)
  st.apply Command(kind: ckReceiverGather, gatherLine: MapRcvLines[0], gatherPoint: 101,
    gatherComponent: -1)
  doAssert st.settle(st.onShow.gathered and st.mainView.shown.len == 2 and
    not st.plots[0].waiting)
  doAssert st.onShow.gatherSources.len == 2
  let shot = if st.onShow.gatherSource(0) == first: 0 else: 1
  doAssert st.plots[0].traces == @[st.at(0, shot)], "the wrong shot across files"
  doAssert ("auxiliary channel 1 " & NotHere) in st.plots[0].headLine,
    "the assembled gather lost the missing channel: " & st.plots[0].headLine

proc main*() =
  ## Check the traces followed in receiver and CMP gathers and across files.
  withFixtures fx:
    acrossFiles(fx)
    fileGather(fx.dir, 6)
    fileGather(fx.dir, 2)

when isMainModule: main()
