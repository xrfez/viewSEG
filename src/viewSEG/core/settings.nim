## The user's settings: everything the program remembers between runs.
## The theme, where the main window was, the recent files, folders and
## projects (and the project open at the quit, opened again at start), what
## a new plot window starts with (display, order, display header, which traces), how
## scales are stated, each monitor's calibration, the status bar's fields,
## the sort presets, the user's own sort keys, the Messages window's
## toggles, the plot's cursor time line, whether the Files window follows
## the latest file, where the map shows the point under the pointer, the
## survey import's options (Project > Import survey), the Headers window's
## tabs, toggles and columns, the Shot log window's follow tick, the Slice by shot log window's record length, whether
## killed traces are hidden, how the spectrum windows show their spectra, the
## named display presets, the
## colours of a multi-component record, the level agent control runs at, and
## whether a plot shows a physical value in metric or imperial units.
## Every field has a default.
##
## Changed only through `Command`s (`core/state`): `ckSettings` for the
## whole object, `ckMapFilters` for map filters, `ckMapOptions` for the map's display options,
## `ckFollowLatest` for following the newest file, `ckReportOptions` for report folder scans,
## `ckNoiseOptions` for noise exclusion, `ckHeadersOptions` for the Headers window,
## `ckShotLogOptions` for the Shot log window's follow tick,
## `ckComponentColours` for the four component colours,
## `ckAgentLevel` for the agent control level,
## and the plot window's own commands (display, sort, display header, trace filter), which
## the new plot window defaults follow. Saved as NIF
## (`core/settingsnif`) by `AppState`, which keeps two: those in effect for
## the session and the saved copy. A click or an admitted `ckMapFilters`, `ckMapOptions`,
## `ckFollowLatest`, `ckReportOptions`, `ckNoiseOptions`, `ckHeadersOptions`, `ckShotLogOptions`
## or `ckComponentColours` command updates both. `carried` takes a settings change made in the window
## from one to the other.

import std/[math, sequtils]
import agentlevels, components, displaypresets, geometry, itempool, join, log, mapkinds, noisearea,
  outputrevision, panels, pickerplaces, plotoptions, readout, scales, sensors, shotlayout, spectra,
      tracetable, units

export agentlevels, displaypresets, join, mapkinds, noisearea, pickerplaces, plotoptions, readout,
    scales, sensors, shotlayout, spectra, units

const
  DefaultRecordMs* = 10_000.0 ## the Slice by shot log window's record length to begin with
  MinRecordMs* = 0.001        ## the shortest record length kept in the settings, in ms
  MaxRecordMs* = 86_400_000.0 ## the longest, a day

func usableRecordMs*(ms: float64): bool =
  ## Whether `ms` is a record length the settings keep: a number from `MinRecordMs` to
  ## `MaxRecordMs`.
  ms >= MinRecordMs and ms <= MaxRecordMs

const MaxRecordsAgeDays* = 36_500 ## `Settings.recordsAgeDays` at most: a hundred years

