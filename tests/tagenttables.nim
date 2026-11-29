## The agent's tables of first-break picks and of geometry (`remote/tables`), without a window:
##
## - the row builders on a hand-made result: every value is the program's own (`pickOf`,
##   `modelOf`, `differenceMs`, the rule's flags), a number the program lacks is `null`, never
##   0, with the row saying why; paging (offset, limit, past the end, the hard cap), the `only`
##   choices, the summary's counts and the residual's median and spread;
## - the sentences instead of rows: first breaks being made or failed, no model for a filter
##   that needs one, no record shown, the overlay off, no survey, a check that did not run;
## - the same from an `AppState` on a synthetic shot: the `state` tool's parts `picks` and
##   `geometry` give what `shownBreaks` and the file's keys hold, are offered in the tool list,
##   and are well-formed JSON; a bad argument is refused;
## - the strip's pixels (`core/pickstrip`): the plot's pixels the picks' positions and times
##   cover, for a plot turned either way and reversed or not, kept within the plot.
##
## Seen to fail: with a missing number written as 0.0, "a missing pick was 0.0"; with the
## off-model rows leaving out the far-off traces, "the off-model filter missed the far-off
## trace"; with a page one row too long, "two[\"returned\"].getInt == 2" failed.

import std/[json, math, sequtils, strutils]
import parseSEG
import viewSEG/core/[firstbreaks, geometry, orientation, pickstrip, state, viewport]
import viewSEG/remote/[protocol, tables, tools]
import utils/[breakfiles, fixtures, waiting]

proc isError(answer: string): bool = parseJson(answer)["isError"].getBool

proc body(answer: string): JsonNode =
  parseJson(parseJson(answer)["content"][0]["text"].getStr)

proc handMade(): FirstBreaks =
  ## Six traces from the file's trace 2: a clean one, a pick on the model, one with no pick, one
  ## with no model time, one off its neighbours and one off the model.
  result = FirstBreaks(state: bkDone, first: 2, modelled: 5, picked: 5)
  result.pickMs = @[10.0, 20.0, NaN, 40.0, 50.0, 60.0]
  result.modelMs = @[10.5, 20.0, 30.0, NaN, 48.0, 40.0]
  result.confidence = @[1.0, 1.0, 0.0, 1.0, 1.0, 1.0]
  result.offsetAbs = @[100.0, 200.0, 300.0, NaN, 500.0, 600.0]
  result.rule.offModel = @[false, false, false, false, false, true]
  result.rule.farOff = @[false, false, false, false, false, false]
  result.rule.offNeighbours = @[false, false, false, false, true, false]
  result.rule.noBreak = @[false, false, true, false, false, false]
  result.rule.comparable = @[true, true, false, false, true, true]
  result.rule.limitMs = 12.0
  (result.rule.sigmaMs, result.rule.stationLimitMs) = (NaN, NaN)
  result.flagged = @[false, false, false, false, true, true]

proc keysOf(n: int): seq[TraceKeys] =
  for i in 0 ..< n:
    var k = initTraceKeys()
    (k.srcLine, k.srcPoint, k.rcvLine, k.rcvPoint) = (1.0, 7.0, 2.0, float64(100 + i))
    (k.srcX, k.srcY, k.rcvX, k.rcvY) = (1000.0, 500.0, 1000.0 + 50.0 * float64(i), 500.0)
    k.offset = 50.0 * float64(i)
    k.status = tsLive
    result.add k

func rowsOf(t: JsonNode): seq[JsonNode] = t["rows"].elems

func col(t: JsonNode; name: string): int =
  for i, c in t["columns"].elems:
    if c.getStr == name: return i
  -1

