## Synthetic stamped traces and checks shared by the clock readout tests.

import std/[assertions, json, sequtils]
import parseSEG
from parseSEG/segd/rev3 import utcUsToGpsUs
import viewSEG/core/[pick, readout, state, zoom]
from viewSEG/core/shotlog import toPosixSeconds
from viewSEG/remote/agenttables import geometryPart, picksPart, Page, TableAsk
import waiting
from tilefixtures import lastTile

const MidnightUs* = 1_772_323_200_000_000'i64 ## 2026-03-01 00:00:00 UTC

proc writeStamped*(w: var SeismicWriter; k: TraceKeys; shotUs: int64;
    samples: openArray[float32]; channelType = sctSeismic) =
  ## Writes a Rev 3 trace that explicitly carries the UTC of its first sample.
  let firstUs = shotUs + int64(k.t0Ms * 1000)
  var timed = k
  timed.time = toPosixSeconds(firstUs)
  timed.noteRecordedTime(toFirstSample, firstUs)
  w.writeTrace(timed, samples,
    [headerOverride("timestamp.timeZeroOfData", utcUsToGpsUs(firstUs))],
    channelType = channelType)

proc checkShotTimes*(table: JsonNode; expected: openArray[float64]; label: string) =
  ## Checks the shot time of every row. NaN expects an empty clock.
  doAssert table["available"].getBool, label & ": " & $table
  let col = table["columns"].elems.find(%"shotTime")
  doAssert col >= 0, label & ": shotTime column missing"
  doAssert table["rows"].len == expected.len, label & ": wrong row count"
  for i, want in expected:
    let value = table["rows"][i][col]
    doAssert value == (if want != want: newJNull() else: %want),
      label & ": " & $i & " shotTime is " & $value & ", expected " & $want

proc checkGatherClocks*(st: var AppState; wantStart: float64; label: string;
    shots: array[2, int64] = [MidnightUs, MidnightUs]) =
  ## Checks both gathered rows through the reader, the pick and both table entry points.
  let panel = st.findPanel(MainPanel)
  doAssert st.settle(st.panel(MainPanel).laidOut), label & ": no layout"
  let layout = st.panel(MainPanel).layout
  doAssert layout.t0Ms == wantStart, label & ": wrong gather start " & $layout.t0Ms
  st.apply Command(kind: ckView, panel: MainPanel, view: fitAll(layout, 640, 200))
  doAssert st.settle(st.tiles(panel).len > 0 and st.tiles(panel).lastTile.keys.len == 2),
    label & ": no tile with both rows"
  for i, shot in shots:
    var p = pickAt(st.tiles(panel), layout, DataPoint(x: float64(i), tMs: 6))
    p.inside = true
    doAssert p.found and p.trace == i, label & ": wrong row under the cursor"
    doAssert p.text(rfShotTime) == utcText(toPosixSeconds(shot)),
      label & ": " & $i & " shot time is " & p.text(rfShotTime)
    doAssert p.text(rfCursorUtc) == utcText(toPosixSeconds(shot + 6_000)),
      label & ": " & $i & " UTC at the cursor is " & p.text(rfCursorUtc)
  var display = st.panel(MainPanel).layers[0].display
  display.firstBreaks = true
  st.apply Command(kind: ckDisplay, panel: MainPanel, display: display)
  doAssert st.settle(st.breaksIndex(panel) >= 0 and st.jobs.active.len == 0),
    label & ": the picks did not finish"
  let ask = TableAsk(panel: int(MainPanel), page: Page(limit: 10))
  let expected = shots.mapIt(toPosixSeconds(it))
  checkShotTimes(st.geometryPart(ask), expected, label & " geometry")
  checkShotTimes(st.picksPart(ask), expected, label & " picks")
