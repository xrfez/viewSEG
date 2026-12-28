## Three records of 24 channels for the tests of the traces selected last: `surveySegy` with
## receiver stations set in memory, as an imported survey would give them (a SEG-Y file
## keeps none). Record 0 has stations 101 to 124 of line 1, record 1 none, record 2 stations
## 102 to 125: its channel 12 is another station than record 0's. And `pilotRecordsSegy`, four
## records with auxiliary traces that come and go.

import std/[assertions, math, os]
import parseSEG
from parseSEG/model/traceindex import mindex
import viewSEG/core/[panels, state]
import fixtures, waiting

const
  Line* = 1.0 ## the receiver line of the stations given
  NotHere* = "is not in this record"
    ## How a window reports a missing trace.

template mainView*(st: AppState): untyped =
  ## The Seismic panel.
  st.panels[st.findPanel(MainPanel)]

proc onShow*(st: AppState): Session =
  ## The file the Seismic window shows.
  st.session(st.mainView.layers[0].source.file)

proc at*(st: AppState; gather, position: int): int =
  ## The survey-wide id of the trace at `position` of record `gather` of the file on show.
  st.onShow.base + st.onShow.gathers[gather].traces.a + position

proc wholeRecord*(st: AppState; gather: int): seq[int] =
  ## The survey-wide ids of record `gather` of the file on show.
  result = @[]
  for t in st.onShow.gathers[gather].traces: result.add st.onShow.base + t

proc goesTo*(st: var AppState; gather: int) =
  ## Shows record `gather` and waits for its order.
  st.apply Command(kind: ckGather, panel: MainPanel, gather: gather)
  doAssert st.settle(st.mainView.layers[0].source.gather == gather and
    st.mainView.shown.len == Channels), "record " & $gather

proc giveStations*(st: var AppState) =
  ## Sets the stations of the module documentation on the file on show.
  let s = st.onShow
  for c in 0..<Channels:
    for (gather, point) in [(0, 101 + c), (2, 102 + c)]:
      let t = s.gathers[gather].traces.a + c
      (s.filePtr[].mindex.keys[t].rcvLine, s.filePtr[].mindex.keys[t].rcvPoint) =
        (Line, float64(point))
      s.filePtr[].mindex.keys[t].rcvIndex = 1
  doAssert s.filePtr[].index.keys[s.gathers[1].traces.a].rcvPoint.isNaN

const
  PilotSeismic* = 5 ## seismic traces in each record of `pilotRecordsSegy`: channels 1 to 5

proc pilotRecordsSegy*(dir: string): string =
  ## Four records of five seismic traces (channels 1 to 5). Records 0 and 1 have auxiliary
  ## channels 6 and 7 after them, record 2 auxiliary channel 6 alone, record 3 none.
  result = dir / "pilot-records.sgy"
  var w = openSeismicWriter(result, SegyOutputOptions(traceSorting: 1,
    text: @["C01 viewSEG test fixture: auxiliary traces that come and go"]))
  var buf = newSeq[float32](200)
  for record in 0..3:
    let traces = [7, 7, 6, 5][record]
    for c in 1..traces:
      var k = initTraceKeys()
      (k.record, k.channel, k.intervalUs) = (float64(record + 1), float64(c), 2000.0)
      # The writer keeps a trace code only when the status agrees with it.
      if c > PilotSeismic: (k.traceCode, k.status) = (6'i16, tsAuxiliary)
      else: k.status = tsLive
      for i in 0..<buf.len: buf[i] = float32(c) * float32((i mod (5 + c)) - 3)
      w.writeTrace(k, buf)
  doAssert w.close().len == 0