proc main*() =
  let page = Page(offset: 0, limit: 100)

  block picksValues:
    let b = handMade()
    let t = picksTable(b, 1000, keysOf(10), "metres", "", page)
    doAssert t["available"].getBool and t["total"].getInt == 6 and t["returned"].getInt == 6
    doAssert t["unit"]["time"].getStr == "ms" and t["unit"]["offset"].getStr == "metres"
    let (cTrace, cPick, cModel, cRes, cConf, cFlags, cWhy, cOff) = (t.col("trace"),
      t.col("pickMs"), t.col("modelMs"), t.col("residualMs"), t.col("confidence"),
      t.col("flags"), t.col("why"), t.col("offset"))
    let rows = t.rowsOf
    for i in 0 ..< 6:
      doAssert rows[i][cTrace].getInt == 1000 + 2 + i, "survey-wide id"
      let (p, m) = (b.pickOf(2 + i), b.modelOf(2 + i))
      if p.isNaN:
        doAssert rows[i][cPick].kind == JNull, "a missing pick was " & $rows[i][cPick]
        doAssert rows[i][cConf].kind == JNull
      else: doAssert rows[i][cPick].getFloat == p
      if m.isNaN: doAssert rows[i][cModel].kind == JNull
      else: doAssert rows[i][cModel].getFloat == m
      if p.isNaN or m.isNaN:
        doAssert rows[i][cRes].kind == JNull and rows[i][cWhy].kind == JString
      else: doAssert rows[i][cRes].getFloat == b.differenceMs(2 + i)
    doAssert rows[2][cWhy].getStr.contains("no pick"), $rows[2][cWhy]
    doAssert rows[3][cWhy].getStr.contains("no model time") and
      rows[3][cWhy].getStr.contains("no offset") and rows[3][cOff].kind == JNull
    doAssert rows[0][cWhy].kind == JNull, "a complete row has no reason"
    doAssert rows[5][cFlags].elems == @[%"offModel"], $rows[5][cFlags]
    doAssert rows[4][cFlags].elems == @[%"offNeighbours"]
    doAssert %"noBreak" in rows[2][cFlags].elems and %"faint" in rows[2][cFlags].elems
    doAssert rows[1][t.col("srcPoint")].getFloat == 7.0 and
      rows[1][t.col("rcvPoint")].getFloat == 103.0, "stations from the keys of trace 3"
    let s = t["summary"]
    doAssert s["traces"].getInt == 6 and s["picked"].getInt == 5 and s["unpicked"].getInt == 1
    doAssert s["modelled"].getInt == 5 and s["offModel"].getInt == 1 and
      s["offNeighbours"].getInt == 1 and s["flagged"].getInt == 2 and
      s["noBreakFound"].getInt == 1 and s["compared"].getInt == 4
    # residuals -0.5, 0, 2, 20 (the traces with both): median 1
    doAssert s["withResidual"].getInt == 4 and s["residualMedianMs"].getFloat == 1.0
    doAssert abs(s["residualSpreadMs"].getFloat - 1.4826 * 1.25) < 1e-12,
      $s["residualSpreadMs"] # deviations 1, 1, 1.5, 19: their median is 1.25
    doAssert s["limitMs"].getFloat == 12.0 and s["sigmaMs"].kind == JNull

  block picksPaging:
    let b = handMade()
    let keys = keysOf(10)
    let two = picksTable(b, 0, keys, "m", "", Page(offset: 0, limit: 2))
    doAssert two["returned"].getInt == 2 and two["total"].getInt == 6 and
      two["next"].getInt == 2, "returned " & $two["returned"]
    let last = picksTable(b, 0, keys, "m", "", Page(offset: 4, limit: 5))
    doAssert last["returned"].getInt == 2 and last["next"].kind == JNull
    let past = picksTable(b, 0, keys, "m", "", Page(offset: 40, limit: 5))
    doAssert past["returned"].getInt == 0 and past["total"].getInt == 6 and
      "past the last row" in $past["notes"], "an empty page says why: " & $past["notes"]
    let none = picksTable(b, 0, keys, "m", "", Page(offset: 0, limit: 0))
    doAssert none["returned"].getInt == 0 and "named" in $none["notes"]
    doAssert none["summary"]["picked"].getInt == 5, "the summary needs no rows"
    for (only, want) in [("picked", 5), ("unpicked", 1), ("offModel", 1), ("offNeighbours", 1),
        ("flagged", 2), ("all", 6)]:
      let t = picksTable(b, 0, keys, "m", only, page)
      doAssert t["total"].getInt == want and t.rowsOf.len == want, only & ": " & $t["total"]
    var far = b # a far-off trace is off the model too
    far.rule.farOff[0] = true
    far.flagged[0] = true
    doAssert picksTable(far, 0, keys, "m", "offModel", page)["total"].getInt == 2,
      "the off-model filter missed the far-off trace"

  block picksSentences:
    var b = handMade()
    b.state = bkComputing
    let computing = picksTable(b, 0, keysOf(10), "m", "", page)
    doAssert not computing["available"].getBool and "being made" in computing["why"].getStr
    doAssert not computing.hasKey("rows")
    b.state = bkFailed
    b.why = "no samples"
    doAssert "no samples" in picksTable(b, 0, keysOf(10), "m", "", page)["why"].getStr
    b = handMade()
    b.modelled = 0 # no model: a pick list is still true, a judgement is not
    let plain = picksTable(b, 0, keysOf(10), "m", "", page)
    doAssert plain["available"].getBool and not plain["hasModel"].getBool and
      plain["notes"].len > 0
    let judged = picksTable(b, 0, keysOf(10), "m", "offModel", page)
    doAssert not judged["available"].getBool and "no trace can be off the model" in
      judged["why"].getStr, "no model must not look like a clean record"

  block geometryRows:
    let keys = keysOf(8)
    var facts = PositionFacts(checked: true, tolerance: 5.0, unit: "metres")
    facts.distance = @[0.0, 1.0, NaN, 9.0, 2.0, NaN, 0.5, 30.0]
    var dead = keys
    dead[1].status = tsDead
    dead[2].rcvX = 0 # no position at all
    dead[2].rcvY = 0
    dead[5].offset = NaN
    let t = geometryTable(dead, 0 .. 7, 500, true, "metres", "metres", facts, "", page)
    doAssert t["available"].getBool and t["total"].getInt == 8
    let (cTrace, cStatus, cOff, cBetween, cErr, cOver, cWhy) = (t.col("trace"),
      t.col("status"), t.col("offset"), t.col("offsetFromPositions"), t.col("positionError"),
      t.col("exceedsTolerance"), t.col("why"))
    let rows = t.rowsOf
    doAssert rows[3][cTrace].getInt == 503 and rows[3][cErr].getFloat == 9.0 and
      rows[3][cOver].getBool
    doAssert rows[4][cOver].kind == JBool and not rows[4][cOver].getBool
    doAssert rows[1][cStatus].getStr == "dead"
    doAssert rows[2][cErr].kind == JNull and rows[2][cOver].kind == JNull
    doAssert rows[2][cBetween].kind == JNull and "no receiver position" in rows[2][cWhy].getStr
    doAssert rows[5][cOff].kind == JNull and "no offset in the headers" in rows[5][cWhy].getStr
    doAssert rows[4][cBetween].getFloat == 200.0 and rows[4][cOff].getFloat == 200.0
    let s = t["summary"]
    doAssert s["traces"].getInt == 8 and s["dead"].getInt == 1 and s["live"].getInt == 7 and
      s["positionsJudged"].getInt == 6 and s["positionDisagrees"].getInt == 2 and
      s["positionErrorMax"].getFloat == 30.0 and s["withReceiverPosition"].getInt == 7
    doAssert geometryTable(dead, 0 .. 7, 0, true, "m", "m", facts, "disagree",
      page)["total"].getInt == 2
    doAssert geometryTable(dead, 0 .. 7, 0, true, "m", "m", facts, "noPosition",
      page)["total"].getInt == 1
    doAssert geometryTable(dead, 0 .. 7, 0, true, "m", "m", facts, "notJudged",
      page)["total"].getInt == 2
    let angles = geometryTable(dead, 0 .. 7, 0, false, "degrees", "m", facts, "", page)
    doAssert angles.rowsOf[4][cBetween].kind == JNull, "angles are no lengths"
    # no survey: rows from the headers, the check said not to have run
    let bare = PositionFacts(why: "no survey is imported")
    let nosurvey = geometryTable(dead, 0 .. 7, 0, true, "m", "m", bare, "", page)
    doAssert nosurvey["available"].getBool and not nosurvey["positionCheck"]["done"].getBool and
      nosurvey["positionCheck"]["why"].getStr == "no survey is imported"
    doAssert nosurvey.rowsOf[0][cErr].kind == JNull
    let refused = geometryTable(dead, 0 .. 7, 0, true, "m", "m", bare, "disagree", page)
    doAssert not refused["available"].getBool and refused["why"].getStr ==
      "no survey is imported", "a filter on a check that did not run is no empty table"
    doAssert not geometryTable(dead, 0 .. -1, 0, true, "m", "m", bare, "", page)[
      "available"].getBool
    let paged = geometryTable(dead, 0 .. 7, 0, true, "m", "m", facts, "", Page(offset: 6,
      limit: 5))
    doAssert paged["returned"].getInt == 2 and paged["total"].getInt == 8

  block theStripsPixels:
    # a view of positions 0 .. 100 over time 0 .. 1000 ms in a plot of 400 x 300 pixels at
    # (50, 20): traces across, time down, then turned
    let view = Viewport(traces: Span(lo: -0.5, hi: 99.5), timeMs: Span(lo: 0, hi: 1000),
      columns: 400, rows: 300)
    let plot = Rect(pos: Vec2(x: 50, y: 20), size: Vec2(x: 400, y: 300))
    let ask = StripAsk(firstPos: 10, lastPos: 19, loMs: 200, hiMs: 400)
    var r = stripRect(view, turnOf(orTimeDown), plot, ask)
    doAssert (r.x, r.w) == (50 + 40, 40) and (r.y, r.h) == (20 + 60, 60), $r
    # time across: time along x, the traces down
    let turned = turnOf(orTimeAcross)
    var across = view
    across.columns = 300
    across.rows = 400
    let plot2 = Rect(pos: Vec2(x: 50, y: 20), size: Vec2(x: 400, y: 300))
    r = stripRect(across, turned, plot2, ask)
    doAssert r.w > 0 and r.h > 0 and r.x >= 50 and r.y >= 20 and r.x + r.w <= 450 and
      r.y + r.h <= 320, $r
    doAssert (r.x, r.w) == (50 + 80, 80), "the strip's pixels are not the picks': " & $r
    # outside the view, and partly outside (kept within the plot)
    doAssert stripRect(view, turnOf(orTimeDown), plot, StripAsk(firstPos: 200, lastPos: 210,
      loMs: 200, hiMs: 400)).isEmpty
    r = stripRect(view, turnOf(orTimeDown), plot, StripAsk(firstPos: 90, lastPos: 120,
      loMs: -100, hiMs: 100))
    doAssert r.x + r.w == 450 and r.y == 20 and r.h == 30, $r

  block throughTheTool:
    let list = parseJson(toolList())
    var stateTool, shot: JsonNode
    for t in list["tools"]:
      if t["name"].getStr == "state": stateTool = t
      if t["name"].getStr == "screenshot": shot = t
    let parts = stateTool["inputSchema"]["properties"]["parts"]["items"]["enum"]
    doAssert %"picks" in parts and %"geometry" in parts, "the parts are offered"
    for key in ["panel", "offset", "rows", "only"]:
      doAssert stateTool["inputSchema"]["properties"].hasKey(key), key
    doAssert stateTool["inputSchema"]["properties"]["rows"]["maximum"].getInt == MaxRows
    doAssert shot["inputSchema"]["properties"].hasKey("strip")
    withFixtures fx:
      var st = initAppState()
      # nothing shown: a sentence for each
      var a = st.stateReport(Frontend(), """{"parts":["picks","geometry"]}""").body
      for part in ["picks", "geometry"]:
        doAssert not a[part]["available"].getBool and "no record is shown" in
          a[part]["why"].getStr, $a[part]
      let path = fx.shotSegy("shot.sgy", gHeaderOffset)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: path)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut and
        st.jobs.active.len == 0)
      a = st.stateReport(Frontend(), """{"parts":["picks"]}""").body
      doAssert "overlay is off" in a["picks"]["why"].getStr, $a["picks"]
      var d = st.panel(MainPanel).layers[0].display
      d.firstBreaks = true
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      doAssert st.settle(st.jobs.active.len == 0)
      let k = st.findPanel(MainPanel)
      let b = st.shownBreaks(k)
      doAssert b.state == bkDone and b.hasModel
      let base = st.sessions[0].base
      a = st.stateReport(Frontend(), """{"parts":["picks"],"rows":1000}""").body
      let p = a["picks"]
      doAssert p["available"].getBool and p["total"].getInt == Traces and
        p["returned"].getInt == Traces
      for r in p.rowsOf:
        let t = r[p.col("trace")].getInt - base
        doAssert r[p.col("pickMs")].getFloat == b.pickOf(t)
        doAssert r[p.col("modelMs")].getFloat == b.modelOf(t)
        doAssert r[p.col("residualMs")].getFloat == b.differenceMs(t)
        doAssert r[p.col("offset")].getFloat == b.offsetAbs[t - b.first]
        doAssert (r[p.col("flags")].len > 0) == (b.rule.offModel[t - b.first] or
          b.rule.farOff[t - b.first] or b.rule.offNeighbours[t - b.first] or
          b.rule.noBreak[t - b.first] or b.rule.beyond[t - b.first] or b.faintOf(t))
      doAssert p["summary"]["flagged"].getInt == b.rule.nFlagged
      doAssert base + PlantedTrace in p.rowsOf.mapIt(it[0].getInt) and
        p["summary"]["offModel"].getInt >= 1
      let off = st.stateReport(Frontend(),
        """{"parts":["picks"],"only":"offModel","rows":5}""").body["picks"]
      doAssert off["total"].getInt == p["summary"]["offModel"].getInt and
        off.rowsOf.anyIt(it[0].getInt == base + PlantedTrace), "the planted trace is off"
      # the default answer has the summaries and no rows
      let all = st.stateReport(Frontend(), "{}").body
      doAssert all["picks"]["returned"].getInt == 0 and all["picks"]["summary"]["picked"].getInt ==
        p["summary"]["picked"].getInt
      let g = st.stateReport(Frontend(), """{"parts":["geometry"],"rows":10}""").body["geometry"]
      doAssert g["available"].getBool and g["total"].getInt == Traces and g["returned"].getInt == 10
      doAssert not g["positionCheck"]["done"].getBool and
        g["positionCheck"]["why"].getStr.len > 0, $g["positionCheck"]
      let keys = st.sessions[0].filePtr[].index.keys
      doAssert g.rowsOf[3][g.col("offset")].getFloat == keys[3].offset
      doAssert g.rowsOf[3][g.col("trace")].getInt == base + 3
      # refused
      for bad in ["""{"parts":["picks"],"only":"disagree"}""", """{"rows":0}""",
          """{"rows":5000}""", """{"only":"x"}""", """{"offset":-1}""", """{"panel":0}"""]:
        doAssert st.stateReport(Frontend(), bad).isError, bad
      st.shutdown()

when isMainModule:
  main()
  echo "tagenttables: ok"
