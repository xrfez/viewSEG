## The jobs of a reference archive. Each runs off the UI thread: a reference
## is a file, and the trace it is stored from is read from a seismic file.
## What they find is posted as `mkReferences`.

import std/[os, strutils]
import parseSEG
import analysis, analysisreader, filesystem, inbox, jobs, processing, references, threads

proc post(to: Poster; job: JobId; news: ReferenceNews) =
  clearCycleRoots()
  to.post Msg(job: job, kind: mkReferences, refNews: news)

proc failed(to: Poster; job: JobId; home, msg: string; main = false; broken = false) =
  var news = ReferenceNews(home: home, main: main, act: raFailed, failure: msg,
    indexBroken: broken)
  try:
    news.index = loadIndex(home)
  except CatchableError:
    discard
  post(to, job, news)

proc listWork*(folder: string; main: bool; to: Poster): JobWork {.jobMaker.} =
  ## Reads the archive in `folder`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading the reference archive"
    var news = ReferenceNews(home: folder, main: main, act: raListed)
    try:
      news.index = loadIndex(folder)
      if news.index.problems.len > 0:
        news.failure = news.index.problems.join("; ")
    except CatchableError as e:
      news.act = raFailed
      news.failure = e.msg
    post(to, ctx.id, news)

proc storeWork*(file: ptr SeismicFile; path: string; size: int64; trace: int;
    fromMs, toMs, intervalUs, record: float64; fileName, name, folder: string;
    traceShown: int; flip: bool; shiftMs, phaseDeg: float64; repair: IndexRepair;
    to: Poster): JobWork {.jobMaker.} =
  ## Reads trace `trace` of the open file as recorded, turns it over when `flip` (the
  ## trace's own reversal), then moves it by `shiftMs` (`applyStoredShift`, positive
  ## later): no filter of any kind, nothing of the plot's. Cuts it to `fromMs` .. `toMs`
  ## (`toMs` below 0: the trace's end), turns the cut over when `phaseDeg` is 180, and
  ## stores it in the archive `folder`, its index handled as `repair` says. An index
  ## refused with `BrokenIndexError` is posted with `indexBroken`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading the trace"
    try:
      var samples: seq[float32] = @[]
      var us = intervalUs
      {.cast(gcsafe).}:
        samples = readRawTrace(file, path, trace)
        if not (us > 0 and us < Inf):
          let k = file[].traceKeys(trace)
          us = if k.intervalUs > 0 and k.intervalUs < Inf: k.intervalUs
               else: file[].sampleIntervalUs(trace)
      if samples.len == 0:
        raise newException(IOError, "the trace could not be read")
      if not (us > 0 and us < Inf):
        raise newException(ValueError, "the trace has no sample interval")
      if flip:
        for v in samples.mitems: v = -v
      let dt = us / 1000.0
      applyStoredShift(samples, shiftMs, dt)
      let cut = turnedOver(cutSamples(samples, us, fromMs, toMs), PilotRule(phaseDeg: phaseDeg))
      if cut.len == 0:
        raise newException(ValueError, "the window holds no sample")
      let usedFrom = max(fromMs, 0.0)
      let usedTo = if toMs < 0: float64(samples.len - 1) * dt
                   else: min(toMs, float64(samples.len - 1) * dt)
      let origin = ReferenceOrigin(generated: false, fileName: fileName, record: record,
        trace: traceShown, fromMs: usedFrom, toMs: usedTo)
      ctx.setPhase "storing the reference"
      let id = storeSamples(folder, name, us, cut, origin, repair)
      var news = ReferenceNews(home: folder, act: raStored, id: id, name: name.strip,
        index: loadIndex(folder))
      post(to, ctx.id, news)
    except BrokenIndexError as e:
      failed(to, ctx.id, folder, e.msg, broken = true)
    except CatchableError as e:
      failed(to, ctx.id, folder, e.msg)

