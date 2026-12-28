## Keeping the old note fold made noteOpen survive a settings round trip.
## The settings and `settings.nif`: every field survives a round trip; a
## document's missing settings keep the base's (the defaults, or the site's),
## unknown ones are skipped and unusable values keep theirs, each with a
## line in plain words; a damaged, truncated or hostile file gives the
## defaults, a backup with its bytes and a message, and a file with problems
## gives the rest, a copy and a message; a file written with Windows paths and
## line endings reads the same as one with Linux ones. `AppState` saves the
## settings a moment after they change and at shutdown, never at once, and
## never over a file it could neither read nor move aside; exports, imports
## and resets them, each reset keeping its own backup; remembers the recent
## files; and gives a new plot what the user last chose, also in the next run.
## Leaving idleDraw on failed the check for a field still at its default.
##
## Seen to fail: with the `(fills ...)` writer dropped, `everyField` found
## the fills at their default. With `loadSettings`
## reading a damaged file as
## defaults without moving it, `damaged` found no backup; with `persist`
## saving at once, `debounce` found the file before the delay; with `show`
## making a new layer with the built-in display, `newPlotsFollow` drew the
## second file as wiggles; with `settingsFile` not minding that the file
## could neither be read nor moved aside (the layouts set the folder again),
## `unreadableIsLeftAlone` found it written over; with a reset's backup
## named without the names asked for before, `twoResetsKeepBoth` found one
## backup, the second reset's; with `(readout ...)` taken whatever it held,
## `noUsableFieldKeepsTheReadout` found the status bar's fields gone; with
## the import parsed on the UI thread (`readSettings(m.content, ...)` in
## `takeIn`), `importHoldsNoFrame` found a frame held 51 ms; with the threads for the folder
## reports not given to the jobs, `itemThreadsApplied` found the old number.
## Allowing zero failed "unusable noise value: 0.0". Removing the upper bound failed
## "unusable noise value: inf". With the age limit's bounds left out of the reader, "an
## age limit of -1 days was read"; with its clamp left out of `cleaned`, "a change of the
## age limit was not brought into the range".
## Omitting cleared Files and Map choices brought the site's values back after shutdown.
## Omitting the cleared display flags, break size and normalise window (first breaks, picks,
## model, weak, around, sizes) brought the site's values back: `clearedDisplayOverSite` failed.
## Omitting reset picking basis, colours or Fixed amplitude brought the site's value
## back in `resetDisplayOverSite`. Rejecting 0 or keeping it as an amplitude also failed.
## Writing a negative Fixed amplitude verbatim failed `invalidFixedAmplitude`.
## `clearedVibratorOverSite` fails when the vibrator's setupOpen is not written, or its
## targetTyped only when it is set.
## With the retired phase entries' `discard` left out, `retiredSpectrumPhase` found "(phase) in
## (live) is not a setting this version knows".
## Refusing empty offsets, zero sectors or zero tolerance made a saved file report problems.
## Dropping the lower bounds accepted one sector or too small a tolerance.
## The old fold bin reader reported obsolete sizes, and the writer emitted both keys.
##
## Reading old models restored Given from the site. Reporting their contents caused
## unwanted warnings and a rewrite. Writing the old keys left them in a settings export.
## Reading presets into settings kept an old preset on the next write.
## Treating the old key as unknown reported a problem.
## Writing the old reference and roles kept them on the next save. Removing their
## reader case caused a warning and a rewrite.
## Runs alone: it bounds the time taking in an import holds a frame (25 ms).

import std/[assertions, math, monotimes, os, random, sequtils, strutils, times]
import viewSEG/core/[foldsplit, geometry, itempool, nif, outputrevision, state]
from viewSEG/core/missingpdf import mppLetter, mppA4
import utils/[fixtures, owntime, waiting]

func has(log: MessageLog; part: string; severity = sevInfo): bool =
  for e in log:
    if part in e.text and e.severity == severity: return true
  false

proc everyFieldSet(): Settings =
  ## Settings with every field away from its default.
  result = Settings(theme: "everforest-light", uiSize: ui175, idleDraw: false,
    window: WindowPlacement(x: -1200, y: 35, width: 1700, height: 950, maximized: true),
    recentFiles: @[r"C:\Data\shot (1).sgd", "/data/two.segy", "/données/trois.sgd"],
    recentFolders: @[r"\\server\share\line 7", "/data"],
    recentProjects: @["/jobs/Land 2026", r"D:\jobs\Line 7"],
    pickerPlaces: @[PickerPlace(name: "openFolder", folder: "/data/line 7"),
      PickerPlace(name: "importSettings", folder: r"D:\jobs\settings")],
    lastProject: "/jobs/Land 2026", reopenProject: false,
    scale: ScaleUnits(length: luCm, speed: true),
    noise: NoiseSettings(choice: ncSteps, edgeMs: 140, radius: 640, steps: 3, allLines: true,
      templateOnly: false),
    calibrations: @[Calibration(monitor: "DELL U2720Q 3840x2160", ppi: 163.25),
      Calibration(monitor: "eDP-1 1920x1080", ppi: 141)],
    readout: @[rfAmplitude, rfTime, rfMidpointXY, rfStatus, rfRawAmplitude],
    sortPresets: @[SortPreset(name: "Mine", keys: @[SortKey(field: hfOffset, descending: true)]),
      SortPreset(name: "Channels", keys: @[SortKey(field: hfChannel)])],
    customOrder: @[SortKey(field: hfSrcPoint), SortKey(field: hfTrace, descending: true)],
    messages: MessagesView(autoScroll: false, hidden: {sevInfo, sevWarning}), cursorLine: true,
    files: FilesView(followLatest: true, prepareNext: false),
    map: MapOptions(info: miStrip, lengths: dlUsFeet, hiddenGroups: {mgRecorded, mgUnderlays},
      templateBox: true, spreadTemplate: TemplateSpec(shape: tsBox, lines: 12, channels: 240,
      inlineHalf: 2500.5, crosslineHalf: 750), folderShots: false, foldLayer: true,
      foldActual: true, foldDifference: true, foldStored: true, colourBy: cbRms, colourSide: 1,
      colourComponent: 2,
      foldOffsets: "0, 1000, 2000.5", foldOffsetClass: 2, foldSectors: 8, foldSector: 3,
      filters: {mfNoisy, mfClipped, mfMissing, mfSpreadDiffers, mfPositionOff, mfBreakOffModel,
        mfBreakOffNeighbours},
      positionTolerance: 2.5),
    join: JoinOptions(trailingDigits: true, multiComponent: true, coordinates: hcReplace,
      traceMatch: tmChannel, lineNames: @[LineName(name: "CLT4960",
      line: 4960), LineName(name: "A line", line: 12.5)]),
    headers: HeadersView(tab: htTable, traceTab: ttData, followPointer: false,
      asDisplayed: true, columns: {hcName, hcOffset}, tableFields: @["keys.offset",
      "trace.sourceX"], tableScope: tsFile),
    shotLog: ShotLogView(followPlot: true), cutGather: CutGatherView(recordMs: 2500.5,
        correlated: true),
    output: OutputView(segyRevision: orSegy1, segdRevision: orSegd31),
    missing: MissingView(folder: "/jobs/line 7", subfolders: true, untold: ukReceiver),
    quality: QualityView(folder: "/jobs/line 8", subfolders: true, untold: ukShot),
    hideKilled: true, itemThreads: 3, recordsAgeDays: 30, amplitudeIn: aiPhysical,
    spectrum: SpectrumOptions(window: SpectrumDisplay(scale: ssLinear, logFrequency: true,
      time: stVisible, raw: false, processed: false, response: false),
      live: SpectrumDisplay(scale: ssLinear, logFrequency: true, time: stWhole, raw: false,
      processed: false, response: false)),
    tray: TrayOptions(icon: false, minimize: true),
    plotOptions: PlotOptions(
      spectrogram: SpectrogramOptions(windowMs: 64, overlap: 50, floorDb: -80,
        colourMap: cmRedBlack),
      correlation: CorrelationOptions(maxLagMs: 100),
      envelope: EnvelopeOptions(phaseAgainst: paSelf),
      vibrator: VibratorOptions(reactionMassKg: 3500, baseplateMassKg: 1500.5, harmonics: 7,
        details: true, setupOpen: true, setupSet: true),
      fk: FkOptions(floorDb: -90, colourMap: cmGrey, raw: true)),
    componentColours: [Rgba(r: 1, g: 2, b: 3, a: 255), Rgba(r: 4, g: 5, b: 6, a: 255),
      Rgba(r: 7, g: 8, b: 9, a: 255), Rgba(r: 10, g: 11, b: 12, a: 255)],
    units: usImperial,
    forceScale: ForceScale(datCountsPerLbf: 8, vibAccMvPerCount: 12.5),
    agent: AgentSettings(level: alWrite))
  result.aux = AuxDefaults(
    display: DisplaySettings(mode: dmWiggle, fills: {wfPositive, wfNegative}, colours: pcCustom,
      gain: dgFixed, gainDb: 4.5, fixedClip: 0.25, overlap: 2.0, orientation: orTimeAcross),
    header: HeaderChoice(auto: false, fields: @[hfTrace, hfTraceId]))
  result.plot = PlotDefaults(
    display: DisplaySettings(orientation: orTimeAcross, mode: dmWiggleDensity,
      fills: {wfNegative}, colours: pcCustom,
      breakPickColour: Rgba(r: 10, g: 200, b: 30, a: 255),
      breakModelColour: Rgba(r: 250, g: 128, b: 0, a: 255), breakSize: bzSmall,
      breakShowPicks: false, breakShowModel: false, breakShowWeak: true,
      breakPickOn: pbAsRecorded,
      custom: CustomColours(background: Rgba(r: 1, g: 2, b: 3, a: 255),
        line: Rgba(r: 250, g: 128, b: 0, a: 255), positive: Rgba(r: 9, g: 8, b: 7, a: 128),
        negative: Rgba(r: 200, a: 255), hover: Rgba(g: 200, a: 255),
        selected: Rgba(b: 200, a: 255)), colourMap: cmRedWhiteBlue,
      gain: dgExponential, gainDb: -7.5, agcWindowMs: 250, fixedClip: 0.125,
      normScope: perPanel, normStat: normRms, normAround: true, normBeforeMs: 12,
      normAfterMs: 77, timeGain: tgPower, dbPerS: 12, power: 1.5, untilMs: 3500,
          clipPercentile: 98.5, overlap: 2.5, firstBreaks: true),
    order: @[SortKey(field: hfComponent), SortKey(field: hfOffset, descending: true),
      SortKey(field: hfChannelSet)],
    header: HeaderChoice(auto: false,
      fields: @[hfSrcLine, hfCrossline, hfChannelSet, hfTraceId]),
    seismic: false, auxiliary: true)