type
  Calibration* = object
    ## A monitor's measured pixel size.
    monitor*: string ## the monitor, as the frontend names it (its name and size in pixels)
    ppi*: float64    ## framebuffer pixels per inch

  WindowPlacement* = object
    ## Where the main window was, in the desktop's coordinates: its place
    ## and size when not maximized. A `width` of 0: never saved, so the
    ## window opens at its default size where the desktop puts it.
    x*, y*: int
    width*, height*: int
    maximized*: bool

  PlotDefaults* = object
    ## What a new plot window starts with: the display, the order, the
    ## display header, the filters and which traces (seismic, auxiliary)
    ## chosen last. Polarity is not kept: reversing it is an operation on
    ## the data, not a way of looking at it; nor is showing a plot raw
    ## (`Processing.raw`). Which components are off is not kept: that choice
    ## holds for one file and starts all on for the next.
    display*: DisplaySettings
    order*: seq[SortKey]
    header*: HeaderChoice
    processing*: Processing
    seismic*: bool = true ## seismic traces
    auxiliary*: bool ## auxiliary traces
    templateOnly*: bool ## only the traces the record's template lists (`TraceFilter.templateOnly`)

  AuxDefaults* = object
    ## What the Aux window starts with and keeps: its display (wiggles; the gain types
    ## it offers, Normalized at first; a trace spacing of swing; a red wiggle line and
    ## positive fill, black negative fill) and its display header. Not the main plot's:
    ## its gain, fills and look are its own.
    display*: DisplaySettings = DisplaySettings(gain: dgNormalized, overlap: 1.0,
      colours: pcRedPaper)
    header*: HeaderChoice

  MessagesView* = object
    ## How the Messages window shows the log.
    autoScroll*: bool = true ## follow new messages; off: stay where the user scrolled
    hidden*: set[Severity]   ## severities not shown (an error hides with sevFatal)

  TrayOptions* = object
    ## The program's icon in the system tray (the notification area).
    icon*: bool = true
      ## the icon is there, with a menu: Show viewSEG, Open file..., Quit
    minimize*: bool
      ## minimizing the main window hides it in the tray instead of the
      ## taskbar (with the icon on)

  FilesView* = object
    ## How the Files window follows its folder.
    followLatest*: bool
      ## show each new file in the plot once it is completely written; off:
      ## the plot stays on the file the user chose
    subfolders*: bool
      ## list the files of the folder's subfolders too ("Include subfolders"), when no
      ## project is open (a project keeps its own)
    listSignatureFiles*: bool = true
      ## list a vibrator controller's `.dat` and `.vib` signature files in the Files window,
      ## step through them and follow them like seismic files ("Signature files"); off: they
      ## stay in the scan, counted, and are left out of the table, the steps and Follow
    prepareNext*: bool = true
      ## open the next file of the list in the background while one is
      ## shown (its index, its first view's samples), so that stepping
      ## through a folder on a slow drive does not wait at every file

  MapInfo* = enum
    ## Where the map shows the information of the point under the pointer.
    miPopup = "popup" ## in a popup beside the pointer
    miStrip = "strip" ## in a strip along the map's bottom edge

  MapLengths* = enum
    ## The unit the map's scale bar and ruler state lengths in.
    dlSurvey = "the survey's unit" ## as the survey's coordinates are
    dlMetres = "metres"
    dlFeet = "feet"                ## international feet: 0.3048 m
    dlUsFeet = "US survey feet"    ## 1200/3937 m

  MapOptions* = object
    ## How the map shows what it shows.
    info*: MapInfo    ## where the point under the pointer is described
    lengths*: MapLengths
      ## the unit of the scale bar's and the ruler's lengths, converted from
      ## the survey's when another is chosen
    hiddenGroups*: set[MapGroup]
      ## the groups of layers hidden as a whole (the Preplot, the Recorded)
    templateBox*: bool
      ## the box round the spread planned for the record shown and for the
      ## shot under the pointer is drawn (off by default)
    spreadTemplate*: TemplateSpec
      ## what planned spreads are generated from when no relation file is loaded
    foldLayer*: bool
      ## the pre-plot fold of the survey's X records is drawn as a heat map under
      ## the points (off by default)
    foldActual*, foldDifference*: bool
      ## the fold of the traces recorded in the files the Files window lists, and the
      ## difference (planned less recorded), drawn in place of the pre-plot's: one fold layer
      ## at a time (off by default)
    foldStored*: bool
      ## the fold layers draw the project's stored fold, not a count of the files (off by
      ## default)
    colourBy*: ColourBy
      ## what the survey's stations are coloured by (off by default)
    colourSide*: int ## the stations coloured: 0 receivers, 1 sources
    colourComponent*: int = -1
      ## the component whose figure colours them: -1 all traces, else 0..3 (Hydrophone,
      ## Vertical, Inline, Crossline)
    foldAlong*, foldAcross*: float64
      ## its bin sizes along the receiver lines and across them, in the survey's
      ## unit; 0: the natural bin (half the receiver interval, half the source interval)
    foldOffsets*: string
      ## the offset class edges the fold layers can be restricted to, in the survey's length
      ## unit, as `core/foldsplit.edgesText` gives them ("0, 1000, 2000"); empty: none
    foldOffsetClass*: int
      ## the class drawn: 0 for all offsets, else the class + 1
    foldSectors*: int ## the azimuth sectors (none, or 2 to 36), the first starting at north
    foldSector*: int ## the sector drawn: 0 for all bearings, else the sector + 1
    folderShots*: bool = true
      ## the survey's sources whose record is in a file of the folder listed are marked
    filters*: set[MapFilter]
      ## the filters the map marks (none by default)
    positionTolerance*: float64
      ## how far a trace's own header position may be from its position in force before the
      ## filter "header position disagrees with the survey" marks it, in the survey's unit;
      ## 0: the default, 5 (16 when the survey is in feet)

  HeadersTab* = enum
    ## The Headers window's tabs.
    htSummary = "Summary"
    htFile = "File headers"
    htTrace = "Trace"
    htTable = "Trace table"

  TraceTab* = enum
    ## The Trace tab's own tabs.
    ttHeader = "Header" ## every header field of the traces
    ttData = "Data"     ## their samples

  HeaderColumn* = enum
    ## The columns of the header tables that can be shown or hidden.
    hcDescription = "Description" ## the field in plain words
    hcName = "Name"               ## its name as parseSEG and the patches give it (block.field)
    hcBytes = "Bytes"             ## the bytes it takes in its block, from 1
    hcOffset = "Offset"           ## the file offset of its first byte

  HeadersView* = object
    ## How the Headers window shows what it shows.
    tab*: HeadersTab                                       ## the tab shown
    traceTab*: TraceTab                                    ## the Trace tab's own tab shown
    followPointer*: bool = true
      ## with no trace selected, the Trace tab shows the trace under the
      ## pointer (in the plot, or a receiver's on the map)
    asDisplayed*: bool
      ## the Data tab's samples after the edits, the polarity and the
      ## display gain's processing; off: as recorded
    columns*: set[HeaderColumn] = {hcDescription, hcBytes} ## the columns shown
    tableFields*: seq[string] = @DefaultTableFields
      ## the trace table's columns, after the trace's number (`core/tracetable`)
    tableScope*: TableScope ## the trace table's rows: the record shown, or the file

  ShotLogView* = object
    ## How the Shot log window follows the plot.
    followPlot*: bool
      ## the grid shows the row of the trace under the pointer, of a selected
      ## signature, or of the selected file; off until ticked

  CutGatherView* = object
    ## What the Slice by shot log window offers again.
    recordMs*: float64 = DefaultRecordMs ## the record length, in ms
    correlated*: bool
      ## the records are correlated with the project's stored sweep as they are cut; off

  UntoldKind* = enum
    ## What a report takes the files of a folder whose kind cannot be told (one receiver and
    ## one source) for.
    ukNotChecked = "not checked" ## left out, unless every file that is told is of one side
    ukShot = "shot" ## shot gathers
    ukReceiver = "receiver" ## receiver gathers

  MissingView* = object
    ## What the Missing traces window offers again.
    folder*: string     ## the folder its Folder tab checks; "" for none chosen
    subfolders*: bool   ## the Folder tab also checks the folders inside it; off until ticked
    untold*: UntoldKind ## what the files whose kind cannot be told are taken for

  QualityView* = object
    ## What the Trace quality window offers again.
    folder*: string     ## the folder its Folder tab measures; "" for none chosen
    subfolders*: bool   ## the Folder tab also measures the folders inside it; off until ticked
    untold*: UntoldKind ## what the files whose kind cannot be told are taken for

  OutputView* = object
    ## What the Output window offers again.
    segyRevision*: OutputRevision ## the revision chosen for a SEG-Y file written
    segdRevision*: OutputRevision ## the revision chosen for a SEG-D file written

  SpectrumOptions* = object
    ## How the spectrum windows show their spectra: each new FFT window as
    ## the last one changed, the live panel as it was left.
    window*: SpectrumDisplay ## a new FFT window's (the whole trace by default)
    live*: SpectrumDisplay = SpectrumDisplay(time: stVisible)
      ## the live panel's (the visible time by default: it follows the view)

  AgentSettings* = object
    ## How far agent control may go. Saved in the settings file, never in a
    ## project: a project must not raise it.
    level*: AgentLevel = alKeep
      ## look, change, keep or write; keep when a file does not say

  ForceScale* = object
    ## The user's force scale for a vibrator signature file: display and the verdict only,
    ## the samples stay raw counts. Never shipped: a local setting.
    datCountsPerLbf*: float64 = NaN ## a `.dat`: counts per pound-force; NaN: counts
    vibAccMvPerCount*: float64 = NaN
      ## a `.vib`: the accelerometer constant (the header's sensitivity turns it into a
      ## force factor, `scaleOf`); NaN: pound-counts

  Settings* = object
    theme*: string                                ## the theme file's name; "" follows the system
    units*: UnitSystem
      ## how a plot shows a physical value (a mass, a force, a velocity);
      ## Metric, the default. An older file that does not say loads as Metric.
    amplitudeIn*: AmplitudeIn
      ## what the raw amplitude of the status bar is given in: counts (the default; an
      ## older file loads so), volts, or physical units through the project's sensors
    noise*: NoiseSettings
      ## how the noisy-trace test sets its exclusion area: automatic, or a fixed time, a
      ## radius or a number of stations
    window*: WindowPlacement
    recentFiles*: seq[string] ## the files opened last, newest first
    recentFolders*: seq[string] ## their folders, newest first
    recentProjects*: seq[string] ## the project folders opened last, newest first
    pickerPlaces*: seq[PickerPlace]
      ## where each file or folder picker was last used, by the picker's stable name
    lastProject*: string ## the project open at the quit; "" for none
    reopenProject*: bool = true ## start with the project open at the quit
    referenceId*: string
      ## the reference the plots use when no project is open; "" is the recorded reference, or the aux reference
    forceScale*: ForceScale ## a signature file's force scale (Vibrator window)
    vibRoles*: seq[string]
      ## the vibrator signature's roles chosen by hand, per file layout, when no project is
      ## open (`choiceText`)
    plot*: PlotDefaults
    aux*: AuxDefaults ## the Aux window's display and header
    scale*: ScaleUnits ## per inch or cm; time as ms per length or speed
    calibrations*: seq[Calibration] ## one per calibrated monitor
    readout*: seq[ReadoutField] = @DefaultReadout ## the status bar's fields, in order
    sortPresets*: seq[SortPreset] = @SortPresets ## the plot window's sort buttons
    customOrder*: seq[SortKey] ## the user's own keys, used last
    messages*: MessagesView ## the Messages window's toggles
    cursorLine*: bool ## the plot's cursor time line is on
    idleDraw*: bool = true
      ## draw a few times a second when nothing changes; off draws every refresh
    files*: FilesView ## the Files window's toggles
    map*: MapOptions ## the map's own settings
    join*: JoinOptions ## the geometry join's options, as set last
    headers*: HeadersView ## the Headers window's tabs and toggles
    shotLog*: ShotLogView ## the Shot log window's follow tick
    cutGather*: CutGatherView ## the Slice by shot log window's record length and tick
    output*: OutputView ## the Output window's revisions
    missing*: MissingView ## the Missing traces window's folder scan options
    quality*: QualityView ## the Trace quality window's folder scan options
    hideKilled*: bool
      ## killed traces are left out of the plot (the traces beside them close
      ## up); off: drawn blank
    itemThreads*: int
      ## how many files the folder reports read at once (`Jobs.setItemThreads`); 0:
      ## automatic, from the cores
    recordsAgeDays*: int = 365
      ## the records database's age limit (D150): a file not seen for this many days is in
      ## File memory's plan of old records, and at each open of the database a plan holding one
      ## is shown (never removed unasked); 0: no age limit and nothing automatic
    spectrum*: SpectrumOptions ## the spectrum windows' display
    plotOptions*: PlotOptions
      ## the New plot windows' options, per kind: a new window opens with them
    displayPresets*: seq[DisplayPreset] ## named displays, in the order made
    tray*: TrayOptions ## the tray icon and minimizing to it
    componentColours*: array[4, Rgba] = DefaultComponentColours
      ## hydrophone, vertical, inline, crossline: the Seismic window's
      ## component buttons and, on a multi-component record, its traces
    agent*: AgentSettings
      ## how far agent control may go; not stored in a project