proc generateWork*(g: GeneratedReference; folder: string; repair: IndexRepair;
    to: Poster): JobWork {.jobMaker.} =
  ## Makes the sweep `g` names and stores it, the index handled as `repair`
  ## says (`storeWork`). A sweep too long for processSEG is refused before any
  ## sample is made.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "generating the reference"
    try:
      let tooLong = sweepTooLong(g)
      if tooLong.len > 0:
        raise newException(ValueError, tooLong)
      let samples = generateSamples(g)
      let name = if not g.name.isEmptyOrWhitespace: g.name.strip else: defaultGenerateName(g)
      let origin = ReferenceOrigin(generated: true, law: g.law, f1Hz: g.f1Hz, f2Hz: g.f2Hz,
        durationMs: g.durationMs, dtMs: g.dtMs, taperStartMs: max(g.taperStartMs, 0.0),
        taperEndMs: max(g.taperEndMs, 0.0), taperShape: g.taperShape,
        taperParam: g.taperParam, phaseDeg: g.phaseDeg,
        amplitude: (if g.amplitude > 0: g.amplitude else: 1.0), boostDb: g.boostDb,
        filter: g.filter)
      let id = storeSamples(folder, name, g.dtMs * 1000, samples, origin, repair)
      var news = ReferenceNews(home: folder, act: raGenerated, id: id, name: name,
        index: loadIndex(folder))
      post(to, ctx.id, news)
    except BrokenIndexError as e:
      failed(to, ctx.id, folder, e.msg, broken = true)
    except CatchableError as e:
      failed(to, ctx.id, folder, e.msg)

