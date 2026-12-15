## The analysis windows (New plot) in `AppState`: opened from a plot's
## traces, asked of their reader (`core/analysisreader`), following the
## plot they came from the way the spectrum windows do (`sameFollow`),
## closed. Included in `core/state`, after the spectrum windows, whose
## helpers it shares.


proc holdPlotCursor(state: var AppState; cmd: Command) =
  ## `ckPlotCursor`: where an analysis window's cursor is held (by its
  ## keys, or an agent); let go (`held` false), it follows the pointer.
  let w = state.findPlot(cmd.plot)
  if w < 0:
    state.ignore(cmd, "there is no plot window " & $cmd.plot)
    return
  state.plots[w].cursor = cmd.plotCursor
  state.plots[w].cursorOn = cmd.plotCursorOn
  inc state.plots[w].revision

proc closePlot(state: var AppState; cmd: Command) =
  ## `ckClosePlot`: the window goes, its work with it.
  let w = state.findPlot(cmd.plot)
  if w < 0:
    state.ignore(cmd, "there is no plot window " & $cmd.plot)
    return
  if not state.analysisReader.isNil: state.analysisReader.cancel(cmd.plot)
  var files: seq[SessionId] = @[]
  var mentioned: seq[int] = @[]
  if state.plots[w].traces.len > 0: mentioned.add state.plots[w].traces[0]
  for t in mentioned:
    let i = state.findTrace(t)
    if i >= 0: files.add state.sessions[i].id
  state.plots.delete w
  # a file kept open for it alone, which no plot shows, goes with it
  for f in files:
    if not state.panels.anyIt(it.layers.anyIt(it.shows(f))) and not state.plotsUse(f) and
        not state.spectraUse(f):
      let i = state.findSession(f)
      if i >= 0: state.closeSession(i, quiet = true)

proc takeAnalysis(state: var AppState; m: sink Msg) =
  ## Numbers for a window still open, newer than those it shows.
  let w = state.findPlot(m.analysis.id)
  if w >= 0 and m.analysis.gen >= state.plots[w].since and
      m.analysis.gen <= state.plots[w].asked and m.analysis.gen > state.plots[w].result.gen:
    template pw: untyped = state.plots[w]
    pw.waiting = m.analysis.gen < pw.asked
    pw.result = move m.analysis
    inc pw.revision
    if pw.result.warning.len > 0 and pw.result.problem.len == 0 and pw.traces.len > 0:
      # said in Messages once for the file, not at every redraw of the window
      let i = state.findTrace(pw.traces[0])
      if i >= 0:
        let key = state.sessions[i].path & "\n" & pw.result.warning
        if key notin state.unmatched:
          state.unmatched.incl key
          state.log.add(sevWarning, state.sessions[i].name,
            state.sessions[i].name & ": " & pw.result.warning.replace("\n", "; ") & ".")

proc gatherFile(state: AppState; k, i: int): seq[int] =
  ## The gather's traces in file order, auxiliary ones included.
  result = @[]
  if state.panels[k].layers.len == 0: return
  let s = state.sessions[i]
  let g = state.panels[k].layers[0].source.gather
  if g in 0 ..< s.gathers.len:
    for t in s.gathers[g].traces: result.add t

func recordHasAux(state: AppState; k, i: int): bool =
  ## Whether the record on show has an auxiliary trace (a pilot, a time break).
  let s = state.sessions[i]
  let f = s.filePtr
  if state.panels[k].layers.len == 0: return false
  let g = state.panels[k].layers[0].source.gather
  if g notin 0 ..< s.gathers.len: return false
  for t in s.gathers[g].traces:
    if t in 0 ..< f[].len and not isSeismic(f[].index, t): return true
  false

proc firstSweep(state: AppState; k, i: int): int =
  ## The record's sweep (trace code 6), else its first auxiliary trace; -1
  ## for none. The keys are the file's, already read.
  result = -1
  let s = state.sessions[i]
  let f = s.filePtr
  if state.panels[k].layers.len == 0: return
  let g = state.panels[k].layers[0].source.gather
  if g notin 0 ..< s.gathers.len: return
  var aux = -1
  for t in s.gathers[g].traces:
    if t in 0 ..< f[].len and not isSeismic(f[].index, t):
      if aux < 0: aux = t
      if f[].traceKeys(t).traceCode == SweepTraceCode: return t
  result = aux