func withAmplitudeIn*(s: Settings; a: AmplitudeIn): Settings =
  ## `s` with the amplitude read in `a`; in volts or physical units the raw amplitude is shown
  ## in the status bar, since that is the field that is converted.
  result = s
  result.amplitudeIn = a
  if a != aiCounts and rfRawAmplitude notin result.readout:
    result.readout.add rfRawAmplitude

func carriesRaw*(s: Settings): bool =
  ## Whether the tiles carry the samples as the file has them: the raw amplitude is a field of
  ## the status bar, or the amplitude is read in volts or physical units (which convert them).
  rfRawAmplitude in s.readout or s.amplitudeIn != aiCounts

func calibration*(s: Settings; monitor: string): float64 =
  ## The calibrated pixels per inch of `monitor`; NaN when it is not
  ## calibrated.
  for c in s.calibrations:
    if c.monitor == monitor: return c.ppi
  NaN

func ppiFor*(s: Settings; monitor: string; displayScale: float64): float64 =
  ## The pixels per inch of `monitor`: its calibration, else
  ## `defaultPpi(displayScale)`.
  let c = s.calibration(monitor)
  if c.isNaN: defaultPpi(displayScale) else: c

proc calibrate*(s: var Settings; monitor: string; ppi: float64) =
  ## Sets `monitor`'s pixels per inch; NaN removes its calibration. Raises
  ## `ValueError` for a value that is neither NaN nor positive and finite.
  if not ppi.isNaN and not (ppi > 0 and ppi < Inf):
    raise newException(ValueError, "pixels per inch must be positive, got " & $ppi)
  var kept: seq[Calibration]
  for c in s.calibrations:
    if c.monitor != monitor: kept.add c
  if not ppi.isNaN: kept.add Calibration(monitor: monitor, ppi: ppi)
  s.calibrations = kept

