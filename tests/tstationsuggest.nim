## Synthetic receiver gathers exercise selection, the fit and its background handoff.
## Substituting an empty fit drops the known displacement. Bypassing the selection and
## current-job checks admits excluded picks and lets an older job publish into a newer view.
## Starting from the previous coordinates admits traces acquired under the wrong position.
## Asking a given model for an empty pass note refuses a model the overlay shows.
## Leaving the positions out of the input key keeps an answer made from replaced coordinates.
## A slope without its bearing reads the same for delays growing east and west, and an offset
## clause without its condition says "beyond" of no picks.

import std/[assertions, math, options, strutils]
from parseSEG import TimeOrigin, TraceKeys, initTraceKeys, noteRecordedTime, stationKey
import processSEG/qc/stationfit
import viewSEG/core/[breakmodel, firstbreaks, jobs, mapview, panels, session, stationmoves,
  surveyunit]
import viewSEG/core/app/stationsuggest
import viewSEG/core/records/pickstore
import utils/waiting

type Gather = object
  breaks: FirstBreaks
  rows: seq[TraceKeys]
  current: TraceKeys
  marks: seq[PickMark]
  moves: StationMoves

const Panel = PanelId(2)

var fitStarted, releaseFit: Gate

proc pauseFit(id: JobId; phase: string; back: bool) {.nimcall, gcsafe, raises: [].} =
  if phase == "fitting the receiver position":
    fitStarted.open()
    discard waitUntil(releaseFit.isOpen)

proc addShot(g: var Gather; x, y, actualX, actualY: float64; noise = 0.0; scale = 1.0) =
  var k = g.current
  k.srcX = x / scale
  k.srcY = y / scale
  g.rows.add k
  g.breaks.pickMs.add 42 + 1000 / 1800 * hypot(x - actualX, y - actualY) + noise
  g.breaks.confidence.add 0.97
  g.breaks.skipped.add srNone

proc gather(dx = 30.0; dy = -20.0; n = 160; arc = 2 * PI; scale = 1.0): Gather =
  var k = initTraceKeys()
  k.rcvX = 0
  k.rcvY = 0
  k.rcvLine = 10
  k.rcvPoint = 40
  k.rcvIndex = 1
  k.time = 100
  result = Gather(current: k, breaks: FirstBreaks(state: bkDone, receiverGather: true, first: 15,
    isGiven: true, given: BreakModel(source: bmGiven, v1: 1800 / scale)))
  for i in 0 ..< n:
    let angle = arc * float64(i) / float64(n)
    let radius = float64(750 + (i * 187 mod 950))
    result.addShot(radius * cos(angle), radius * sin(angle), dx, dy, 3 * sin(float64(i) * 23),
      scale)

proc submit(g: Gather; state: var SuggestState; jobs: Jobs; unit = suMetres;
    offsetUnit = suMetres; capped = false; marksRevision = 0; movesRevision = 0;
    panel = Panel): JobHeld =
  state.followSuggestion(jobs, panel, g.breaks, g.rows, g.marks, g.moves,
    initSuggestSite(g.current, unit, offsetUnit, capped), marksRevision, movesRevision)

proc finished(jobs: Jobs; id: JobId): JobInfo =
  doAssert waitUntil(jobs.info(id).get.state in {jsDone, jsCancelled, jsFailed}),
    "the suggestion job did not finish"
  for job in jobs.takeFinished():
    if job.id == id: return job
  raise newException(AssertionDefect, "the suggestion job's end was missing")

proc answer(g: Gather; jobs: Jobs; unit = suMetres; offsetUnit = suMetres;
    capped = false): StationSuggestion =
  var state: SuggestState
  let held = g.submit(state, jobs, unit, offsetUnit, capped)
  doAssert held.job != NoJob and held.pin != nil, "the receiver gather did not queue a fit"
  doAssert jobs.info(held.job).get.spec.lane == jlBackground, "the fit must use a background lane"
  let job = jobs.finished(held.job)
  doAssert job.state == jsDone, job.error
  state.finishSuggestion(job)
  state.suggestion(Panel).get