proc selectedHere(state: AppState; i: int; order: openArray[int]): seq[int] =
  ## Selected traces of the record `order` lists, in that order.
  result = @[]
  if not state.selection.anySelected: return
  let base = state.sessions[i].base
  for t in order:
    if base + t in state.selection.selected: result.add t

proc noReferenceWords(s: Session): string =
  ## Which reference a record lacks: a signature file or a converter's SEG-Y has no recorded
  ## reference, a seismic record has no aux reference.
  "this record has no " & (if s.holdsRecordedReference: "recorded reference" else: "aux reference")

proc defaultOf(state: AppState; view: AnalysisView; k, i: int; order: seq[int]):
    (seq[int], string) =
  ## What `view` shows of the record with no selection, and why it cannot
  ## when the record has nothing for it.
  case view
  of avEnvelope, avPhase:
    if order.len == 0: return (@[], "the plot shows no trace")
    (@[order[0]], "")
  of avSpectrogram, avCorrelation, avOrientation:
    if order.len == 0: return (@[], "the plot shows no trace")
    var traces = order
    state.shapeOpened(view, i, traces)
    (traces, "")
  of avVibrator:
    let pilot = state.firstSweep(k, i)
    if pilot < 0: return (@[], noReferenceWords(state.sessions[i]))
    var traces = @[pilot]
    state.shapeOpened(avVibrator, i, traces)
    (traces, "")
  of avFk:
    var seismic: seq[int] = @[]
    let s = state.sessions[i]
    let f = s.filePtr
    let src = if order.len > 0: order else: state.gatherFile(k, i)
    for t in src:
      if t in 0 ..< f[].len and isSeismic(f[].index, t): seismic.add t
    if seismic.len < MinFkTraces:
      return (@[], "an f-k needs " & $MinFkTraces & " traces at least; this record has " &
        $seismic.len)
    if seismic.len > MaxPlotTraces: seismic.setLen MaxPlotTraces
    (seismic, "")

proc followFilters(state: var AppState; w, k: int) =
  ## Window `plots[w]`, not frozen, follows the plot's filters and the kills
  ## of the traces it already shows, and a reversal of one of them or
  ## reverse-all. `sameFollow` is the spectrum windows' comparison. A
  ## correlation's reference is the chosen one, followed in `followPlots`.
  template pw: untyped = state.plots[w]
  let i = state.findTrace(if pw.traces.len > 0: pw.traces[0] else: -1)
  if i < 0 or state.panels[k].layers.len == 0: return
  if pw.view in {avCorrelation, avEnvelope} and state.pilotFollowKey(w) != pw.pilotKey:
    # the pilot of the record was reversed, killed or given a filter of its own
    if state.askPlot(w): return
  let pr = spectrumFilters(state.panels[k])
  let s = state.sessions[i]
  var fileTraces: seq[int] = @[]
  for t in pw.traces:
    if t in s: fileTraces.add t - s.base
  let e = state.editsAt(s.path)
  var killed = state.killedOf(i, e, fileTraces)
  killed.sort()
  let ownMoved = state.editsStamp(e) != pw.editsSeen and
    ownKeyOf(e, fileTraces, state.rulesRevision) != pw.ownKey
  let now = LiveKey(session: s.id, traces: fileTraces, processing: pr, killed: killed)
  let was = LiveKey(session: s.id, traces: fileTraces, processing: pw.processing,
    killed: pw.killed)
  if not sameFollow(now, was) or ownMoved:
    let kept = pw.processing
    pw.processing = pr
    if state.askPlot(w): pw.filters = filtersText(pr)
    else: pw.processing = kept
  elif state.editsStamp(e) != pw.editsSeen:
    pw.editsSeen = state.editsStamp(e)