func remembered*(d: DisplaySettings): DisplaySettings =
  ## `d` as new plot windows keep it: shown. (The polarity is not a display
  ## setting: `Layer.reversed`.)
  result = d
  result.visible = true

func sameScale*(a, b: ForceScale): bool =
  ## Whether two force scales are the same (an empty one, NaN, equal to another).
  func eq(x, y: float64): bool = x == y or (x.isNaN and y.isNaN)
  eq(a.datCountsPerLbf, b.datCountsPerLbf) and eq(a.vibAccMvPerCount, b.vibAccMvPerCount)

func `==`*(a, b: ForceScale): bool =
  ## An empty scale (NaN) equals another empty one.
  sameScale(a, b)

func same[T](a, b: T): bool =
  ## `a == b`, a value that is not a number equal to itself (as the settings
  ## file has it), also inside a list of objects (the display presets).
  when T is SomeFloat: a == b or (a.isNaN and b.isNaN)
  elif T is seq[DisplayPreset]: samePresets(a, b)
  elif T is ForceScale: sameScale(a, b)
  else: a == b

func carried*[T: Settings | PlotDefaults | AuxDefaults | DisplaySettings](kept, before, after: T): T =
  ## `kept` with what changed from `before` to `after`: each setting that
  ## differs, as `after` has it. A new plot's defaults and their display are
  ## taken field by field (each is a choice of its own: a new display mode
  ## leaves the gain as `kept` has it); every other setting whole (a list, a
  ## placement, a group of toggles).
  result = kept
  for name, r in fieldPairs(result):
    for key, b, a in fieldPairs(before, after):
      when key == name:
        when r is PlotDefaults or r is AuxDefaults or r is DisplaySettings:
          r = carried(r, b, a)
        else:
          if not same(b, a): r = a

