## Checks the position filter, summary and Headers column on a gather held in memory.

import std/[assertions, atomics, math, sequtils, strutils]
import viewSEG/core/[jobs, state, tracetable]
import waiting

var decoded: Atomic[bool]

proc watch(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if phase == "reading the record's own header positions": decoded.store(true)

proc checkGatherPositions*(st: var AppState) =
  ## A gather's headers contain the positions in force. They cannot measure their own error.
  const Why = "a gather held in memory has no recorded positions"
  decoded.store(false)
  setJobHook(watch)
  defer: setJobHook(nil)
  var settings = st.settings
  settings.map.filters = {mfPositionOff, mfNoPosition}
  st.apply Command(kind: ckSettings, settings: settings)
  doAssert st.settle(st.recordQc.geometry.ready and st.recordQc.job == NoJob),
    "the gather's position check did not finish"
  let hit = st.filterHits[mfPositionOff]
  doAssert hit.state == fsNotChecked and hit.note == Why, "gather position filter: " & hit.note
  doAssert not decoded.load(), "decoded gather headers"
  let g = st.recordQc.geometry
  doAssert g.positionsJudged == 0 and g.positionWhy == Why and
    g.geometryLines.anyIt(Why in it), "gather position summary"
  let view = TableView(fields: @[PositionErrorColumn], scope: tsRecord, rows: 0..0)
  st.apply Command(kind: ckInspect, inspect: {ipTable}, table: view)
  doAssert st.settle(not st.inspection.waiting and st.inspection.answer.table.view == view)
  let table = st.inspection.answer.table
  doAssert table.values.len == 1, "no gather row"
  doAssert table.values[0][0].isNaN, "a gather shows a position error"
  doAssert table.problems.anyIt(Why in it), "no reason in Headers"