proc roundTrip(s: Settings; base = Settings()): (Settings, seq[string]) =
  var problems: seq[string]
  result = (readSettings(settingsDocument(s), "settings.nif", base, problems), problems)

# ------------------------------------------------------------------ files --

proc backups(dir: string): seq[string] =
  for kind, f in walkDir(dir):
    if f.endsWith(BackupSuffix): result.add f

# --------------------------------------------------------------- AppState --

proc appIn(dir: string): AppState =
  result = initAppState()
  result.keepSettingsIn(dir, loadSettings(dir / SettingsFileName))

proc main*() =
  block oldPlotNote:
    var problems: seq[string] = @[]
    let s = readSettings("(settings (version 1) (plotOptions (vibrator (noteOpen true) " &
      "(rolesOpen true))))", "settings.nif", Settings(), problems)
    doAssert s.plotOptions.vibrator.rolesOpen
    doAssert "noteOpen" notin settingsDocument(s), "noteOpen survived the round trip"
    doAssert problems.len == 1 and "(noteOpen) in (vibrator)" in problems[0], $problems


  let tmp = getTempDir() / ("viewseg_tsettings_" & $getCurrentProcessId())
  removeDir(tmp)
  createDir(tmp)

  block savedByAnOlderBuild:
    # The settings a 0.1.0 build wrote read with no problem; what that build
    # did not have (the cursor time line) takes its default.
    const saved = currentSourcePath().parentDir / "data" / "saved-0.1.0" / "settings.nif"
    var problems: seq[string]
    let s = readSettings(readFile(saved), "settings.nif", Settings(), problems)
    doAssert problems.len == 0, $problems
    doAssert not s.cursorLine and s.recentFiles.len == 1 and s.plot.display.mode == dmWiggle
    doAssert not s.files.followLatest, "a new setting takes its default"
    doAssert s.units == usMetric, "an older file loads as Metric"
    doAssert s.amplitudeIn == aiCounts, "an older file reads the amplitude in counts"
    doAssert s.files.prepareNext, "preparing the next file is on by default"
    doAssert s.map.info == miPopup and s.map.lengths == dlSurvey and s.map.hiddenGroups == {} and
      not s.map.templateBox and s.map.spreadTemplate == TemplateSpec() and s.map.folderShots and
      s.map.filters == {} and not s.map.foldLayer and not s.map.foldActual and
      not s.map.foldDifference and not s.map.foldStored and s.map.colourBy == cbOff and
      s.map.colourSide == 0 and s.map.colourComponent == -1 and s.map.foldOffsets == "" and
      s.map.foldOffsetClass == 0 and s.map.foldSectors == 0 and s.map.foldSector == 0 and
      s.map.positionTolerance == 0, "the map's settings take their defaults"
    doAssert s.join == JoinOptions(), "the join's options take their defaults"
    doAssert s.headers == HeadersView(), "the Headers window's settings take their defaults"
    doAssert s.headers.followPointer and s.headers.columns == {hcDescription, hcBytes}
    doAssert s.plot.display.untilMs == 2000, "the Exponential gain's cutoff takes its default"
    doAssert not s.hideKilled and s.spectrum == SpectrumOptions(),
      "the spectrum windows' settings take their defaults"
    doAssert s.plot.display.colourMap == cmGrey, "density's colour map takes its default"
    doAssert s.plot.seismic and not s.plot.auxiliary,
      "the Seismic / Aux choice takes its default"
    doAssert cleaned(s)[1] == 0

  block sortPresetsWrittenBefore:
    # The sort drop-down's names "By Flag" and "By Component" are now "By Flag,
    # Line/Station" and "By Component, Line/Station" (same keys). The settings a
    # build wrote with the old default list read as the new default list; a list
    # of the user's own keeps its entries, the two renamed when their keys match.
    # Seen to fail with `current` not applied in `cleaned`: the old default list
    # kept its three entries and no "Time".
    const saved = currentSourcePath().parentDir / "data" / "saved-0.1.0" / "settings.nif"
    var problems: seq[string]
    let old = readSettings(readFile(saved), "settings.nif", Settings(), problems)
    doAssert old.sortPresets.mapIt(it.name) == @["Line/Station", "By Flag", "By Component"]
    let (now, dropped) = cleaned(old)
    doAssert dropped == 0 and now.sortPresets == @SortPresets
    var own = old
    own.sortPresets = @[SortPreset(name: "Mine", keys: @[SortKey(field: hfOffset)]),
      SortPresets[0], SortPreset(name: "By Flag", keys: SortPresets[2].keys),
      SortPreset(name: "By Component", keys: @[SortKey(field: hfComponent)])]
    let (kept, _) = cleaned(own)
    doAssert kept.sortPresets.mapIt(it.name) ==
      @["Mine", "Line/Station", "By Flag, Line/Station", "By Component"],
      "a preset of other keys keeps its name: " & $kept.sortPresets.mapIt(it.name)
    doAssert presetOf(SortPresets[2].keys, kept.sortPresets) == 2

  block joinOptions:
    # The join's line names: those that cannot be used are said and passed by.
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (join (trailingDigits true) (coordinates odd) " &
      "(lineNames (line \"L1\" 1) (line 2 3) (line \"\" 4))))", "settings.nif", Settings(),
      problems)
    doAssert s.join.trailingDigits and s.join.coordinates == hcFill
    doAssert s.join.lineNames == @[LineName(name: "L1", line: 1)], $s.join.lineNames
    doAssert problems.len == 3, $problems

  block spreadTemplate:
    # The map's template: values out of range keep the base's, with a line
    # each; one given in code out of range is brought into it.
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (map (templateBox true) (template (shape box) " &
      "(lines 0) (channels 50) (inline -1))))", "settings.nif", Settings(), problems)
    doAssert s.map.templateBox and s.map.spreadTemplate.shape == tsBox
    doAssert s.map.spreadTemplate.channels == 50 and s.map.spreadTemplate.lines == 8 and
      s.map.spreadTemplate.inlineHalf == 1500, $s.map.spreadTemplate
    doAssert problems.len == 2, $problems
    let c = cleaned(Settings(map: MapOptions(spreadTemplate: TemplateSpec(lines: -3,
      inlineHalf: NaN))))[0]
    doAssert c.map.spreadTemplate == TemplateSpec(lines: 1), $c.map.spreadTemplate

  block: # Colour by's choices outside their values keep the defaults, each with a problem
    # (broken once: the side's bound, then the component's, widened to 9)
    var problems: seq[string] = @[]
    let s = readSettings("(settings (version 1) (map (colourBy loud) (colourSide 2) " &
      "(colourComponent 4)))", "settings.nif", Settings(), problems)
    doAssert s.map.colourBy == cbOff and s.map.colourSide == 0 and s.map.colourComponent == -1 and
      problems.len == 3, $s.map.colourSide & " " & $s.map.colourComponent & " " & $problems

  block meanSnrColour:
    # Before adding the snr choice, reading it fell back to Off.
    var problems: seq[string] = @[]
    let s = readSettings("(settings (version 1) (map (colourBy snr) (colourSide 1) " &
      "(colourComponent 2)))", "settings.nif", Settings(), problems)
    doAssert problems.len == 0 and $s.map.colourBy == "mean SNR",
      "settings did not read the snr choice: " & $problems
    let saved = settingsDocument(s)
    doAssert "(colourBy snr)" in saved, "settings did not write the snr key"
    doAssert readSettings(saved, "settings.nif", Settings(), problems).map == s.map,
      "Mean SNR map settings did not round-trip"

  block retiredFoldBins:
    # The settings reader reported malformed old bins, and the writer emitted both keys.
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (map (foldAlong -1) (foldAcross 35)))",
      "settings.nif", Settings(), problems)
    doAssert problems.len == 0, "obsolete fold bins were diagnosed: " & $problems
    let saved = settingsDocument(s)
    doAssert "foldAlong" notin saved and "foldAcross" notin saved, "settings wrote fold bins"

  block foldBounds:
    let base = Settings(map: MapOptions(foldSectors: 8,
      positionTolerance: 10, foldOffsets: "0, 100"))
    var problems: seq[string] = @[]
    let bad = readSettings("""
      (settings (version 1) (map (foldSectors 1)
        (positionTolerance 0.01) (foldOffsets false) (foldOffsets "" "extra")))
      """, "settings.nif", base, problems)
    doAssert bad.map == base.map and problems.len == 4, "invalid fold restriction or tolerance accepted"
    doAssert "or 0" in problems[0] and "or 0" in problems[1], $problems

  block foldRestriction:
    # The fold layers' restriction: edges that do not ascend, a class or sector count out of
    # range keep the base's value, with a line each; good ones are kept as the box shows them.
    # Seen to fail with the edges kept as read: "0,1000" was not written back as "0, 1000".
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (map (foldOffsets \"0,1000,500\") " &
      "(foldOffsetClass 99) (foldSectors 1) (foldSector 40)))", "settings.nif", Settings(),
      problems)
    doAssert s.map.foldOffsets == "" and s.map.foldOffsetClass == 0 and s.map.foldSectors == 0 and
      s.map.foldSector == 0 and problems.len == 4, $problems
    problems = @[]
    let ok = readSettings("(settings (version 1) (map (foldOffsets \"0,1000\") " &
      "(foldOffsetClass 1) (foldSectors 8) (foldSector 8)))", "settings.nif", Settings(),
      problems)
    doAssert ok.map.foldOffsets == "0, 1000" and ok.map.foldOffsetClass == 1 and
      ok.map.foldSectors == 8 and ok.map.foldSector == 8 and problems.len == 0, $problems

  block positionTolerance:
    # The position filter's tolerance: one out of range (0.1 to 1000) keeps the base's value,
    # with a line; one in range is kept. Seen to fail with the setting not read.
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (map (positionTolerance 5000)))",
      "settings.nif", Settings(), problems)
    doAssert s.map.positionTolerance == 0 and problems.len == 1, $problems
    problems = @[]
    let ok = readSettings("(settings (version 1) (map (positionTolerance 0.5)))",
      "settings.nif", Settings(), problems)
    doAssert ok.map.positionTolerance == 0.5 and problems.len == 0, $problems
    # what the settings are given otherwise (a command, the agent's) is brought into range
    for (given, kept) in [(5000.0, MaxPositionTolerance), (0.01, MinPositionTolerance),
        (NaN, 0.0), (-2.0, 0.0), (Inf, 0.0), (0.0, 0.0), (12.5, 12.5)]:
      var t = Settings()
      t.map.positionTolerance = given
      let c = cleaned(t)
      doAssert c[0].map.positionTolerance == kept and c[1] == 0, $given & ": " &
        $c[0].map.positionTolerance

  block retiredSpectrumPhase: # entries an older build wrote are passed over without a line
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (spectrum (live (phase true) " &
      "(phasePicture signed) (scale linear))))", "settings.nif", Settings(), problems)
    doAssert problems.len == 0, "the retired phase entries were diagnosed: " & $problems
    doAssert s.spectrum.live.scale == ssLinear, "the entry beside the old ones was lost"
    let saved = settingsDocument(s)
    doAssert "(phase " notin saved and "phasePicture" notin saved, "settings wrote the phase"

  block retiredFilters:
    # Filters there are no more ("offsetOff", "midpointOff") are passed over without a line;
    # an unknown name still has one. Seen to fail with the names taken out of the list alone.
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (map (filters offsetOff noisy midpointOff " &
      "positionOff)))", "settings.nif", Settings(), problems)
    doAssert s.map.filters == {mfNoisy, mfPositionOff} and problems.len == 0, $problems
    discard readSettings("(settings (version 1) (map (filters noSuchFilter)))", "settings.nif",
      Settings(), problems)
    doAssert problems.len == 1, $problems

  block foldEdgesExact:
    # Edges are kept as typed, not to six digits: these were saved as "0, 100000, 100001",
    # "1.23457e+06" and "0, 1000, 1000" (which then read back as no restriction).
    for (text, classes) in [("0, 100000.4, 100000.6", 2), ("0, 1234567", 1),
        ("0, 1000.0001, 1000.0002", 2)]:
      var problems: seq[string]
      let s = readSettings("(settings (version 1) (map (foldOffsets \"" & text & "\")))",
        "settings.nif", Settings(), problems)
      doAssert s.map.foldOffsets == text and problems.len == 0, text & ": " & $problems
      doAssert splitOf(s.map.foldOffsets, 0, 0, 0).offsetClasses == classes
      let again = readSettings(settingsDocument(s), "settings.nif", Settings(), problems)
      doAssert again.map.foldOffsets == text, "written and read back: " & again.map.foldOffsets

  block gainAmountTo300:
    # The gain amount reads from -300 to +300 dB (60 before: a file of an
    # earlier build holds less and reads as it is); past that it keeps the
    # base's, with a line. Seen to fail with the reader's bound at 60:
    # "(gainDb) needs a number from -60.0 to 60.0, not the number 250.0".
    for (text, want) in [("250.0", 250.0), ("-300", -300.0), ("12.5", 12.5)]:
      var problems: seq[string]
      let s = readSettings("(settings (version 1) (plot (gainDb " & text & ")))", "settings.nif",
        Settings(), problems)
      doAssert problems.len == 0, $problems
      doAssert s.plot.display.gainDb == want, "(gainDb " & text & ") read as " &
        $s.plot.display.gainDb
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (plot (gainDb 300.5)))", "settings.nif",
      Settings(), problems)
    doAssert s.plot.display.gainDb == 0 and problems.len == 1 and
      "(gainDb) needs a number from -300.0 to 300.0" in problems[0], $problems
    var top = Settings()
    top.plot.display.gainDb = 300
    doAssert roundTrip(top)[0].plot.display.gainDb == 300

  block trayNotInAnOlderFile:
    # Files written before the tray existed read with no word about it, and
    # the tray takes its defaults: the icon on, minimizing to the taskbar.
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (hideKilled true))", "settings.nif", Settings(),
      problems)
    doAssert problems.len == 0, $problems
    doAssert s.hideKilled and s.tray.icon and not s.tray.minimize, $s.tray
    doAssert not s.shotLog.followPlot, "an older file turned Follow the plot on"

  block recordsAgeDays:
    # The records database's age limit: 365 days in a file that has none, 0 to 36500 read
    # back, anything else refused in words; a change outside is brought into the range.
    var problems: seq[string]
    let older = readSettings("(settings (version 1) (hideKilled true))", "settings.nif",
      Settings(), problems)
    doAssert older.recordsAgeDays == 365 and problems.len == 0, $problems
    for days in [0, 36_500]:
      let s = readSettings("(settings (version 1) (recordsAgeDays " & $days & "))",
        "settings.nif", Settings(), problems)
      doAssert s.recordsAgeDays == days and problems.len == 0, $problems
    for bad in ["-1", "36501"]:
      let s = readSettings("(settings (version 1) (recordsAgeDays " & bad & "))",
        "settings.nif", Settings(), problems)
      doAssert s.recordsAgeDays == 365 and problems.len == 1,
        "an age limit of " & bad & " days was read: " & $problems
      problems.setLen 0
    doAssert cleaned(Settings(recordsAgeDays: -3))[0].recordsAgeDays == 0 and
      cleaned(Settings(recordsAgeDays: 99_999))[0].recordsAgeDays == 36_500,
      "a change of the age limit was not brought into the range"

  block sliceRecordLengthInAnOlderFile:
    # A file written before the slice window remembered its record length reads with
    # 10000 ms; a length written is read back; one that is not usable is refused.
    var problems: seq[string]
    let old = readSettings("(settings (version 1) (hideKilled true))", "settings.nif",
      Settings(), problems)
    doAssert problems.len == 0, $problems
    doAssert old.cutGather.recordMs == 10_000.0 and not old.cutGather.correlated,
      $old.cutGather
    var top = Settings()
    top.cutGather.recordMs = 4000.5
    top.cutGather.correlated = true
    doAssert roundTrip(top)[0].cutGather.recordMs == 4000.5
    doAssert roundTrip(top)[0].cutGather.correlated, "the tick was not remembered"
    let bad = readSettings("(settings (version 1) (cutGather (recordMs -5.0)))",
      "settings.nif", Settings(), problems)
    doAssert bad.cutGather.recordMs == 10_000.0 and problems.len == 1, $problems

  block missingFolderRemembered:
    ## Seen to fail: with the folder not written, the remembered folder read back as "".
    var problems: seq[string]
    let old = readSettings("(settings (version 1) (hideKilled true))", "settings.nif",
      Settings(), problems)
    doAssert problems.len == 0 and old.missing.folder.len == 0 and
      not old.missing.subfolders, $problems
    var top = Settings()
    top.missing.folder = "/jobs/line 7"
    top.missing.subfolders = true
    let back = roundTrip(top)[0].missing
    doAssert back.folder == "/jobs/line 7" and back.subfolders, "round trip"
    top.missing.untold = ukShot
    doAssert roundTrip(top)[0].missing.untold == ukShot, "the choice for files not told"
    doAssert old.missing.untold == ukNotChecked
    doAssert old.missing.pdfPaper == mppLetter, "older settings must default to Letter"
    top.missing.pdfPaper = mppA4
    doAssert roundTrip(top)[0].missing.pdfPaper == mppA4, "PDF paper was not remembered"

  block qualityFolderRemembered:
    ## Seen to fail: with the folder not written, the remembered folder read back as "".
    var problems: seq[string]
    let old = readSettings("(settings (version 1) (hideKilled true))", "settings.nif",
      Settings(), problems)
    doAssert problems.len == 0 and old.quality.folder.len == 0 and
      not old.quality.subfolders, $problems
    var top = Settings()
    top.quality.folder = "/jobs/line 8"
    top.quality.subfolders = true
    let back = roundTrip(top)[0].quality
    doAssert back.folder == "/jobs/line 8" and back.subfolders, "round trip"
    top.quality.untold = ukReceiver
    doAssert roundTrip(top)[0].quality.untold == ukReceiver, "the choice for files not told"
    doAssert old.quality.untold == ukNotChecked

  block positiveFiniteNoiseValues:
    let path = "settings.nif"
    let base = Settings()
    var doc = parseNif("(settings (version 1) (noise (timeMs 1.0) (radius 1.0)))", path)
    for value in [0.0, -1.0, Inf, NaN, 1e-310]:
      for field in doc[0].kids[1].kids.mitems:
        field.kids[0].floatVal = value
      var problems: seq[string]
      let read = readSettings(doc, path, base, problems)
      if value == 1e-310:
        doAssert read.noise.edgeMs == value and read.noise.radius == value and
          problems.len == 0, "a positive subnormal noise value was refused"
      else:
        doAssert read.noise == base.noise and problems.len == 2, "unusable noise value: " & $value

  block outputRevisionRemembered:
    ## Seen to fail: with the SEG-D choice not written, a remembered Rev 3.1
    ## read back as "same" (`round trip`); with the old `revision` word
    ## ignored, an old Rev 2.0 was lost.
    var problems: seq[string]
    let old = readSettings("(settings (version 1) (hideKilled true))", "settings.nif",
      Settings(), problems)
    doAssert problems.len == 0 and old.output.segyRevision == orSame and
      old.output.segdRevision == orSame, $problems
    var top = Settings()
    top.output.segyRevision = orSegy20
    top.output.segdRevision = orSegd31
    let back = roundTrip(top)[0].output
    doAssert back.segyRevision == orSegy20 and back.segdRevision == orSegd31, "round trip"
    # the one word an earlier file held goes to the standard it names
    let before = readSettings("(settings (version 1) (output (revision segy20)))",
      "settings.nif", Settings(), problems)
    doAssert before.output.segyRevision == orSegy20 and
      before.output.segdRevision == orSame and problems.len == 0, $problems
    let beforeD = readSettings("(settings (version 1) (output (revision segd31)))",
      "settings.nif", Settings(), problems)
    doAssert beforeD.output.segdRevision == orSegd31 and
      beforeD.output.segyRevision == orSame, "an old SEG-D word"
    let bad = readSettings("(settings (version 1) (output (segyRevision segy99)))",
      "settings.nif", Settings(), problems)
    doAssert bad.output.segyRevision == orSame and problems.len == 1, $problems

  block retiredPlotChoices:
    withFixtures fx:
      let dir = tmp / "retired"
      createDir(dir)
      let site = dir / "site.nif"
      let user = dir / SettingsFileName
      let imported = dir / "import.nif"
      let exported = dir / "export.nif"
      const old = """
        (settings (version 1) (theme "site")
          (referenceId "r-pilot") (vibRoles "4/21.19.18.20 0.3.1.2")
          (displayPresets (preset "LegacyLook" (mode density)))
          (plot (processing (band lowCut) (f1 2.0) (f2 6.0))
            (breakModel (source given) (v1 2400)) (breakSize large))
          (aux (breakModel (source given) (v1 3200))))
        """
      writeFile(site, old)
      writeFile(user, old.replace("site", "user"))
      writeFile(imported, old.multiReplace([("site", "imported"), ("2400", "unknown")]))
      let loaded = loadSettings(user, site)
      doAssert loaded.notes.len == 0 and not loaded.rewrite and backups(dir).len == 0,
        "retired entries caused a warning or rewrite"
      doAssert loaded.defaults.theme == "site" and loaded.settings.theme == "user"
      for s in [loaded.defaults, loaded.settings]:
        doAssert s.plot.display.breakModel == BreakModel() and
          s.aux.display.breakModel == BreakModel(), "old settings supplied a model"
        doAssert s.plot.display.breakSize == bzLarge
      var st = initAppState()
      st.keepSettingsIn(dir, loaded)
      st.rememberFilesIn(dir)
      let folder = fx.dir / "New"
      st.apply Command(kind: ckNewProject, projectPath: folder, takePresets: false)
      doAssert st.settle(st.inProject and st.projectOpening.len == 0)
      let record = fx.surveySegy()
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.livePresets.len == 0 and st.liveProcessing == Processing()
      doAssert st.chosenReference == "" and st.vibRoleChoices.len == 0
      st.flushFiles()
      let saved = readFile(user)
      doAssert "(referenceId" notin saved and "(vibRoles" notin saved,
        "next save kept a reference or roles"
      let afterSave = loadSettings(user, site)
      doAssert afterSave.notes.len == 0 and afterSave.settings.theme == "user"
      var d = st.panel(MainPanel).layers[0].display
      doAssert d.breakModel == BreakModel(), "New inherited Given"
      d.breakModel = BreakModel(source: bmGiven, v1: 2100)
      st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
      st.apply Command(kind: ckDisplayPreset, panel: MainPanel, presetAction: paSave,
        presetName: "Mine")
      let filters = Processing(dc: dcMean)
      st.apply Command(kind: ckProcessing, panel: MainPanel, processing: filters)
      st.apply Command(kind: ckImportSettings, docPath: imported)
      doAssert st.settle(st.log.has("Settings imported from " & imported & "."))
      doAssert st.settings.theme == "imported"
      doAssert st.settings.plot.display.breakModel == BreakModel()
      doAssert st.settings.aux.display.breakModel == BreakModel()
      st.apply Command(kind: ckExportSettings, docPath: exported)
      st.flushFiles()
      doAssert st.settle(st.log.has("Settings exported to " & exported & "."))
      st.apply Command(kind: ckResetSettings)
      doAssert st.settings.theme == "site" and st.settings.plot.display.breakModel == BreakModel()
      doAssert st.livePresets.mapIt(it.name) == @["Mine"] and st.liveProcessing == filters
      doAssert st.project.doc.breakModel == d.breakModel
      st.flushFiles()
      doAssert backups(dir).len == 1
      for path in [exported, backups(dir)[0], user]:
        let reloaded = loadSettings(path, site)
        doAssert reloaded.notes.len == 0 and not reloaded.rewrite, path
        doAssert reloaded.settings.theme == (if path == user: "site" else: "imported")
        let text = readFile(path)
        let roots = parseNif(text, path).filterIt(it.isTree("settings"))
        doAssert roots.len == 1
        for section in roots[0].kids:
          doAssert not (section.isTree("referenceId") or section.isTree("vibRoles")),
            path & " kept a reference or roles"
          doAssert not section.isTree("displayPresets"), path & " kept display presets"
          if section.isTree("plot") or section.isTree("aux"):
            doAssert not section.kids.anyIt(it.isTree("breakModel") or it.isTree("processing")),
              path & " kept filters or a model"
            doAssert section.kids.anyIt(it.isTree("breakModelColour"))
      let missing = fx.dir / "Missing"
      createDir(missing)
      writeFile(missing / ProjectFileName, "(project (version 1) (name \"Missing\"))")
      st.apply Command(kind: ckOpenProject, projectPath: missing)
      doAssert st.settle(st.project.dir == missing and st.projectOpening.len == 0)
      st.apply Command(kind: ckShowFile, panel: MainPanel, path: record)
      doAssert st.settle(st.sessions.len == 1 and st.panel(MainPanel).laidOut)
      doAssert st.livePresets.len == 0
      let layer = st.panel(MainPanel).layers[0]
      doAssert layer.processing == Processing() and layer.display.breakModel == BreakModel(),
        "missing project entries inherited plot choices"
      st.shutdown()
      let restarted = loadSettings(user, site)
      doAssert restarted.notes.len == 0 and not restarted.rewrite
      doAssert restarted.settings.theme == "site" and readFile(site) == old

  block rememberedDisplay:
    var raw = Settings()
    raw.plot.display.breakModel = BreakModel(source: bmGiven, v1: 3000)
    raw.aux.display.breakModel = raw.plot.display.breakModel
    let clean = cleaned(raw)[0]
    doAssert clean.plot.display.breakModel == BreakModel() and
      clean.aux.display.breakModel == BreakModel(), "remembered display kept a model"
    doAssert settingsDocument(raw) == settingsDocument(Settings()), "writer kept live models"

  block everyField:
    let s = everyFieldSet()
    # Every field is away from its default, so a field the writer forgets
    # reads back as the default and the comparison below fails.
    let d = Settings()
    for name, a, b in fieldPairs(s, d):
      doAssert a != b, "field " & name & " is at its default"
    for name, a, b in fieldPairs(s.plot.display, d.plot.display):
      when name notin ["visible", "breakModel"]: # omitted by `remembered`
        doAssert a != b, "display field " & name & " is at its default"
    for name, a, b in fieldPairs(s.noise, d.noise):
      doAssert a != b, "noise field " & name & " is at its default"
    for name, a, b in fieldPairs(s.window, d.window):
      doAssert a != b, "window field " & name & " is at its default"
    for name, a, b in fieldPairs(s.headers, d.headers):
      doAssert a != b, "headers field " & name & " is at its default"
    for name, a, b in fieldPairs(s.shotLog, d.shotLog):
      doAssert a != b, "shot log field " & name & " is at its default"
    for name, a, b in fieldPairs(s.spectrum.window, d.spectrum.window):
      doAssert a != b, "spectrum window field " & name & " is at its default"
    for name, a, b in fieldPairs(s.spectrum.live, d.spectrum.live):
      doAssert a != b, "spectrum live field " & name & " is at its default"
    for name, a, b in fieldPairs(s.plotOptions, d.plotOptions):
      doAssert a != b, "plot options " & name & " are at their defaults"
    for name, a, b in fieldPairs(s.tray, d.tray):
      doAssert a != b, "tray field " & name & " is at its default"
    let (back, problems) = roundTrip(s)
    doAssert problems.len == 0, $problems
    doAssert back == s, $back
    doAssert settingsDocument(back) == settingsDocument(s)

  block defaultsRoundTrip:
    let (back, problems) = roundTrip(Settings())
    doAssert problems.len == 0, $problems
    doAssert settingsDocument(back) == settingsDocument(Settings())
    doAssert back.sortPresets == @SortPresets and back.readout == @DefaultReadout
    doAssert back.plot.display.fixedClip.isNaN, "no Fixed amplitude yet stays none"
    doAssert back.window.width == 0

  block names:
    for table in persistedNames():
      for i, n in table:
        doAssert isNifIdent(n), n
        doAssert n notin table[0 ..< i], "twice: " & n

  block anUnknownSizeIsAutomatic:
    for damaged in ["percent300", "7", "(a b)", ""]:
      var problems: seq[string]
      let s = readSettings("(settings (version 1) (size " & damaged & "))", "settings.nif",
          Settings(), problems)
      doAssert s.uiSize == uiAutomatic, damaged & " gave " & $s.uiSize
      doAssert problems.len == 1 and "size" in problems[0], damaged & " said " & $problems

  block missingKeepTheBase:
    let base = everyFieldSet()
    var problems: seq[string]
    let s = readSettings("(settings (version 1) (theme \"x\"))", "settings.nif", base, problems)
    doAssert problems.len == 0, $problems
    doAssert s.theme == "x"
    var want = base
    want.theme = "x"
    doAssert s == want

  block unknownAndUnusable:
    var problems: seq[string]
    let text = """(.nif27)
(settings
 (version 1)
 (colourScheme dark)
 (window (x 10) (y "far") (width 800) (height 600) (depth 3))
 (plot (mode sideways) (overlap 50) (gainDb 6.0) (fills positive up) (zoom 3))
 (readout time nonsense amplitude)
 (scale (length mile) (speed true))
 (calibrations (monitor "A" -5) (monitor "B" 120))
 (sortPresets (preset "" (key line)) (preset "Ok" (key offset) (key sideways)))
 (recentFiles "/a" 5 "/b" "/a"))
(extra)"""
    let s = readSettings(text, "settings.nif", Settings(), problems)
    let all = problems.join("\n")
    for part in ["line 4: (colourScheme) in (settings) is not a setting",
        "line 5: (y) needs a whole number", "line 5: (depth) in (window)",
        "line 6: (mode) needs one of density, wiggle, wiggleDensity",
        "(overlap) needs a number from 0.1 to 10", "(fills) needs one of positive, negative",
        "line 6: (zoom) in (plot)", "line 7: (readout) needs one of",
        "line 8: (length) needs one of inch, cm", "(monitor) needs pixels per inch",
        "line 10: (sortPresets) needs", "(key) needs one of rcvLine", "(recentFiles) needs strings",
        "line 12: (extra) in (the document)"]:
      doAssert part in all, part & " not in:\n" & all
    doAssert s.window == WindowPlacement(x: 10, y: 0, width: 800, height: 600)
    doAssert s.plot.display.mode == dmWiggle and s.plot.display.overlap == 1.0
    doAssert s.plot.display.gainDb == 6.0 and s.plot.display.fills == {wfPositive}
    doAssert s.readout == @[rfTime, rfAmplitude]
    doAssert s.scale == ScaleUnits(length: luInch, speed: true)
    doAssert s.calibrations == @[Calibration(monitor: "B", ppi: 120)]
    doAssert s.sortPresets == @[SortPreset(name: "Ok", keys: @[SortKey(field: hfOffset)])]
    doAssert s.recentFiles == @["/a", "/b"]

  block itemThreadsApplied:
    # The threads of the folder reports: a number set reaches the jobs at once, 0 is the
    # automatic number, more than the cap is the cap, and a restart reads it from the file.
    let dir = tmp / "app8"
    createDir(dir)
    var st = appIn(dir)
    doAssert st.settings.itemThreads == 0 and st.itemThreads == defaultItemThreads()
    for (asked, got) in [(3, 3), (0, defaultItemThreads()), (999, MaxItemThreads)]:
      var s = st.settings
      s.itemThreads = asked
      st.apply Command(kind: ckSettings, settings: s)
      doAssert st.itemThreads == got, $asked & " gave " & $st.itemThreads
    var s = st.settings
    s.itemThreads = 3
    st.apply Command(kind: ckSettings, settings: s)
    st.flushFiles()
    st.shutdown()
    var again = appIn(dir)
    doAssert again.settings.itemThreads == 3 and again.itemThreads == 3
    again.shutdown()
    var problems: seq[string]
    for bad in ["(itemThreads 99)", "(itemThreads -1)", "(itemThreads many)"]:
      problems.setLen 0
      let r = readSettings("(settings (version 1) " & bad & ")", "settings.nif", Settings(),
        problems)
      doAssert r.itemThreads == 0 and problems.len == 1, bad & ": " & $problems

  block noUsableFieldKeepsTheReadout:
    # A typing mistake in the only field named keeps the status bar's fields;
    # an empty list is a choice of no fields.
    var problems: seq[string]
    let base = Settings(readout: @[rfAmplitude, rfTime])
    let s = readSettings("(settings (version 1) (readout tme))", "settings.nif", base, problems)
    doAssert s.readout == base.readout, $s.readout
    doAssert problems.len == 1 and "(readout) needs one of" in problems[0], $problems
    problems.setLen 0
    doAssert readSettings("(settings (version 1) (readout))", "settings.nif", base,
      problems).readout.len == 0

  block versions:
    var problems: seq[string]
    discard readSettings("(settings (theme \"a\"))", "settings.nif", Settings(), problems)
    doAssert problems.len == 1 and "gives no (version)" in problems[0], $problems
    problems.setLen 0
    let s = readSettings("(settings (version 7) (theme \"a\") (hologram on))", "settings.nif",
      Settings(), problems)
    doAssert s.theme == "a"
    doAssert problems.len == 2 and "written by a newer viewSEG (settings version 7" in
      problems[1], $problems
    for notSettings in ["", "(layout)", "(.nif27)", "5"]:
      try:
        discard readSettings(notSettings, "settings.nif", Settings(), problems)
        doAssert false, "read " & notSettings
      except NifError as e:
        doAssert "holds no (settings ...)" in e.msg, e.msg

  block windowsAndLinux:
    # Written on Windows (CR LF, backslashes) or on Linux (LF), it reads the
    # same anywhere: the reader does not depend on the system.
    let s = everyFieldSet()
    let lf = settingsDocument(s)
    doAssert "\r" notin lf
    for text in [lf, lf.replace("\n", "\r\n"), lf.replace("\n", "\r\n").replace("\r\n", "\n")]:
      var problems: seq[string]
      let back = readSettings(text, "settings.nif", Settings(), problems)
      doAssert problems.len == 0, $problems
      doAssert back == s
      doAssert back.recentFiles[0] == r"C:\Data\shot (1).sgd"
      doAssert back.recentFolders[0] == r"\\server\share\line 7"
    # A hand-written Windows file, with its own line breaks and an editor's BOM.
    let hand = "\xEF\xBB\xBF(.nif27)\r\n(settings\r\n (version 1)\r\n" &
      " (recentFiles \"C:\\5CData\\5Cx.sgy\" \"D:/y.segy\")\r\n)\r\n"
    var problems: seq[string]
    doAssert readSettings(hand, "settings.nif", Settings(), problems).recentFiles ==
      @[r"C:\Data\x.sgy", "D:/y.segy"]
    doAssert problems.len == 0

  block noFile:
    let dir = tmp / "none"
    let got = loadSettings(dir / SettingsFileName)
    doAssert got.notes.len == 0 and got.saveable and not got.rewrite
    doAssert settingsDocument(got.settings) == settingsDocument(Settings())

  block damaged:
    let good = settingsDocument(everyFieldSet())
    var rng = initRand(11)
    var cases = @[good[0 ..< good.len div 2], good[0 ..< 30], "\x00\x01\x02 not NIF at all",
      "(settings (theme \"x\\G1\"))", repeat("(a ", 1000) & repeat(")", 1000),
      "(settings (version 1) (window (x 1)", ""]
    var noise = newString(3000)
    for c in noise.mitems: c = char(rng.rand(255))
    cases.add noise
    for i, text in cases:
      let dir = tmp / ("damaged" & $i)
      createDir(dir)
      let file = dir / SettingsFileName
      writeFile(file, text)
      let got = loadSettings(file)
      doAssert settingsDocument(got.settings) == settingsDocument(Settings()), "case " & $i
      doAssert got.saveable and got.rewrite
      doAssert not fileExists(file), "the damaged file is moved aside"
      let b = backups(dir)
      doAssert b.len == 1 and readFile(b[0]) == text, "case " & $i & ": " & $b
      doAssert got.notes.len == 1 and got.notes[0].severity == sevWarning
      doAssert "could not be read" in got.notes[0].text and b[0] in got.notes[0].text,
        got.notes[0].text

  block tooLarge:
    let dir = tmp / "large"
    createDir(dir)
    let file = dir / SettingsFileName
    writeFile(file, "(settings (theme \"" & repeat("x", MaxNifBytes) & "\"))")
    let got = loadSettings(file)
    doAssert "larger than 4 MB" in got.notes[0].text, got.notes[0].text
    doAssert backups(dir).len == 1

  block someProblems:
    let dir = tmp / "some"
    createDir(dir)
    let file = dir / SettingsFileName
    let text = "(settings (version 1) (theme \"everforest-light\") (gadget 1))"
    writeFile(file, text)
    let got = loadSettings(file)
    doAssert got.settings.theme == "everforest-light"
    doAssert got.rewrite and fileExists(file)
    let b = backups(dir)
    doAssert b.len == 1 and readFile(b[0]) == text
    doAssert got.notes.len == 2 and b[0] in got.notes[0].text and "(gadget)" in got.notes[1].text

  block backupsArePruned:
    let dir = tmp / "pruned"
    createDir(dir)
    let file = dir / SettingsFileName
    for i in 0 ..< KeptBackups + 3:
      writeFile(file & ".2020010" & $i & "-000000" & BackupSuffix, "old")
    writeFile(file, "(")
    discard loadSettings(file)
    let b = backups(dir)
    doAssert b.len == KeptBackups, $b
    var newest = false
    for f in b:
      if readFile(f) == "(": newest = true
    doAssert newest, "the new backup is kept"

  block siteDefaults:
    let dir = tmp / "site"
    createDir(dir)
    let site = dir / "site.nif"
    writeFile(site, "(settings (version 1) (theme \"site-theme\") (readout time ffid))")
    let user = dir / SettingsFileName
    writeFile(user, "(settings (version 1) (readout amplitude))")
    let got = loadSettings(user, site)
    doAssert got.notes.len == 0, $got.notes
    doAssert got.settings.theme == "site-theme", "the site's value where the user's has none"
    doAssert got.settings.readout == @[rfAmplitude]
    doAssert got.defaults.theme == "site-theme" and got.defaults.readout == @[rfTime, rfRecord]
    writeFile(site, "(settings")
    let broken = loadSettings(user, site)
    doAssert broken.settings.theme == "" and broken.settings.readout == @[rfAmplitude]
    doAssert "site's default settings could not be read" in broken.notes[0].text
    doAssert fileExists(site), "a site file is never moved"

  block clearedOverSite:
    let dir = tmp / "cleared"
    createDir(dir)
    let site = dir / "site.nif"
    let user = dir / SettingsFileName
    let defaults = Settings(files: FilesView(subfolders: true, listSignatureFiles: false),
      map: MapOptions(foldLayer: true, foldActual: true, foldDifference: true, foldStored: true,
        colourBy: cbRms, colourSide: 1, colourComponent: 2,
        foldOffsets: "0, 100, 200, 300", foldOffsetClass: 3, foldSectors: 8, foldSector: 2,
        positionTolerance: 10))
    writeFile(site, settingsDocument(defaults))
    let first = loadSettings(user, site)
    doAssert first.notes.len == 0, $first.notes
    doAssert first.settings.files == defaults.files and first.settings.map == defaults.map
    var st = initAppState()
    st.keepSettingsIn(dir, first)
    st.apply Command(kind: ckSubfolders, subfolders: false)
    var s = st.settings
    s.files.listSignatureFiles = true
    s.map = MapOptions()
    st.apply Command(kind: ckSettings, settings: s)
    st.shutdown()
    let next = loadSettings(user, site)
    doAssert next.notes.len == 0, $next.notes
    doAssert next.settings.files == FilesView(), $next.settings.files
    doAssert next.settings.map == MapOptions(), $next.settings.map

  block clearedDisplayOverSite:
    let dir = tmp / "clearedDisplay"
    createDir(dir)
    let site = dir / "site.nif"
    let user = dir / SettingsFileName
    var defaults = Settings()
    defaults.plot.display = DisplaySettings(firstBreaks: true, breakShowPicks: false,
      breakShowModel: false, breakShowWeak: true, breakSize: bzLarge, normAround: true,
      normBeforeMs: 5, normAfterMs: 7)
    writeFile(site, settingsDocument(defaults))
    let first = loadSettings(user, site)
    doAssert first.notes.len == 0, $first.notes
    let site0 = first.settings.plot.display
    doAssert site0.firstBreaks and not site0.breakShowPicks and not site0.breakShowModel and
      site0.breakShowWeak and site0.breakSize == bzLarge and site0.normAround and
      site0.normBeforeMs == 5 and site0.normAfterMs == 7, $site0
    var st = initAppState()
    st.keepSettingsIn(dir, first)
    var s = st.settings
    s.plot.display = DisplaySettings()
    st.apply Command(kind: ckSettings, settings: s)
    st.shutdown()
    let next = loadSettings(user, site)
    doAssert next.notes.len == 0, $next.notes
    let d = next.settings.plot.display
    doAssert not d.firstBreaks and d.breakShowPicks and d.breakShowModel and
      not d.breakShowWeak and d.breakSize == bzMedium and not d.normAround and
      d.normBeforeMs == DefaultAroundBeforeMs and d.normAfterMs == DefaultAroundAfterMs, $d

  block resetDisplayOverSite:
    withFixtures(fx):
      let dir = tmp / "resetDisplay"
      createDir(dir)
      let site = dir / "site.nif"
      let user = dir / SettingsFileName
      const inherited = DisplaySettings(breakPickOn: pbAsRecorded,
        breakPickColour: Rgba(r: 255, a: 255), breakModelColour: Rgba(b: 255, a: 255),
        fixedClip: 0.5)
      writeFile(site, """
        (settings (version 1) (plot
          (breakPickOn asRecorded)
          (breakPickColour "#ff0000")
          (breakModelColour "#0000ff")
          (fixedClip 0.5)))
        """)
      writeFile(user, "(settings (version 1))")
      let first = loadSettings(user, site)
      doAssert first.notes.len == 0, $first.notes
      doAssert first.settings.plot.display == inherited, "missing values inherit the site's"
      var st = initAppState()
      st.keepSettingsIn(dir, first)
      st.apply(Command(kind: ckOpen, paths: @[fx.surveySegy()]))
      doAssert st.settle(st.sessions.len == 1)
      st.apply(Command(kind: ckDisplay, panel: MainPanel, display: DisplaySettings()))
      st.shutdown()
      let next = loadSettings(user, site)
      doAssert next.notes.len == 0, "reset display must read without warnings: " & $next.notes
      let d = next.settings.plot.display
      doAssert d.breakPickOn == pbSmoothed, "the site's picking basis came back"
      doAssert d.breakPickColour == Rgba(), "the site's pick colour came back"
      doAssert d.breakModelColour == Rgba(), "the site's model colour came back"
      doAssert d.fixedClip.isNaN, "the Fixed amplitude must be unset after restart"

  block invalidFixedAmplitude:
    let invalid = Settings(plot: PlotDefaults(display: DisplaySettings(fixedClip: -1)))
    var problems: seq[string]
    let back = readSettings(settingsDocument(invalid), "settings.nif", Settings(), problems)
    doAssert problems.len == 0 and back.plot.display.fixedClip.isNaN,
      "an unusable Fixed amplitude must write as zero"

  block clearedVibratorOverSite:
    let dir = tmp / "clearedVibrator"
    createDir(dir)
    let site = dir / "site.nif"
    let user = dir / SettingsFileName
    var defaults = Settings()
    defaults.plotOptions.vibrator = VibratorOptions(setupOpen: true, setupSet: true,
      targetTyped: true)
    writeFile(site, settingsDocument(defaults))
    let first = loadSettings(user, site)
    doAssert first.notes.len == 0, $first.notes
    doAssert first.settings.plotOptions.vibrator.setupOpen
    var st = initAppState()
    st.keepSettingsIn(dir, first)
    var s = st.settings
    s.plotOptions.vibrator.setupOpen = false
    s.plotOptions.vibrator.targetTyped = false
    st.apply Command(kind: ckSettings, settings: s)
    st.shutdown()
    let next = loadSettings(user, site)
    doAssert next.notes.len == 0, $next.notes
    doAssert not next.settings.plotOptions.vibrator.setupOpen, "setupOpen came back"
    doAssert first.settings.plotOptions.vibrator.targetTyped and
      not next.settings.plotOptions.vibrator.targetTyped, "targetTyped came back"

  block debounce:
    let dir = tmp / "app2"
    var st = appIn(dir)
    var s = st.settings
    s.theme = "a"
    st.apply Command(kind: ckSettings, settings: s)
    let at = getMonoTime()
    st.persist(at)
    st.persist(at + SaveDelay div 2)
    sleep 200 # time for a write handed over too early
    doAssert not fileExists(dir / SettingsFileName), "saved before the delay"
    st.persist(at + SaveDelay * 2)
    doAssert waitUntil(fileExists(dir / SettingsFileName))
    doAssert "(theme \"a\")" in readFile(dir / SettingsFileName)
    s.theme = "b"
    st.apply Command(kind: ckSettings, settings: s)
    st.shutdown() # saves what is left
    doAssert "(theme \"b\")" in readFile(dir / SettingsFileName)
    var problems: seq[string]
    doAssert readSettings(readFile(dir / SettingsFileName), "x", Settings(), problems).theme == "b"

  block noChangeNoSave:
    let dir = tmp / "app3"
    var st = appIn(dir)
    st.apply Command(kind: ckSettings, settings: st.settings) # the same: no change
    st.shutdown()
    doAssert not fileExists(dir / SettingsFileName)

  block rewrittenWhenItHadProblems:
    let dir = tmp / "app4"
    createDir(dir)
    writeFile(dir / SettingsFileName, "(settings (version 1) (theme \"t\") (gadget 1))")
    var st = appIn(dir)
    doAssert st.log.has("(gadget)", sevWarning)
    st.flushFiles()
    let text = readFile(dir / SettingsFileName)
    doAssert "gadget" notin text and "(theme \"t\")" in text
    st.shutdown()

  block unreadableIsLeftAlone:
    # A settings file that could be neither read nor moved aside is never
    # written over, also once the named layouts are kept in the same folder.
    let dir = tmp / "app7"
    createDir(dir)
    let file = dir / SettingsFileName
    writeFile(file, "the user's settings, which this run could not read")
    var st = initAppState()
    st.keepSettingsIn(dir, LoadedSettings(saveable: false,
      notes: @[(sevWarning, "could not be read nor moved aside")]))
    st.keepLayoutsIn(dir, [])
    var s = st.settings
    s.theme = "changed"
    st.apply Command(kind: ckSettings, settings: s)
    st.apply Command(kind: ckResetSettings)
    st.apply Command(kind: ckLayout, arrangement: "[Window][x]\n")
    st.apply Command(kind: ckSaveLayout, layoutName: "kept")
    st.flushFiles()
    doAssert readFile(file) == "the user's settings, which this run could not read"
    doAssert backups(dir).len == 0
    doAssert fileExists(layoutPath(dir, "kept")), "the named layout is still kept"
    st.shutdown()
    doAssert readFile(file) == "the user's settings, which this run could not read"
    doAssert st.settingsFile == ""

  block twoResetsKeepBoth:
    # Two resets before the disk thread wrote the first one's backup: each
    # keeps its own, so the settings before the first are not lost.
    let dir = tmp / "app8"
    var st = appIn(dir)
    var s = everyFieldSet()
    st.apply Command(kind: ckSettings, settings: s)
    st.apply Command(kind: ckResetSettings)
    var t = st.settings
    t.theme = "between the resets"
    st.apply Command(kind: ckSettings, settings: t)
    st.apply Command(kind: ckResetSettings)
    st.flushFiles()
    var kept: seq[string]
    for b in backups(dir): kept.add readFile(b)
    doAssert kept.len == 2, $kept.len & " backups"
    doAssert settingsDocument(s) in kept, "the settings before the first reset are lost"
    st.shutdown()

  block exportImportReset:
    let dir = tmp / "app5"
    var st = appIn(dir)
    var s = everyFieldSet()
    st.apply Command(kind: ckSettings, settings: s)
    let exported = tmp / "exported" / "mine.nif"
    st.apply Command(kind: ckExportSettings, docPath: exported)
    st.flushFiles()
    doAssert st.settle(st.log.has("Settings exported to " & exported & "."))
    st.apply Command(kind: ckResetSettings)
    doAssert st.settings.theme == "" and st.settings.readout == @DefaultReadout
    doAssert st.settings.recentFiles == s.recentFiles and st.settings.window == s.window,
      "a reset keeps the recent files and the window's place"
    doAssert st.log.has("Settings reset to their defaults")
    st.flushFiles()
    doAssert backups(dir).len == 1 and readFile(backups(dir)[0]) == settingsDocument(s)
    st.apply Command(kind: ckImportSettings, docPath: exported)
    doAssert st.settle(st.log.has("Settings imported from " & exported & "."))
    doAssert st.settings == s
    writeFile(tmp / "broken.nif", "(settings (theme")
    st.apply Command(kind: ckImportSettings, docPath: tmp / "broken.nif")
    doAssert st.settle(st.log.has("Cannot import the settings", sevError))
    doAssert st.settings == s, "a broken import changes nothing"
    st.apply Command(kind: ckImportSettings, docPath: tmp / "missing.nif")
    doAssert st.settle(st.log.has("Cannot import the settings in " & tmp / "missing.nif",
      sevError))
    st.shutdown()

  block importHoldsNoFrame:
    # The disk thread reads an import and makes its NIF tree, so the frame that
    # takes in a document at the reader's bound (4 MB) only reads the tree;
    # and of a document of tens of thousands of unknown settings only the
    # first problems are worded.
    let dir = tmp / "app5b"
    var st = appIn(dir)
    var text = "(.nif27)\n(settings (version 1) (theme \"everforest-dark\")\n"
    while text.len < MaxNifBytes - 70_000:
      text.add " (recentFiles \"" & "x".repeat(60_000) & "\")\n"
    text.add ")\n"
    writeFile(tmp / "large.nif", text)
    st.apply Command(kind: ckImportSettings, docPath: tmp / "large.nif")
    var longest = Duration()
    doAssert waitUntil((
      let t0 = ownTime()
      discard st.drainInbox()
      longest = max(longest, ownTime() - t0)
      st.log.has("Settings imported from " & tmp / "large.nif")))
    doAssert longest < initDuration(milliseconds = 25), "taking in the import held a frame " &
      $longest.inMilliseconds & " ms"
    doAssert st.settings.theme == "everforest-dark"
    var many = "(.nif27)\n(settings (version 1)\n"
    for i in 0 ..< 40_000: many.add "(gadget)\n"
    many.add "(cursorLine true))\n"
    var problems: seq[string]
    let s = readSettings(many, "many.nif", Settings(), problems)
    doAssert s.cursorLine and problems.len == 40_000
    for i, p in problems:
      doAssert (p.len > 0) == (i < WordedProblems), $i & ": " & p
    st.shutdown()

  block newPlotsFollow:
    withFixtures(fx):
      let a = fx.surveySegy()
      let b = fx.longSpreadSegy()
      let dir = tmp / "app6"
      block firstRun:
        var st = appIn(dir)
        st.apply Command(kind: ckOpen, paths: @[a])
        doAssert st.settle(st.sessions.len == 1)
        doAssert st.settings.recentFiles == @[a] and st.settings.recentFolders == @[fx.dir]
        var d = st.panel(MainPanel).layers[0].display
        doAssert d.mode == dmWiggle
        d.mode = dmDensity
        d.gain = dgNone
        d.gainDb = 6
        st.apply Command(kind: ckDisplay, panel: MainPanel, display: d)
        st.apply Command(kind: ckReverseAll, panel: MainPanel, reverse: true)
        doAssert st.panel(MainPanel).layers[0].reversed
        let order = @[SortKey(field: hfOffset, descending: true)]
        st.apply Command(kind: ckSort, panel: MainPanel, order: order)
        st.apply Command(kind: ckHeader, panel: MainPanel,
          header: HeaderChoice(auto: false, fields: @[hfChannel]))
        doAssert st.settings.customOrder == order, "the user's own keys are kept"
        st.apply Command(kind: ckClose, file: st.sessions[0].id)
        doAssert st.settle(st.log.has("Closed "))
        st.apply Command(kind: ckOpen, paths: @[b])
        doAssert st.settle(st.sessions.len == 1)
        let p = st.panel(MainPanel)
        doAssert p.layers[0].display.mode == dmDensity and p.layers[0].display.gainDb == 6
        doAssert not p.layers[0].reversed, "polarity is not kept for a new plot"
        doAssert "revers" notin settingsDocument(st.settings), "polarity is not a setting"
        doAssert p.layers[0].order == order and p.header.fields == @[hfChannel]
        doAssert st.settings.recentFiles == @[b, a]
        st.shutdown()
      block secondRun:
        var st = appIn(dir)
        doAssert st.settings.recentFiles == @[b, a]
        st.apply Command(kind: ckOpen, paths: @[a])
        doAssert st.settle(st.sessions.len == 1)
        let p = st.panel(MainPanel)
        doAssert p.layers[0].display.mode == dmDensity and p.layers[0].display.gain == dgNone
        doAssert p.layers[0].order == @[SortKey(field: hfOffset, descending: true)]
        doAssert st.settings.recentFiles == @[a, b]
        st.shutdown()

  removeDir(tmp)

when isMainModule:
  main()
