## A three-component shot's model, gain windows, map checks and picks table follow
## the component switches, including while picks are being made for a given model.
## Seen to fail with the component match removed from guidedIndex: turning verticals
## off and back on used the inline model for the overlay, gain and checks. A fit for
## a different set of components also stood in while a given model was being picked.

import std/[assertions, json, math, os, strutils]
import parseSEG
import viewSEG/core/[breakmodel, breaknorm, firstbreaks, jobs, panels, state]
from viewSEG/core/flows/panelviews import aroundSpecOf
from viewSEG/remote/agenttables import Page, PickColumns, TableAsk, picksPart
import utils/[breakfiles, fixtures, waiting]

const
  Rows = 60
  Probe = 30
  Planted = 27
  Vertical = 12'u8
  Crossline = 13'u8
  Inline = 14'u8

var holdFit, fitting: Gate

proc fitHook(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  discard id
  if phase == "picking and fitting the first breaks" and not back:
    fitting.open()
    var waits = 0
    while not holdFit.isOpen and waits < 30000:
      sleep 1
      inc waits

proc shotTime(i: int; k: var TraceKeys): float64 =
  let row = i mod Rows
  k.record = float64(1 + i div Rows)
  k.channel = float64(1 + row)
  k.offset = 100.0 + 40.0 * float64(row)
  k.traceCode = int16(Vertical) + int16(row mod 3)
  let slope = [0.4, 0.65, 0.8][row mod 3]
  let late = if row == Planted: 80.0 else: 0.0
  result = 20.0 + slope * k.offset + late + 100.0 * float64(i div Rows)

proc components(st: var AppState; off: set[uint8]) =
  var filter = st.panel(MainPanel).layers[0].filter
  filter.components = off
  st.apply Command(kind: ckFilter, panel: MainPanel, filter: filter)

proc main*() =
  block theFitFollowsTheComponents:
    withFixtures fx:
      var st = initAppState()
      let path = fx.customShot("component-fits.sgy", 2 * Rows, shotTime)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      let k = st.findPanel(MainPanel)
      let base = st.sessions[0].base
      var settings = st.settings
      settings.map.filters = BreakFilters
      st.apply Command(kind: ckSettings, settings: settings)
      var d = st.panel(MainPanel).layers[0].display
      d.firstBreaks = true
      d.gain = dgNormalized
      d.normScope = perTrace
      d.normAround = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.jobs.active.len == 0)

      let all = st.shownBreaks(k)
      let verticalMs = all.modelOf(Probe)
      let flags = st.filterHits[mfBreakOffModel].traces
      doAssert abs(verticalMs - 540.0) < 5 and base + Planted in flags

      st.components({Vertical})
      doAssert st.settle(st.jobs.active.len == 0 and st.panel(MainPanel).shown.len == 40)
      let horizontal = st.shownBreaks(k)
      let inlineMs = horizontal.modelOf(Probe + 2)
      doAssert horizontal.key.off == @[Vertical] and abs(inlineMs - 1124.0) < 5
      doAssert st.filterHits[mfBreakOffModel].traces != flags

      st.components({})
      doAssert st.settle(st.jobs.active.len == 0 and st.panel(MainPanel).shown.len == Rows)
      let restored = st.shownBreaks(k)
      let centre = st.aroundSpecOf(k).entries.centreOf(Probe)
      let picks = st.picksPart(TableAsk(panel: int(MainPanel), page: Page(limit: Rows)))
      var failures: seq[string] = @[]
      if restored.revision != all.revision or restored.modelOf(Probe) != verticalMs:
        failures.add "restored model " & $restored.modelOf(Probe) & " ms"
      if centre != verticalMs:
        failures.add "restored gain centre " & $centre & " ms"
      if st.filterHits[mfBreakOffModel].traces != flags:
        failures.add "restored map checks used different flags"
      if picks["rows"][Probe][PickColumns.find("modelMs")].getFloat != verticalMs:
        failures.add "restored picks table used a different model"

      holdFit.close()
      fitting.close()
      setJobHook(fitHook)
      defer:
        holdFit.open()
        setJobHook(nil)
      d.breakModel = BreakModel(source: bmGiven, v1: 2500, interceptMs: 30)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert waitUntil(fitting.isOpen)
      let standIn = st.shownBreaks(k)
      if standIn.guided != gdMaking or standIn.key.off.len != 0 or
          abs(standIn.modelOf(Probe) - 550.0) >= 5:
        failures.add "given model did not use the matching stand-in"
      st.components({Vertical, Inline})
      doAssert st.settle(st.panel(MainPanel).shown.len == 20)
      if st.shownBreaks(k).hasModel or st.panel(MainPanel).around.mode != amWaiting or
          st.filterHits[mfBreakOffModel].state != fsComputing:
        failures.add "given model borrowed picks while the new component fit was pending"
      holdFit.open()
      setJobHook(nil)
      doAssert st.settle(st.jobs.active.len == 0)
      let given = st.shownBreaks(k)
      doAssert given.key.off == @[Vertical, Inline] and given.guided == gdOwn and
        given.isGiven

      d.breakModel = BreakModel()
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.jobs.active.len == 0)
      let crossline = st.shownBreaks(k)
      doAssert crossline.key.off == @[Vertical, Inline] and
        abs(crossline.modelOf(Probe + 1) - 891.0) < 5

      st.components({})
      doAssert st.settle(st.jobs.active.len == 0 and st.panel(MainPanel).shown.len == Rows)
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 1)
      doAssert st.settle(st.jobs.active.len == 0)
      doAssert abs(st.shownBreaks(k).modelOf(Rows + Probe) - 640.0) < 5
      st.apply Command(kind: ckGather, panel: MainPanel, gather: 0)
      doAssert st.settle(st.jobs.active.len == 0)
      if st.shownBreaks(k).modelOf(Probe) != verticalMs:
        failures.add "returning to the record lost its vertical fit"

      st.apply Command(kind: ckEdit, panel: MainPanel, edit: teKilled,
        edited: @[base + Planted], on: true)
      for hidden in [true, false]:
        settings = st.settings
        settings.hideKilled = hidden
        st.apply Command(kind: ckSettings, settings: settings)
        doAssert st.settle(st.jobs.active.len == 0 and
          (Planted notin st.panel(MainPanel).shown) == hidden)
        let b = st.shownBreaks(k)
        doAssert b.key.killed == @[Planted] and b.pickOf(Planted).isNaN
        doAssert abs(b.modelOf(Probe) - verticalMs) < 5

      st.shutdown()
      doAssert failures.len == 0, failures.join("; ")

  echo "tbreakcomponents: ok"

when isMainModule:
  main()