proc repick(state: var AppState; w, k, i: int): bool =
  ## Chooses window `plots[w]`'s traces again from the plot (the selection,
  ## else what the view shows with none) and asks; true when that replaced
  ## the filter follow. A record that cannot feed the view is said, and the
  ## window stays open.
  let view = state.plots[w].view
  let order = state.gatherOrder(k, i)
  var seed = if view == avOrientation: newSeq[int]() else: state.selectedHere(i, order)
  var problem = ""
  if seed.len == 0:
    (seed, problem) = state.defaultOf(view, k, i, order)
  else:
    state.shapeOpened(view, i, seed)
    if view == avVibrator and not state.recordHasAux(k, i):
      problem = noReferenceWords(state.sessions[i])
    elif view == avFk and seed.len < MinFkTraces:
      problem = "an f-k needs " & $MinFkTraces & " traces at least; this record has " &
        $seed.len
  if problem.len > 0 or seed.len == 0:
    if problem.len == 0: problem = "the plot shows no trace"
    state.stampPick(w, k, i)
    state.blockPlot(w, i, problem)
    return true
  let s = state.sessions[i]
  if view == avVibrator:
    # a `.vib` window judging set A keeps to it as it follows; any other file is set B's
    if s.signature.kind != sgVib: state.plots[w].params.accelSet = asB
    seed = s.accelSetTraces(seed, state.plots[w].params.accelSet)
  var ids: seq[int] = @[]
  for t in seed: ids.add t + s.base
  template pw: untyped = state.plots[w]
  let pr = spectrumFilters(state.panels[k])
  if ids == pw.traces and pr == pw.processing:
    state.stampPick(w, k, i)
    return false
  let kept = pw.processing
  let oldTraces = pw.traces
  let oldFirst = pw.first
  let oldFile = pw.file
  let oldRecord = pw.record
  let oldRoles = pw.params.roles
  let oldTyped = (pw.params.targetPct, pw.params.forceHundredPct, pw.params.forceHundredUnit)
  let oldAt = if oldTraces.len > 0: state.findTrace(oldTraces[0]) else: -1
  let wasSignature = oldAt >= 0 and state.sessions[oldAt].isSignature
  pw.file = s.name
  pw.record = s.recordText(seed[0])
  pw.traces = ids
  if view == avVibrator:
    pw.params.roles = state.rolesOf(s, seed, oldRoles, s.name, pw.params.accelSet)
    if s.isSignature != wasSignature:
      # from another kind of file to a signature file, or back: the drive level and the 100 %
      # force are those a window of the new kind opens with (a signature file's: none typed,
      # then the one 100 % force of the project, else of this run)
      let kind = state.settings.plotOptions.vibrator
      pw.params.forceHundredPct = if s.isSignature: NaN else: kind.forceHundredPct
      pw.params.forceHundredUnit = ""
      pw.params.targetPct = if s.isSignature: NaN else: kind.targetPct
      if s.isSignature and state.hasVibProfileInEffect:
        pw.params.seedHundred(state.vibProfileInEffect)
        pw.params.targetPct = state.vibProfileInEffect.targetPct
      elif s.isSignature and not state.inProject:
        pw.params.seedHundred(state.sessionHundreds, fromProject = false)
    elif s.isSignature and oldAt >= 0:
      # another sweep, of any vibrator: the one 100 % force of the project's profile, else of
      # this run, whatever vibrator it was set on (it may have been set since the window opened)
      if state.hasVibProfileInEffect:
        pw.params.seedHundred(state.vibProfileInEffect)
      elif not state.inProject:
        pw.params.seedHundred(state.sessionHundreds, fromProject = false)
  pw.first = seed[0]
  pw.processing = pr
  if state.askPlot(w):
    pw.filters = filtersText(pr)
    state.stampPick(w, k, i)
    if oldRoles.source == rsHand and oldRoles.handFile != s.name and
        pw.params.roles.source == rsCodes:
      state.log.add(sevInfo, s.name, "The vibrator signature's roles are taken from this " &
        "file's trace identification codes; the roles chosen on " & oldRoles.handFile &
        " do not apply here.")
    return true
  pw.processing = kept
  pw.traces = oldTraces
  pw.first = oldFirst
  pw.file = oldFile
  pw.record = oldRecord
  pw.params.roles = oldRoles
  (pw.params.targetPct, pw.params.forceHundredPct, pw.params.forceHundredUnit) = oldTyped
  false

proc filesHeldByFollow*(state: AppState): seq[SessionId] =
  ## Files an unfrozen window still shows, taken before it follows, so one
  ## it follows away from can be closed.
  result = @[]
  for w in state.plots:
    if not w.frozen and w.traces.len > 0:
      let i = state.findTrace(w.traces[0])
      if i >= 0: result.add state.sessions[i].id
  for w in state.spectra:
    if not w.frozen and w.traces.len > 0:
      let i = state.findTrace(w.traces[0])
      if i >= 0: result.add state.sessions[i].id

