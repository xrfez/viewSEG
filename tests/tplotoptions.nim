## The options of the New plot windows are remembered per kind (`Settings.plotOptions`,
## `core/plotoptions`), without a window, on a record of nine traces:
##
## With the retired options skip removed, "the retired Phase options were reported".
## Without limiting a force reset to Vibrator, spectrogram Reset clears the weighted force.
##
## - a window of a kind that is changed (ckPlotDisplay) makes its options the
##   kind's; a new window of that kind opens with them, a window already open
##   keeps its own, and a window of another kind is not touched;
## - the node orientation has no options. The envelope shows instantaneous frequency and
##   has a phase option when it has a reference. The vibrator's
##   roles and the f-k's time box are not options and are not remembered;
## - they are saved with the settings and read again at the next start, a
##   mass not set staying unset; a settings document of an older version, with
##   none, loads the built-in ones; one that gives a value out of range or of
##   the wrong kind keeps the built-in one and says so;
## - Reset (the built-in options sent as a display) is what a new window then
##   opens with, and saved; a window opened with settings given keeps them;
## - an agent's change is remembered for the session only.
##
## Seen to fail: with `showPlot` not remembering, "a new spectrogram did not open with
## 64 ms"; with the writer leaving `plotOptions` out, "the restart forgot the options";
## with `applied` taking the f-k's time box too, "the f-k's box was remembered".
## Without mapping legacy absolute to Followed, "an old file with absolute opened as Signed"
## over site defaults and "an old import with absolute opened as Signed".
## Without taking legacy signed, "an old signed choice was not taken over".
## Without checking for a single identifier, "a malformed legacy phase choice changed Signed".
## Holding the import's disk read left the log empty on the first drain. Indexing it at -1
## raised a RangeDefect before the import could answer.

import std/[math, os, strutils]
import viewSEG/core/[analysis, colourmaps, log, persist, plotoptions, settingsnif, state]
import utils/[fixtures, waiting]

proc lastText(log: MessageLog): string =
  result = ""
  if log.len > 0:
    result = log[log.len - 1].text

proc appIn(dir: string): AppState =
  result = initAppState()
  result.keepSettingsIn(dir, loadSettings(dir / SettingsFileName))
  result.rememberFilesIn(dir)