proc addRecent*(list: var seq[string]; item: string; most: Positive) =
  ## Puts `item` first in `list`, once, keeping at most `most` items.
  var kept = @[item]
  for x in list:
    if x != item and kept.len < most: kept.add x
  list = kept

func uniqueKeys*(order: openArray[SortKey]): seq[SortKey] =
  ## `order` with each field once, at its first place.
  for k in order:
    var seen = false
    for g in result:
      if g.sameField(k): seen = true
    if not seen: result.add k

func uniqueItems(list: openArray[string]): seq[string] =
  ## `list` without empty items, each once, at its first place.
  for x in list:
    if x.len > 0 and x notin result: result.add x

func current(presets: seq[SortPreset]): seq[SortPreset] =
  ## `presets` as the sort drop-down names them now. A file written before the
  ## orders were grouping and sub-sort calls the orders of line, point and
  ## component, and of component, line and point, "By Flag" and "By Component":
  ## they take their present names, and a list of just those two and
  ## Line/Station is the old default, replaced by the present one.
  result = presets
  for p in result.mitems:
    for (old, i) in [("By Flag", 2), ("By Component", 4)]:
      let now = SortPresets[i]
      if p.name == old and p.keys == now.keys and presets.allIt(it.name != now.name):
        p.name = now.name
  if result.len == 3 and result[0] == SortPresets[0] and result[1] == SortPresets[2] and
      result[2] == SortPresets[4]:
    result = @SortPresets