proc releaseFollowed*(state: var AppState; before: seq[SessionId]) =
  ## A file an unfrozen window has followed away from, which no panel shows
  ## and no window still uses, is closed.
  for id in before:
    if state.findSession(id) >= 0 and not state.panels.anyIt(it.layers.anyIt(it.shows(id))) and
        not state.plotsUse(id) and not state.spectraUse(id):
      let i = state.findSession(id)
      if i >= 0: state.closeSession(i, quiet = true)

func spectrumMoved(state: AppState; w, k, i: int): bool =
  ## Whether the plot's choice of traces moved on since FFT window
  ## `spectra[w]` last followed it.
  template sw: untyped = state.spectra[w]
  template p: untyped = state.panels[k]
  let gather = if p.layers.len > 0: p.layers[0].source.gather else: -1
  sw.pickSession != int(state.sessions[i].id) or sw.pickGather != gather or
    sw.pickSelected != state.selection.selectedRevision or sw.pickOrder != p.orderGen or
    sw.pickSource != p.sourceGen or sw.pickShown != p.shown.len

proc blockSpectrum(state: var AppState; w, i: int; problem: string) =
  ## The FFT window stays open and says `problem`; nothing is asked.
  template sw: untyped = state.spectra[w]
  if not state.spectrumReader.isNil: state.spectrumReader.cancel(sw.id)
  let name = if i >= 0: state.sessions[i].name else: ""
  if sw.spectrum.problem == problem and sw.traces.len == 0 and not sw.waiting and sw.file == name:
    return
  sw.waiting = false
  sw.traces.setLen 0
  sw.file = name
  sw.record = ""
  sw.chosen = soNothing
  sw.spectrum = Spectrum(problem: problem)
  sw.since = state.spectrumGen + 1
  inc sw.revision

func timeNow(state: AppState; w, k: int): (float64, float64) =
  ## The time window FFT window `spectra[w]` follows, when it shows the
  ## plot's visible time; both NaN for the whole trace.
  template sw: untyped = state.spectra[w]
  let view = state.panels[k].view.timeMs
  if sw.display.time == stVisible and view.hi > view.lo: (view.lo, view.hi)
  else: (NaN, NaN)

proc followSpectrumFilters(state: var AppState; w, k: int) =
  ## FFT window `spectra[w]`, not frozen, follows the plot's filters and the
  ## kills of the traces it already shows, and the plot's visible time when
  ## that is what it shows. `sameFollow` is the comparison.
  template sw: untyped = state.spectra[w]
  if state.panels[k].layers.len == 0 or sw.traces.len == 0: return
  let pr = spectrumFilters(state.panels[k])
  let (_, _, revision) = state.killedNow(sw)
  var ownMoved = false
  var fileTraces: seq[int] = @[]
  var killed: seq[int] = @[]
  let i = state.findTrace(if sw.traces.len > 0: sw.traces[0] else: -1)
  if i >= 0:
    let s = state.sessions[i]
    for t in sw.traces:
      if t in s: fileTraces.add t - s.base
    killed = state.killedOf(i, state.editsAt(s.path), fileTraces)
    killed.sort()
    if revision != sw.editsSeen:
      ownMoved = ownKeyOf(state.editsAt(s.path), fileTraces, state.rulesRevision) != sw.ownKey
  else:
    killed = sw.killed
  var timeMoved = false
  let window = state.timeNow(w, k)
  if not window[0].isNaN and (sw.visibleMs.lo != window[0] or sw.visibleMs.hi != window[1]):
    sw.visibleMs = Span(lo: window[0], hi: window[1])
    sw.axisT0Ms = state.axisT0Of(k)
    timeMoved = true
  let now = LiveKey(session: if i >= 0: state.sessions[i].id else: NoSession,
    traces: fileTraces, processing: pr, killed: killed)
  let was = LiveKey(session: now.session, traces: fileTraces, processing: sw.processing,
    killed: sw.killed)
  if not sameFollow(now, was) or ownMoved or timeMoved:
    let kept = sw.processing
    sw.processing = pr
    if not state.askAgain(w): sw.processing = kept # `askSpectrum` says the filters
  elif revision != sw.editsSeen:
    sw.editsSeen = revision