proc renameWork*(folder, id, name: string; to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "renaming the reference"
    try:
      renameIn(folder, id, name)
      var news = ReferenceNews(home: folder, act: raRenamed, id: id, name: name.strip,
        index: loadIndex(folder))
      post(to, ctx.id, news)
    except CatchableError as e:
      failed(to, ctx.id, folder, e.msg)

proc deleteWork*(folder, id: string; to: Poster): JobWork {.jobMaker.} =
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "deleting the reference"
    try:
      let name = deleteIn(folder, id)
      var news = ReferenceNews(home: folder, act: raDeleted, id: id, name: name,
        index: loadIndex(folder))
      post(to, ctx.id, news)
    except CatchableError as e:
      failed(to, ctx.id, folder, e.msg)

proc viewWork*(folder, file, id, name: string; window: int; fromMs: float64;
    to: Poster): JobWork {.jobMaker.} =
  ## Reads one reference and its amplitude spectrum, for its window.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading the reference"
    try:
      if not singleFileName(file):
        raise newException(ValueError, "the reference names a file outside the archive")
      let (samples, us) = readReferenceFile(folder / file)
      if samples.len == 0:
        raise newException(ValueError, "the reference file has no sample")
      let dt = if us > 0: us / 1000 else: 0.0
      let spec = amplitudeOf(samples, dt)
      var ys = newSeq[float64](samples.len)
      for i, v in samples: ys[i] = float64(v)
      var news = ReferenceNews(home: folder, act: raViewed, id: id, name: name,
        window: window, fromMs: fromMs, dtMs: dt, ys: ys, hz: spec.hz, amps: spec.amp,
        index: loadIndex(folder), pilotTrace: -1)
      post(to, ctx.id, news)
    except CatchableError as e:
      var news = ReferenceNews(home: folder, act: raFailed, id: id, name: name,
        window: window, failure: e.msg, pilotTrace: -1)
      post(to, ctx.id, news)

proc copyWork*(fromFolder, toFolder, id: string; to: Poster): JobWork {.jobMaker.} =
  ## Copies a reference of the main archive into the project's.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "copying the reference"
    try:
      let newId = copyInto(fromFolder, toFolder, id)
      let index = loadIndex(toFolder)
      let i = index.findId(newId)
      let name = if i >= 0: index.entries[i].name else: ""
      var news = ReferenceNews(home: toFolder, act: raCopied, id: newId, name: name,
        index: index)
      post(to, ctx.id, news)
    except CatchableError as e:
      failed(to, ctx.id, toFolder, e.msg)

proc pilotRuleWork*(rule: PilotRule; folder: string; to: Poster): JobWork {.jobMaker.} =
  ## Stores the rule `rule` names (no sample is read).
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "storing a trace of each record"
    try:
      let name = if not rule.name.isEmptyOrWhitespace: rule.name.strip else: defaultPilotName(rule)
      let id = storePilotRule(folder, rule)
      var news = ReferenceNews(home: folder, act: raRuleStored, id: id, name: name,
        index: loadIndex(folder))
      post(to, ctx.id, news)
    except CatchableError as e:
      failed(to, ctx.id, folder, e.msg)

proc pilotWork*(file: ptr SeismicFile; path: string; size: int64; trace: int;
    rule: PilotRule; flip: bool; shiftMs: float64; record: string; surveyTrace, window: int;
    key, name, folder: string; to: Poster): JobWork {.jobMaker.} =
  ## Reads trace `trace` of the open file as recorded, turns it over when `flip` (the
  ## trace's own reversal), then moves it by `shiftMs` (`applyStoredShift`, positive
  ## later): no filter, nothing of the plot's (no plot filter, no reverse-all, no gain).
  ## Cuts the window `rule` names and applies the rule's phase (180 turns the cut over).
  ## For a reference window (`window` above 0) it posts `raViewed`; else `raPilotShown`
  ## for the Generate dialog's preview, with the amplitude spectrum in dB in `amps`. A
  ## trace or window that is not there is said in `failure`.
  result = proc (ctx: JobContext) {.gcsafe.} =
    ctx.setPhase "reading this record's reference"
    let preview = window <= 0
    var news = ReferenceNews(home: folder, act: (if preview: raPilotShown else: raViewed),
      key: key, name: name, window: window, record: record, pilotTrace: surveyTrace)
    try:
      var samples: seq[float32] = @[]
      var us = 0.0
      {.cast(gcsafe).}:
        samples = readRawTrace(file, path, trace)
        let k = file[].traceKeys(trace)
        us = if k.intervalUs > 0 and k.intervalUs < Inf: k.intervalUs
             else: file[].sampleIntervalUs(trace)
      if samples.len == 0:
        raise newException(IOError, "the trace could not be read")
      let dt = if us > 0 and us < Inf: us / 1000 else: 0.0
      if flip:
        for v in samples.mitems: v = -v
        news.note = "the recorded trace, reversed (its own reversal)"
      applyStoredShift(samples, shiftMs, dt)
      let (cut0, problem) = cutPilot(samples, dt, rule, record)
      let cut = turnedOver(cut0, rule)
      if rule.phaseDeg == 180:
        news.note = (if news.note.len > 0: news.note & ", " else: "the recorded trace, ") &
          "turned again by the 180 deg phase"
      if problem.len > 0:
        news.failure = problem
      else:
        news.dtMs = dt
        news.fromMs = max(rule.startMs, 0.0)
        news.pilotTrace = surveyTrace
        news.pilotTraceMs = traceLengthMs(samples.len, dt)
        news.pilotFrom = news.fromMs
        news.pilotTo = news.fromMs + float64(cut.len - 1) * dt
        if preview:
          let spec = previewSpectrum(cut, dt)
          news.hz = spec.hz
          news.amps = spec.db
          news.ys = newSeq[float64](cut.len)
          for i, v in cut: news.ys[i] = float64(v)
        else:
          let spec = amplitudeOf(cut, dt)
          news.hz = spec.hz
          news.amps = spec.amp
          news.ys = newSeq[float64](cut.len)
          for i, v in cut: news.ys[i] = float64(v)
    except CatchableError as e:
      news.failure = e.msg
    post(to, ctx.id, news)