proc main*() =
  var jobs = initJobs()
  defer: discard jobs.stop()

  block displaced:
    let a = gather().answer(jobs)
    let f = a.fit
    doAssert f.why == sfSuggested, "the displaced receiver needs a suggestion"
    doAssert f.used == 160 and f.leftOut == 0, "the full ring should be used"
    let angle = degToRad(f.ellipseBearing)
    let (dx, dy) = (30 - f.x, -20 - f.y)
    let major = (dx * sin(angle) + dy * cos(angle)) / f.semiMajorM
    let minor = (dx * cos(angle) - dy * sin(angle)) / f.semiMinorM
    doAssert major * major + minor * minor <= 1, "the true position lies within the ellipse"
    doAssert abs(f.moveBy - sqrt(1300.0)) < 2 and abs(f.bearing - 123.69) < 3,
      "movement is measured from the recorded position"
    let words = a.suggestWords
    for part in ["Easting", "northing", "bearing", "picks' scatter", "160 picks used",
        "all beyond 50.0 m offset", "shots span", "RMS residuals", "ms per km",
        "if the shots' delays do not slope across the spread"]:
      doAssert part in words, "missing suggestion words: " & part
    doAssert "95%" notin words and "95 %" notin words, "the ellipse words should describe scatter"
    doAssert a.suggestedPosition.isSome, "the fit has a project-grid position"

  block slopingDelays:
    var g = gather(dx = 0, dy = 0)
    for i, t in g.breaks.pickMs.mpairs:
      t += 20 * g.rows[i].srcX / 1000
    let a = g.answer(jobs)
    let words = a.suggestWords
    const prefix = "A shot-delay slope of about "
    let at = words.find(prefix)
    doAssert a.fit.why == sfSuggested and at >= 0, "sloping shot delays can mimic displacement"
    let first = at + prefix.len
    let last = words.find(" ms per km", first)
    doAssert last > first and abs(parseFloat(words[first ..< last]) - 20) < 6,
      "the reported slope should explain the apparent displacement: " & words

  block slopeBearing:
    proc slopeWords(slopeX, slopeY: float64; jobs: Jobs): string =
      var g = gather(dx = 0, dy = 0)
      for i, t in g.breaks.pickMs.mpairs:
        t += (slopeX * g.rows[i].srcX + slopeY * g.rows[i].srcY) / 1000
      result = g.answer(jobs).suggestWords
    for (slopeX, slopeY, bearing) in [(20.0, 0.0, 90.0), (-20.0, 0.0, 270.0),
        (0.0, -20.0, 180.0)]:
      let words = slopeWords(slopeX, slopeY, jobs)
      const prefix = " ms per km, later toward bearing "
      let at = words.find(prefix)
      doAssert at >= 0, "the slope must name its bearing: " & words
      let first = at + prefix.len
      let last = words.find(" degrees", first)
      doAssert last > first and abs(parseFloat(words[first ..< last]) - bearing) < 4,
        "the slope's bearing is where the shots are late: " & words

  block oneSide:
    let a = gather(arc = PI / 3).answer(jobs)
    doAssert a.fit.why == sfOneSided and "one side only" in a.suggestWords,
      "one-sided shots cannot resolve the receiver position"
    doAssert a.suggestedPosition.isNone, "an inconclusive fit must not offer a position"

  block few:
    let a = gather(n = 12).answer(jobs)
    doAssert a.fit.why == sfTooFew and "12 picks used" in a.suggestWords and
      "20 are needed" in a.suggestWords, "twelve shots are too few"

  block inPlace:
    let a = gather(dx = 0, dy = 0).answer(jobs)
    doAssert a.fit.why == sfInPlace and "No resolved move" in a.suggestWords and
      a.suggestedPosition.isNone, "an in-place fit must not offer a move"

  block alongLine:
    var g = gather(n = 0)
    for i in 0 ..< 60:
      let x = float64(200 + i * 30) * (if i mod 2 == 0: 1.0 else: -1.0)
      g.addShot(x, 0, 30, 0, 3 * sin(float64(i) * 23))
    let a = g.answer(jobs)
    doAssert a.fit.why == sfAlongLine and "lie along a line" in a.suggestWords,
      "a source line does not resolve a two-dimensional position"

  block beyondReach:
    var g = gather(dx = 85)
    g.breaks.rule.guideWindowMs = 20
    let a = g.answer(jobs)
    doAssert a.fit.why == sfBeyondReach and "within 36." in a.suggestWords,
      "the shown guide window bounds the reach"

  block noBetter:
    var g = gather()
    for t in g.breaks.pickMs.mitems:
      t = 45
    let a = g.answer(jobs)
    doAssert a.fit.why == sfNoBetter and "could not resolve a better position" in a.suggestWords,
      "a flat arrival time cannot resolve a better position: " & a.suggestWords

  block marked:
    var g = gather()
    let t = int64(g.breaks.first)
    g.marks = @[PickMark(trace: t, verdict: pvBad), PickMark(trace: t + 1, verdict: pvBad),
      PickMark(trace: t + 2, verdict: pvCannotJudge), PickMark(trace: t + 3, verdict: pvGood),
      PickMark(trace: t + 3, pickMs: some(999.0)), PickMark(trace: t + 4, pickMs: some(888.0)),
      PickMark(trace: t + 4, verdict: pvCannotJudge), PickMark(trace: t + 5, verdict: pvGood)]
    let a = g.answer(jobs)
    doAssert a.fit.used == 155, "every one of the five marked traces must be excluded once"
    doAssert "2 replaced picks, 2 marked bad, 1 marked cannot judge" in a.suggestWords,
      "five excluded marks should be counted by reason"

  block ineligible:
    var g = gather()
    g.breaks.confidence[0] = 0.1
    g.breaks.pickMs[1] = NaN
    g.breaks.skipped[2] = srUnit
    g.rows[3].srcY = NaN
    g.rows.setLen(g.rows.len - 1)
    g.breaks.headerDiffers = true
    let a = g.answer(jobs, capped = true)
    doAssert a.fit.used == 155 and a.fit.leftOut == 5, "invalid picks and positions are skipped"
    for part in ["2 without a confident pick", "1 with an offset in another unit",
        "2 with missing positions", "header offsets differ", "reached its cap"]:
      doAssert part in a.suggestWords, "missing evidence words: " & part

  block shownPick:
    var g = gather()
    g.breaks.geometry.firstMs = @[g.breaks.pickMs[0]]
    g.breaks.geometry.firstConf = @[0.97]
    g.breaks.rule.firstPick = @[true]
    g.breaks.pickMs[0] = NaN
    g.breaks.confidence[0] = 0.0
    doAssert g.answer(jobs).fit.used == 160, "use the confident automatic pick that is shown"

  block outlier:
    var g = gather()
    g.breaks.pickMs[0] += 300
    let a = g.answer(jobs)
    doAssert a.fit.used == 159 and "1 rejected by the fit" in a.suggestWords,
      "the fit's own rejections should be counted separately"

  block twoLines:
    var g = gather()
    g.breaks.given = BreakModel(source: bmGiven, v1: 850, v2: 1800, crossover: 600)
    g.addShot(590, 0, 30, -20)
    g.addShot(650, 0, 30, -20)
    g.addShot(0, 651, 30, -20)
    let given = g.answer(jobs)
    doAssert given.fit.used == 161 and given.fit.leftOut == 2 and
      "beyond 650.0 m offset" in given.suggestWords,
      "the shown crossover plus the margin excludes the earlier branch and boundary"
    g.breaks.isGiven = false
    g.breaks.hasFit = true
    g.breaks.fit.v1 = 850
    g.breaks.fit.v2 = 1800
    g.breaks.fit.crossover = 600
    doAssert g.answer(jobs).fit.used == 161, "use the fitted crossover when it is shown"
    g.breaks.fit.crossover = 600 / 0.3048
    doAssert g.answer(jobs, offsetUnit = suFeet).fit.used == 161,
      "convert the model crossover from its offset unit before applying the margin"

  block refit:
    var g = gather(dx = 84)
    g.breaks.given = BreakModel(source: bmGiven, v1: 850, v2: 1800, crossover: 600)
    g.addShot(700, 0, 84, -20)
    g.addShot(-600, 0, 84, -20)
    g.addShot(-601, 0, 84, -20)
    let a = g.answer(jobs)
    doAssert a.fit.why == sfSuggested and abs(a.fit.x - 84) < 2 and
      abs(a.fit.moveBy - hypot(84.0, 20.0)) < 2 and abs(a.fit.bearing - 103.4) < 3,
      "a refit in place is a suggestion measured from the original position"
    doAssert a.fit.used == 162 and "offset from the first suggestion" in a.suggestWords,
      "the second fit must rebuild the offset mask around the first suggestion"

  block refusedRefit:
    var g = gather(n = 0)
    g.breaks.given = BreakModel(source: bmGiven, v1: 850, v2: 1800, crossover: 600)
    for i in 0 ..< 20:
      let angle = 2 * PI * float64(i) / 20
      let radius = float64(670 + (i * 17 mod 85))
      g.addShot(radius * cos(angle), radius * sin(angle), 84, -20, 2 * sin(float64(i) * 23))
    let a = g.answer(jobs)
    doAssert a.fit.why == sfTooFew and a.suggestedPosition.isNone and
      "from the first suggestion" in a.suggestWords,
      "a refused refit must discard the first suggestion: " & a.suggestWords

  block datedMove:
    var g = gather()
    g.moves.add StationMove(station: stationKey(10, 40, 1), x: 0, y: 0, fromTime: some(50.0))
    for i in 0 ..< 12:
      g.rows[i].time = 25
      g.rows[i].rcvX = -40
    g.rows[12].time = 25 # The earlier position happens to have the same coordinates on this row.
    g.rows[13].rcvX = -40
    let a = g.answer(jobs)
    doAssert a.fit.used == 146 and "14 under another receiver position" in a.suggestWords,
      "dated positions must not be pooled, even when they share coordinates"

  block datedMoveOnStampedRows:
    # The move starts at the shot of every row, whose keys give the time of a first sample 6 ms
    # before it: all of them are under the move.
    const ShotUs = 100_000_000'i64
    var g = gather()
    g.moves.add StationMove(station: stationKey(10, 40, 1), x: 0, y: 0, fromTime: some(100.0))
    proc stamp(k: var TraceKeys; startMs: float64) =
      let us = ShotUs + int64(startMs * 1000)
      (k.t0Ms, k.time) = (startMs, float64(us) / 1e6)
      k.noteRecordedTime(toFirstSample, us)
    g.current.stamp(-6)
    for i, row in g.rows.mpairs: row.stamp(if i mod 2 == 0: -6 else: 6)
    let a = g.answer(jobs)
    doAssert a.fit.used == 160, "traces of the moved station were left out: " & a.suggestWords

  block pendingMoveRefresh:
    var g = gather()
    g.moves.add StationMove(station: stationKey(10, 40, 1), x: 15, y: 0, fromTime: some(50.0))
    let oldKeys = g.answer(jobs)
    doAssert oldKeys.fit.why == sfTooFew and oldKeys.fit.used == 0,
      "traces at the previous coordinates must not be fitted after a move"
    for row in g.rows.mitems:
      row.rcvX = 15
    let refreshed = g.answer(jobs)
    doAssert refreshed.fit.why == sfSuggested and abs(refreshed.fit.moveBy - 25.0) < 2,
      "the displacement must be measured from the position in force"

  block refreshedPositions:
    var state: SuggestState
    var g = gather()
    g.moves.add StationMove(station: stationKey(10, 40, 1), x: 15, y: 0, fromTime: some(50.0))
    let stale = g.submit(state, jobs)
    state.finishSuggestion(jobs.finished(stale.job))
    doAssert stale.pin != nil and state.suggestion(Panel).get.fit.why == sfTooFew,
      "the gather still carries the previous coordinates"
    for row in g.rows.mitems:
      row.rcvX = 15
    let refreshed = g.submit(state, jobs)
    doAssert refreshed.job != NoJob, "refreshed coordinates must ask again"
    doAssert state.suggestion(Panel).isNone, "the previous coordinates' answer must not stay"
    state.finishSuggestion(jobs.finished(refreshed.job))
    doAssert refreshed.pin != nil and state.suggestion(Panel).get.fit.why == sfSuggested,
      "the refreshed coordinates must be fitted"

  block positionFields:
    var state: SuggestState
    var g = gather(n = 30)
    g.rows[7].srcX = NaN
    var held = g.submit(state, jobs)
    state.finishSuggestion(jobs.finished(held.job))
    doAssert g.submit(state, jobs).job == NoJob, "an unknown position is not a changed one"
    template changed(field: untyped; value: untyped) =
      g.rows[20].field = value
      held = g.submit(state, jobs)
      doAssert held.job != NoJob, "a trace's changed " & astToStr(field) & " must ask again"
      state.finishSuggestion(jobs.finished(held.job))
    changed(srcX, 1.0)
    changed(srcY, 1.0)
    changed(rcvX, 1.0)
    changed(rcvY, 1.0)
    changed(rcvLine, 11.0)
    changed(rcvPoint, 41.0)
    changed(rcvIndex, 2'i16)
    changed(time, 101.0)

  block units:
    let angles = gather().answer(jobs, unit = suDegrees)
    doAssert angles.suggestedPosition.isNone and "angles, not lengths" in angles.suggestWords,
      "angular coordinates must be refused"
    let unknown = gather().answer(jobs, offsetUnit = suNotGiven)
    doAssert "known length unit" in unknown.suggestWords, "the offset unit must be known"
    let feet = gather(scale = 0.3048).answer(jobs, unit = suFeet, offsetUnit = suFeet)
    let p = feet.suggestedPosition.get
    doAssert abs(p.x * 0.3048 - 30) < 2 and abs(p.y * 0.3048 + 20) < 2 and
      "beyond 164.0 ft" in feet.suggestWords, "coordinates and lengths must use the project unit"

    for unit in [suDegrees, suArcSeconds, suDms]:
      doAssert "The positions are angles, not lengths." in
        gather(n = 1).answer(jobs, unit = unit).suggestWords, "no angle is a length: " & $unit
    doAssert "1 trace left out." in gather(n = 1).answer(jobs, unit = suDms).suggestWords,
      "one trace is not a plural"

  block noPicksUsed:
    var g = gather()
    for row in g.rows.mitems:
      row.rcvX = -40
    let elsewhere = g.answer(jobs).suggestWords
    doAssert "beyond" notin elsewhere and "0 picks used. 160 traces left out." in elsewhere and
      "160 under another receiver position" in elsewhere,
      "no pick used is no pick beyond an offset: " & elsewhere
    g = gather()
    g.breaks.given = BreakModel(source: bmGiven, v1: 850, v2: 1800, crossover: 5000)
    let near = g.answer(jobs).suggestWords
    doAssert "beyond" notin near and "160 at or inside 5050.0 m offset" in near,
      "the starting offset is still named when it leaves every pick out: " & near

  block countOfOne:
    var g = gather()
    g.marks = @[PickMark(trace: int64(g.breaks.first), pickMs: some(999.0))]
    let replaced = g.answer(jobs).suggestWords
    doAssert "159 picks used, all beyond" in replaced and "1 trace left out." in replaced and
      "Left out were 1 replaced pick." in replaced, "one is not a plural: " & replaced
    doAssert "1 pick used, beyond 50.0 m offset. 0 traces left out." in
      gather(n = 1).answer(jobs).suggestWords, "one pick is not a plural"

  block missingModelOrReceiver:
    var g = gather()
    g.breaks.isGiven = false
    g.breaks.hasFit = true
    g.breaks.fit.v1 = 1800
    g.breaks.passNote = "The fit is untrusted."
    doAssert "no trusted model" in g.answer(jobs).suggestWords, "an untrusted model is refused"
    g.breaks.modelMs = newSeq[float64](g.rows.len)
    for k in g.rows: g.breaks.offsetAbs.add hypot(k.srcX, k.srcY)
    let automatic = g.breaks
    g.breaks = automatic.withModel(BreakModel(source: bmGiven, v1: 850, v2: 1800, crossover: 600))
    doAssert g.breaks.isGiven and g.breaks.passNote.len > 0, "the automatic pass's note stays"
    let given = g.answer(jobs)
    doAssert given.fit.why == sfSuggested and "beyond 650.0 m offset" in given.suggestWords,
      "a given model is used whatever the automatic pass left: " & given.suggestWords
    g.breaks = automatic
    g.current.rcvX = NaN
    doAssert "position in force is missing" in g.answer(jobs).suggestWords,
      "a missing receiver position is refused"

  block stale:
    var state: SuggestState
    var g = gather()
    let first = g.submit(state, jobs)
    let before = jobs.finished(first.job)
    doAssert before.state == jsDone and first.pin != nil
    doAssert g.submit(state, jobs).job == NoJob, "the same input key should reuse the job"
    g.marks.add PickMark(trace: int64(g.breaks.first), verdict: pvBad)
    let second = g.submit(state, jobs, marksRevision = 1)
    let endSecond = jobs.finished(second.job)
    state.finishSuggestion(before)
    doAssert state.suggestion(Panel).isNone, "an older generation must not publish"
    state.finishSuggestion(endSecond)
    doAssert second.pin != nil and state.suggestion(Panel).get.fit.used == 159,
      "the newest generation must publish"
    let third = g.submit(state, jobs, marksRevision = 1, movesRevision = 1)
    let endThird = jobs.finished(third.job)
    state.clearSuggestion(jobs, Panel)
    state.finishSuggestion(endThird)
    doAssert third.pin != nil and state.suggestion(Panel).isNone,
      "a closed gather must drop its unfinished answer"

  block cancelled:
    setJobHook(pauseFit)
    defer:
      releaseFit.open()
      setJobHook(nil)
    for closing in [false, true]:
      fitStarted.close()
      releaseFit.close()
      var state: SuggestState
      let held = gather().submit(state, jobs)
      doAssert waitUntil(fitStarted.isOpen), "the background job did not start"
      if closing: state.clearSuggestion(jobs, Panel)
      else: discard jobs.cancel(held.job)
      releaseFit.open()
      let ended = jobs.finished(held.job)
      doAssert held.pin != nil and ended.state == jsCancelled, "the running fit was not cancelled"
      state.finishSuggestion(ended)
      doAssert state.suggestion(Panel).isNone, "a cancelled fit must not publish an answer"

  block shownGather:
    var state: SuggestState
    var g = gather()
    g.breaks.receiverGather = false
    doAssert g.submit(state, jobs).job == NoJob, "a shot record must not queue a receiver fit"
    g.breaks.receiverGather = true
    g.breaks.state = bkComputing
    doAssert g.submit(state, jobs).job == NoJob, "unfinished picks must not queue a fit"
    g.breaks.state = bkDone
    g.breaks.guided = gdMaking
    doAssert g.submit(state, jobs).job == NoJob, "picks guided by another model must wait"

when isMainModule:
  main()