func cleaned*(s: Settings): (Settings, int) =
  ## `s` without what cannot be used (a calibration that is not positive
  ## and finite, a monitor calibrated twice: the last one counts, a field
  ## listed twice, a sort preset without a name or keys, or named twice, a
## display preset that cannot be named so, or named twice),
  ## and how many entries were dropped. A position tolerance out of its range is brought into
  ## it (`boundedTolerance`), uncounted. A recent file listed twice, or a
  ## sort key given twice in one order, is kept once without counting.
  var r = s
  r.calibrations.setLen 0
  for i in countdown(s.calibrations.high, 0):
    let c = s.calibrations[i]
    var seen = false
    for d in r.calibrations:
      if d.monitor == c.monitor: seen = true
    if c.ppi > 0 and c.ppi < Inf and not seen: r.calibrations.insert(c, 0)
  r.readout = cleaned(s.readout)
  r.sortPresets.setLen 0
  for p in s.sortPresets:
    var named = p.name.len == 0
    for q in r.sortPresets:
      if q.name == p.name: named = true
    if not named and p.keys.len > 0:
      r.sortPresets.add SortPreset(name: p.name, keys: uniqueKeys(p.keys))
  let dropped = s.sortPresets.len - r.sortPresets.len
  r.sortPresets = current(r.sortPresets)
  r.customOrder = uniqueKeys(s.customOrder)
  r.plot.order = uniqueKeys(s.plot.order)
  r.plot.display = remembered(s.plot.display)
  r.aux.display = forAux(remembered(s.aux.display))
  r.plot.processing = remembered(bounded(s.plot.processing))
  r.recentFiles = uniqueItems(s.recentFiles)
  r.recentFolders = uniqueItems(s.recentFolders)
  r.recentProjects = uniqueItems(s.recentProjects)
  if not (r.window.width > 0 and r.window.height > 0):
    r.window = WindowPlacement()
  r.map.spreadTemplate = bounded(s.map.spreadTemplate)
  r.map.positionTolerance = boundedTolerance(s.map.positionTolerance)
  r.noise = bounded(s.noise)
  r.itemThreads = clamp(s.itemThreads, 0, MaxItemThreads)
  r.recordsAgeDays = clamp(s.recordsAgeDays, 0, MaxRecordsAgeDays)
  r.displayPresets = cleaned(s.displayPresets)
  (r, s.calibrations.len - r.calibrations.len + s.readout.len - r.readout.len +
    dropped + s.displayPresets.len - r.displayPresets.len)