proc main*() =

  block pureFunctions:
    var p = AnalysisParams(windowMs: 32, overlap: 10, floorDb: -30, colourMap: cmGrey,
      maxLagMs: 40, harmonics: 3, fkRaw: true, fkFromMs: 5, fkToMs: 50)
    p.roles.reference = 2
    var o = PlotOptions()
    o.remember(avSpectrogram, p)
    doAssert o.spectrogram.windowMs == 32 and o.spectrogram.colourMap == cmGrey
    doAssert o.correlation == CorrelationOptions(), "only the kind's options are taken"
    o.remember(avFk, p)
    doAssert o.fk == FkOptions(floorDb: -30, colourMap: cmGrey, raw: true)
    o.remember(avOrientation, p)
    doAssert o == (block: (var x = PlotOptions(); x.remember(avSpectrogram, p);
      x.remember(avFk, p); x)), "the node orientation has none to remember"
    let q = o.applied(avFk, AnalysisParams(fkFromMs: 7, roles: p.roles))
    doAssert q.fkRaw and q.floorDb == -30 and q.fkFromMs == 7 and q.roles == p.roles,
      "the f-k's box and the roles are not options"
    doAssert builtin(avSpectrogram, p).windowMs == AnalysisParams().windowMs
    doAssert builtin(avSpectrogram, p).maxLagMs == 40, "another kind's options stay"
    p.forceHundredWeighted = 600
    doAssert builtin(avSpectrogram, p).forceHundredWeighted == 600,
      "spectrogram Reset changed a vibrator force"
    doAssert avEnvelope.hasOptions and not avOrientation.hasOptions
    for v in AnalysisView:
      doAssert PlotOptions().applied(v, AnalysisParams()) == AnalysisParams(),
        "the built-in options agree: " & $v
      doAssert AnalysisParams().optionsOf(v) == PlotOptions(), "agree the other way: " & $v

  block retiredOptions:
    var problems: seq[string]
    let settings = readSettings("(settings (version 1) (plotOptions (phase (phaseWithinDb 40.0)) " &
      "(envelope (phaseAgainst trace))))", "settings.nif", Settings(), problems)
    doAssert problems.len == 0, "the retired Phase options were reported: " & $problems
    doAssert settings.plotOptions.envelope.phaseShow == psFollowed
    doAssert "(phaseAgainst" notin settingsDocument(settings)
    doAssert "(phaseWithinDb" notin settingsDocument(settings)

  block documents:
    var problems: seq[string]
    let old = readSettings("(settings (version 1) (theme \"x\"))", "settings.nif",
      Settings(), problems)
    doAssert problems.len == 0 and old.plotOptions == PlotOptions(), "an older document"
    doAssert old.plotOptions.envelope.phaseShow == psFollowed, "a missing Phase uses Followed"
    let choices = readSettings("(settings (version 1) (plotOptions " &
      "(envelope (phaseShow absolute)) (correlation (phaseShow absolute)) " &
      "(vibrator (phaseShow absolute))))", "settings.nif", Settings(), problems)
    doAssert problems.len == 0, "an old phaseShow was reported: " & $problems
    doAssert choices.plotOptions.envelope.phaseShow == psFollowed,
      "an old file with absolute opened as " & $choices.plotOptions.envelope.phaseShow
    doAssert choices.plotOptions.correlation.phaseShow == psFollowed and
      choices.plotOptions.vibrator.phaseShow == psFollowed,
      "an old absolute was kept on a correlation or a vibrator"
    let signed = readSettings("(settings (version 1) (plotOptions " &
      "(envelope (phaseShow signed)) (correlation (phaseShow signed)) " &
      "(vibrator (phaseShow signed))))", "settings.nif", Settings(), problems)
    doAssert problems.len == 0, "an old phaseShow was reported: " & $problems
    doAssert signed.plotOptions.envelope.phaseShow == psSigned and
      signed.plotOptions.correlation.phaseShow == psSigned and
      signed.plotOptions.vibrator.phaseShow == psSigned,
      "an old signed choice was not taken over"
    let copy = readSettings(settingsDocument(signed), "settings.nif", Settings(), problems)
    doAssert copy.plotOptions == signed.plotOptions and problems.len == 0, $problems
    doAssert "(phaseShow" notin settingsDocument(signed)
    # Export settings writes the same document as the user's settings file.
    var chosen = Settings()
    chosen.plotOptions.envelope.phaseShow = psAbsolute
    chosen.plotOptions.correlation.phaseShow = psAbsolute
    chosen.plotOptions.vibrator.phaseShow = psAbsolute
    let exported = settingsDocument(chosen)
    doAssert "(phasePlot absolute)" in exported and "(phaseShow" notin exported,
      "the choice was not written as phasePlot"
    let back = readSettings(exported, "exported.nif", Settings(), problems)
    doAssert problems.len == 0 and back.plotOptions.envelope.phaseShow == psAbsolute and
      back.plotOptions.correlation.phaseShow == psAbsolute and
      back.plotOptions.vibrator.phaseShow == psAbsolute,
      "Absolute chosen now did not come back"
    let bad = readSettings("""(settings (version 1) (plotOptions
 (spectrogram (windowMs -5.0) (overlap 50.0) (colourMap neon))
 (vibrator (harmonics 40) (reactionMassKg 0.0) (colour 3) (limitsOn true) (limits (phaseDeg 9.0)))
 (sonar (range 3))))""", "settings.nif", Settings(), problems)
    doAssert bad.plotOptions.spectrogram.windowMs == 128 and
      bad.plotOptions.spectrogram.overlap == 50 and
      bad.plotOptions.spectrogram.colourMap == cmViridis, "out of range keeps the built-in"
    doAssert bad.plotOptions.vibrator.harmonics == 5 and
      bad.plotOptions.vibrator.reactionMassKg.isNaN, $bad.plotOptions.vibrator
    # the point limits of an older document are read and left out, no problem said
    doAssert "limits" notin problems.join("\n") and "phaseDeg" notin problems.join("\n"),
      $problems
    doAssert problems.len >= 5, $problems
    let kinds = problems.join("\n")
    for word in ["windowMs", "colourMap", "harmonics", "reactionMassKg", "colour", "sonar"]:
      doAssert word in kinds, word & " was not said: " & kinds

  block legacyLayers:
    withFixtures fx:
      let user = fx.dir / SettingsFileName
      let site = fx.dir / "site.nif"
      const legacy = "(settings (version 1) (plotOptions " &
        "(envelope (phaseShow absolute)) (correlation (phaseShow absolute)) " &
        "(vibrator (phaseShow absolute))))"
      var defaults = Settings()
      for view in [avEnvelope, avCorrelation, avVibrator]:
        defaults.plotOptions.remember(view, AnalysisParams(phaseShow: psSigned))
      var problems: seq[string]
      let malformed = readSettings("(settings (version 1) (plotOptions " &
        "(envelope (phaseShow \"absolute\")) (correlation (phaseShow followed)) " &
        "(vibrator (phaseShow absolute signed))))", user, defaults, problems)
      doAssert malformed.plotOptions == defaults.plotOptions and problems.len == 0,
        "a malformed legacy phase choice changed Signed"
      writeFile(site, settingsDocument(defaults))
      writeFile(user, legacy)
      let loaded = loadSettings(user, site)
      doAssert loaded.notes.len == 0, $loaded.notes
      let imported = fx.dir / "imported.nif"
      writeFile(imported, legacy)
      var st = initAppState()
      st.keepSettingsIn(fx.dir, loadSettings(imported & ".absent", site))
      defer: st.shutdown()
      st.apply Command(kind: ckImportSettings, docPath: imported)
      doAssert st.settle("Settings imported from " & imported in st.log.lastText)
      for view in [avEnvelope, avCorrelation, avVibrator]:
        let siteChoice = loaded.defaults.plotOptions.applied(view, AnalysisParams()).phaseShow
        doAssert siteChoice == psSigned, "the site's Signed default was lost"
        let userChoice = loaded.settings.plotOptions.applied(view, AnalysisParams()).phaseShow
        let importedChoice = st.settings.plotOptions.applied(view, AnalysisParams()).phaseShow
        doAssert userChoice == psFollowed and importedChoice == psFollowed,
          "an old file with absolute opened as " & $userChoice &
          " and an old import with absolute opened as " & $importedChoice

  withFixtures fx:
    let dir = fx.dir / "config"
    createDir(dir)
    var st = appIn(dir)
    st.apply Command(kind: ckOpen, paths: @[fx.spectrumSegy()])
    doAssert st.settle(st.sessions.len == 1)
    let base = st.sessions[0].base
    proc open(st: var AppState; v: AnalysisView; params = AnalysisParams()): int =
      let before = st.plots.len
      st.apply Command(kind: ckOpenPlot, plotView: v, plotTraces: @[base, base + 1, base + 2,
        base + 3, base + 4], plotParams: params)
      doAssert st.plots.len == before + 1, st.log.lastText
      st.plots[^1].id
    proc show(st: var AppState; id: int; p: AnalysisParams) =
      st.apply Command(kind: ckPlotDisplay, plot: id, plotParams: p)
    proc paramsOf(st: AppState; id: int): AnalysisParams =
      for w in st.plots:
        if w.id == id: return w.params

    let first = st.open(avSpectrogram)
    let second = st.open(avSpectrogram)
    doAssert st.paramsOf(second) == AnalysisParams(), "the built-in options at first"
    var changed = AnalysisParams(windowMs: 64, overlap: 50, floorDb: -80, colourMap: cmGrey)
    st.show(first, changed)
    doAssert st.paramsOf(second) == AnalysisParams(), "an open window is not changed by another"
    let third = st.open(avSpectrogram)
    doAssert st.paramsOf(third) == changed, "a new spectrogram did not open with 64 ms: " &
      $st.paramsOf(third)
    let envelope = st.open(avEnvelope)
    doAssert st.paramsOf(envelope) == AnalysisParams(), "another kind is not touched"
    # not an option: the f-k's box
    var fk = AnalysisParams(floorDb: -90, fkRaw: true, fkFromMs: 10, fkToMs: 90)
    let k = st.open(avFk)
    st.show(k, fk)
    let k2 = st.open(avFk)
    doAssert st.paramsOf(k2).fkRaw and st.paramsOf(k2).floorDb == -90 and
      st.paramsOf(k2).fkFromMs.isNaN, "the f-k's box was remembered"
    # the vibrator's masses and fold states, a mass left empty
    var vib = AnalysisParams(reactionMassKg: 3000, harmonics: 8, details: true)
    vib.qc.peakPhaseDeg = 7
    let v = st.open(avVibrator)
    st.show(v, vib)
    let v2 = st.open(avVibrator)
    doAssert st.paramsOf(v2).reactionMassKg == 3000 and st.paramsOf(v2).harmonics == 8 and
      st.paramsOf(v2).qc.peakPhaseDeg == 7 and st.paramsOf(v2).details and
      st.paramsOf(v2).baseplateMassKg.isNaN
    # the Envelope remembers the Phase display
    let e = st.open(avEnvelope)
    doAssert st.paramsOf(e).phaseShow == psFollowed
    st.show(e, AnalysisParams(phaseShow: psSigned))
    let e2 = st.open(avEnvelope)
    doAssert st.paramsOf(e2).phaseShow == psSigned, "the envelope did not remember its phase"
    let o2 = st.open(avOrientation)
    doAssert st.paramsOf(o2) == AnalysisParams(), "the node orientation has no options"
    # a window opened with its settings given keeps them
    let given = st.open(avSpectrogram, AnalysisParams(windowMs: 16))
    doAssert st.paramsOf(given).windowMs == 16 and st.paramsOf(given).overlap == 75

    # saved, and read again at the next start
    st.flushFiles()
    st.shutdown()
    var again = appIn(dir)
    doAssert again.settings.plotOptions.spectrogram.windowMs == 64, "the restart forgot the options"
    doAssert again.settings.plotOptions.fk.raw and
      again.settings.plotOptions.vibrator.reactionMassKg == 3000 and
      again.settings.plotOptions.vibrator.baseplateMassKg.isNaN
    again.apply Command(kind: ckOpen, paths: @[fx.spectrumSegy()])
    doAssert again.settle(again.sessions.len == 1)
    let after = again.open(avSpectrogram)
    doAssert again.paramsOf(after) == changed, "a window after the restart"

    # Reset: the built-in options, which become the remembered ones
    again.show(after, builtin(avSpectrogram, again.paramsOf(after)))
    let reset = again.open(avSpectrogram)
    doAssert again.paramsOf(reset) == AnalysisParams(), "reset did not take"
    again.flushFiles()
    again.shutdown()
    var third2 = appIn(dir)
    doAssert third2.settings.plotOptions.spectrogram == SpectrogramOptions(),
      "the reset was not saved"
    third2.shutdown()

    # an agent's change is for the session
    var agent = appIn(dir)
    agent.apply Command(kind: ckOpen, paths: @[fx.spectrumSegy()])
    doAssert agent.settle(agent.sessions.len == 1)
    let a = agent.open(avSpectrogram)
    agent.apply Command(kind: ckPlotDisplay, plot: a, origin: coAgent,
      plotParams: AnalysisParams(windowMs: 33))
    doAssert agent.settings.plotOptions.spectrogram.windowMs == 33 and
      agent.keptSettings.plotOptions.spectrogram.windowMs == 128
    agent.shutdown()
    echo "tplotoptions: ok"

when isMainModule: main()