proc repickSpectrum(state: var AppState; w, k, i: int): bool =
  ## Chooses FFT window `spectra[w]`'s traces again from the plot (the
  ## selection in the record, else the traces in view) and asks; true when
  ## that replaced the filter follow. A record with nothing to show is said,
  ## and the window stays open.
  let (fileTraces, chosen, count) = state.liveTraces(k, i)
  if fileTraces.len == 0:
    state.stampSpectrum(w, k, i)
    state.blockSpectrum(w, i, "the plot shows no trace")
    return true
  let s = state.sessions[i]
  var ids = newSeq[int](fileTraces.len)
  for n, t in fileTraces: ids[n] = t + s.base
  template sw: untyped = state.spectra[w]
  let pr = spectrumFilters(state.panels[k])
  let window = state.timeNow(w, k)
  let timeSame = window[0].isNaN or
    (sw.visibleMs.lo == window[0] and sw.visibleMs.hi == window[1])
  if ids == sw.traces and pr == sw.processing and timeSame:
    state.stampSpectrum(w, k, i)
    return false
  let kept = sw.processing
  let oldTraces = sw.traces
  let oldFirst = sw.first
  let oldFile = sw.file
  let oldRecord = sw.record
  let oldChosen = sw.chosen
  let oldCount = sw.chosenCount
  let oldVisible = sw.visibleMs
  sw.file = s.name
  sw.record = s.recordText(fileTraces[0])
  sw.traces = ids
  sw.first = fileTraces[0]
  sw.chosen = chosen
  sw.chosenCount = count
  sw.processing = pr
  let oldAxis = sw.axisT0Ms
  if not window[0].isNaN:
    sw.visibleMs = Span(lo: window[0], hi: window[1])
    sw.axisT0Ms = state.axisT0Of(k)
  if state.askAgain(w):
    state.stampSpectrum(w, k, i)
    return true
  sw.processing = kept
  sw.traces = oldTraces
  sw.first = oldFirst
  sw.file = oldFile
  sw.record = oldRecord
  sw.chosen = oldChosen
  sw.chosenCount = oldCount
  sw.visibleMs = oldVisible
  sw.axisT0Ms = oldAxis
  false

proc followSpectra(state: var AppState) =
  ## After every change: each FFT window not frozen follows the Seismic plot
  ## it was opened from, by the same pick as a New plot window. Opened on
  ## chosen traces, it keeps those until that pick changes. Then the
  ## selection in the record on show wins; with none, the traces in view.
  ## Frozen, it keeps the traces and the file it had.
  for w in 0 ..< state.spectra.len:
    template sw: untyped = state.spectra[w]
    if sw.id == LiveSpectrum or sw.frozen: continue
    let k = state.findPanel(sw.panel)
    if k < 0 or state.panels[k].layers.len == 0: continue
    let i = state.shownFile(k)
    if i < 0:
      state.blockSpectrum(w, -1, "the plot shows no file")
      continue
    if sw.heldOpen and not state.spectrumMoved(w, k, i):
      state.followSpectrumFilters(w, k)
    else:
      sw.heldOpen = false
      if not state.repickSpectrum(w, k, i): state.followSpectrumFilters(w, k)

proc followPlots(state: var AppState) =
  ## After every change: each New plot window not frozen follows the Seismic
  ## plot it was opened from, by the spectrum windows' follow (`sameFollow`),
  ## and each FFT window does the same (`followSpectra`). The selection in
  ## the record on show wins; with none, the view's own traces of that
  ## record. A new file is followed. Frozen, a window keeps the traces and
  ## the file it had. Filters and kills of the traces it shows are followed
  ## too, unless a repick already asked. A file followed away from is closed
  ## by the caller (`releaseFollowed`), once both have followed.
  state.followSpectra()
  for w in 0 ..< state.plots.len:
    template pw: untyped = state.plots[w]
    if pw.frozen: continue
    if pw.view in {avCorrelation, avEnvelope, avVibrator} and
        (pw.archiveSeen != state.chosenRef or pw.archiveRev != state.refsRev):
      # The file may already be closed: `askPlot` then cannot replace the
      # picture, and the old curves must not remain.
      if not state.askPlot(w) and pw.view == avCorrelation and not pw.result.awaiting and
          state.findTrace(if pw.traces.len > 0: pw.traces[0] else: -1) < 0:
        let blocked = state.correlationBlock(0.0)
        state.showCorrelationProblem(w, blocked.problem, blocked.name)
    let k = state.findPanel(pw.panel)
    if k < 0 or state.panels[k].layers.len == 0: continue
    let i = state.shownFile(k)
    if i < 0: continue
    if state.pickChanged(w, k, i):
      if not state.repick(w, k, i): state.followFilters(w, k)
    else:
      state.followFilters(w, k)
