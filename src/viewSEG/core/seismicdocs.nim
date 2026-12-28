## The Seismic window's control words and the named `seismicOptions` read.
## Controls without a tooltip have an empty explanation. The read describes the
## current Seismic panel and includes controls inside its popovers.

import std/[math, options, sequtils, strutils]
import breakmodel, components, editmarks, edits, firstbreaks, gainlabel, geometry, geophonefix,
    optiondocs,
    orientation,
  readout, scales, state, vendorfieldmenu
from numbertext import parseFloatGuarded
from settingsnif import colourText
from vendorfieldlist import VendorFieldList

type
  SeismicOption* = enum ## A control or repeated control family in the Seismic window.
    soPlace
    soFfid
    soGo
    soCancel
    soPrev
    soNext
    soZoomOut
    soFit
    soRecord
    soZoomIn
    soBack
    soDensity
    soWiggle
    soWiggleDensity
    soPositive
    soNegative
    soBreak
    soTemplate
    soSort
    soSortChoice
    soSortKey
    soSortDirection
    soSortUp
    soSortDown
    soSortRemove
    soSortAdd
    soSortApply
    soSortFile
    soSortCancel
    soSortVendor
    soSortVendorFilter
    soSeismic
    soAux
    soCorrelate
    soGear
    soLookTab
    soTracesTab
    soScalesTab
    soCursorLine
    soAcross
    soHideKilled
    soAutoFields
    soVendor
    soField
    soVendorFilter
    soVendorField
    soPresetName
    soPresetSave
    soPreset
    soPresetRename
    soPresetDelete
    soPresetMenuApply
    soPresetMenuName
    soPresetMenuRename
    soPresetMenuDelete
    soPaper
    soTheme
    soCustom
    soGrey
    soRedWhiteBlue
    soViridis
    soRedBlack
    soColourHex
    soComponentHex
    soComponentReset
    soColourSwatch
    soOverlap
    soOverlapLess
    soOverlapMore
    soTraceScale
    soTimeScale
    soInch
    soCm
    soSpeed
    soDiagonal
    soUseDiagonal
    soRulerLength
    soRulerUnit
    soRulerPx
    soUseBar
    soForgetCalibration
    soGainChoose
    soClip
    soAgcWindow
    soFixed
    soFromRecord
    soNormTrace
    soNormPanel
    soNormAround
    soNormBefore
    soNormAfter
    soNormRms
    soNormPeak
    soNormPercentile
    soDbPerS
    soDbPerSValue
    soPower
    soPowerValue
    soUntil
    soGain
    soGainNone
    soGainFixed
    soGainNormalized
    soGainExp
    soGainFloat
    soGainAgc
    soGainLess
    soGainDb
    soGainMore
    soDc
    soBand
    soF1
    soF2
    soF3
    soNotchOn
    soNotchHz
    soNotchWidth
    soHarmonics
    soNotchRemove
    soNotchAdd
    soNoFilters
    soFilters
    soF4
    soAuxFilter
    soNotchPreset
    soLowEnd
    soLowEndHz
    soLowEndLimit
    soRaw
    soShowPicks
    soShowModel
    soShowWeak
    soResetBreakColours
    soTwoLayers
    soUseFit
    soBreakGear
    soKeyModel
    soKeyPicks
    soModelSource
    soV1
    soIntercept
    soV2
    soCrossover
    soPickBasis
    soPickColour
    soModelColour
    soBreakSize
    soPickSmoothed
    soPickRecorded
    soOwnClear
    soOwnAfter
    soOwnInstead
    soOwnCancel
    soOwnApply
    soShiftMs
    soShiftLater
    soShiftZero
    soShiftCancel
    soShiftClear
    soShiftApply

  GatherPlace* = object ## The record on screen and the number in its file.
    current*: int       ## The zero-based record index, or zero with no record.
    count*: int         ## The number of records in its file, or zero with no file.

  SeismicInputs* = object ## The Seismic window's live inputs, when a frontend has drawn it.
    goToOpen*: bool                                ## The Go to record popup is open.
    position*, ffid*: string                       ## The Go to record fields, including empty text.
    traceScale*, timeScale*: string                ## The scale boxes as shown, including edits.
    monitor*: string                               ## The monitor of the last draw.
    canUseDiagonal*: bool                          ## The monitor reported its dimensions in pixels.
    diagonal*, rulerLength*, rulerPixels*: float64 ## The current calibration inputs.
    rulerUnit*: LengthUnit                         ## The unit of the ruler held to the screen.
    presetMenu*, presetMenuName*: string           ## The open preset menu's name and rename draft.
    presetName*, presetPicked*: string             ## The typed name and the last preset clicked.
    filterEdits*: string                           ## The drawn filter tooltip's edit summary.
    filterReach*: FilterReach                      ## Which traces the drawn filters reach.
    gearTab*: string                               ## The gear's current tab.
    plotColours*: Option[CustomColours]            ## The plot colours resolved by the frontend.
    plotHex*, componentHex*: string                ## The open colour pickers' editable text.
    ownFilter*: Option[OwnFilter]                  ## Current trace filter popover draft.
    timeShift*: Option[string]                     ## Text in the current time shift popover.
    sortDraft*: Option[seq[SortKey]]               ## Keys in the open custom sort popover.
    sortVendorFilter*: string                      ## The sort popover's vendor field filter.
    vendorFilter*: string                          ## The display-header submenu's filter.

  SortRowKind* = enum ## What a row of the sort menu is.
    srFileOrder,      ## Restores the trace order in the file.
    srPreset,         ## Applies a saved set of sort keys.
    srSeparator,      ## Separates the presets from Custom.
    srCustom          ## Opens the custom sort popover.

  SortRow* = object
    ## A row of the sort menu, as the window draws it.
    kind*: SortRowKind ## Identifies the action offered by the row, if any.
    label*: string     ## the row's words
    preset*: int = -1  ## index in the presets, for a preset row
    greyed*: bool      ## the row is shown but cannot be used
    inUse*: bool       ## the row's order is the one in force
    tip*: string       ## the row's tooltip, "" for none

  SortPick* = object     ## The effect of choosing a sort menu row.
    acts*: bool          ## Apply `order` to the plot.
    order*: seq[SortKey] ## The keys to apply. Empty restores file order when `acts` is true.
    opensCustom*: bool   ## Open the popover for editing custom sort keys.

const
  SeismicGainTypes* = [dgNone, dgFixed, dgNormalized, dgExponential, dgFloat, dgAgc]
    ## The manual gain choices in draw order.
  AuxMarkHint* = "Right-click an auxiliary trace and mark it for correlation."
    ## what to do when a file of auxiliary traces has none marked
  GainRows: array[DisplayGain, SeismicOption] = [dgAuto: soGainChoose, dgNone: soGainNone,
    dgFixed: soGainFixed, dgNormalized: soGainNormalized, dgExponential: soGainExp,
    dgFloat: soGainFloat, dgAgc: soGainAgc]
  NoSettingsCommand = "No command sets it: agents are never offered `settings`, so this " &
    "setting is changed in the window only."
  rawKeyTip = "P toggles raw and processed while the plot has the focus"
  noGainTip = "No gain: the samples as stored. Choose Fixed to scale them."
  dbKeysTip = "] or keypad * for more, [ or keypad / for less; with Shift, " &
    "12 dB a step"

  Words: array[SeismicOption, OptionDoc] = block:
    template row(key, name, tip, route, refusal, units: string): OptionDoc =
      OptionDoc(id: "seismic." & key, label: name, explain: tip, change: route,
        refused: refusal, unit: units)
    [
      soPlace: row("record.place", "Place in the file",
        "",
        "command \"go to gather\": gather (zero-based)", "", ""),
      soFfid: row("record.ffid", "or FFID",
        "",
        "command \"go to gather\": gather (look up the FFID in records)", "", ""),
      soGo: row("record.go", "Go",
        "",
        "command \"go to gather\": gather", "", ""),
      soCancel: row("record.cancel", "Cancel",
        "",
        "", "This control acts only in the window.", ""),
      soPrev: row("record.previous", "Previous record",
        "Previous record (Page Up; Home: the first)",
        "command \"go to gather\": gather", "", ""),
      soNext: row("record.next", "Next record",
        "Next record (Page Down; End: the last)",
        "command \"go to gather\": gather", "", ""),
      soZoomOut: row("view.zoom-out", "Zoom out",
        "Zoom out (-, or the wheel)",
        "command \"view\": view.traces, view.timeMs", "", ""),
      soFit: row("view.fit", "Fit all",
        "Fit all: every trace and the whole record (Ctrl+0)",
        "command \"view\": view.traces, view.timeMs", "", ""),
      soRecord: row("record", "Record",
        "",
        "command \"go to gather\": gather", "", ""),
      soZoomIn: row("view.zoom-in", "Zoom in",
        "",
        "command \"view\": view.traces, view.timeMs", "", ""),
      soBack: row("view.back", "Back",
        "Back to the view before (Backspace)",
        "command \"back\"", "", ""),
      soDensity: row("display.density", "Greyscale density",
        "Greyscale density",
        "command \"display\": display.mode", "", ""),
      soWiggle: row("display.wiggle", "Wiggle",
        "Wiggle",
        "command \"display\": display.mode", "", ""),
      soWiggleDensity: row("display.wiggle-density", "Wiggle over density",
        "Wiggle over density",
        "command \"display\": display.mode", "", ""),
      soPositive: row("display.positive", "Positive fill",
        "Positive fill",
        "command \"display\": display.fills", "", ""),
      soNegative: row("display.negative", "Negative fill",
        "Negative fill",
        "command \"display\": display.fills", "", ""),
      soBreak: row("breaks", "First-break overlay",
        "First-break overlay",
        "command \"display\": display.firstBreaks", "", ""),
      soTemplate: row("template", "Only traces in the template",
        "",
        "command \"trace filter\": filter.templateOnly", "", ""),
      soSort: row("sort", "Sort",
        "",
        "command \"sort\": order[].field, order[].descending", "", ""),
      soSortChoice: row("sort.choice", "", "",
        "command \"sort\": order[].field, order[].descending", "", ""),
      soSortKey: row("sort.key", "", "",
        "command \"sort\": order[].field", "", ""),
      soSortDirection: row("sort.direction", "",
        "Smallest first, or largest first; unknown values come last either way",
        "command \"sort\": order[].descending", "", ""),
      soSortUp: row("sort.up", "Up", "",
        "command \"sort\": order (in the wanted key sequence)", "", ""),
      soSortDown: row("sort.down", "Down", "",
        "command \"sort\": order (in the wanted key sequence)", "", ""),
      soSortRemove: row("sort.remove", "Remove", "Remove this key",
        "command \"sort\": order (without this key)", "", ""),
      soSortAdd: row("sort.add", "Add a key", "",
        "command \"sort\": order[].field", "", ""),
      soSortApply: row("sort.apply", "Sort",
        "Sort the traces by these keys, the first first; traces equal in every key keep " &
          "the file's order",
        "command \"sort\": order[].field, order[].descending", "", ""),
      soSortFile: row("sort.file", "File order", "The traces as they are in the file",
        "command \"sort\": order (empty)", "", ""),
      soSortCancel: row("sort.cancel", "Cancel", "", "",
        "Only dismisses the sort popover", ""),
      soSortVendor: row("sort.vendor", "Vendor fields",
        "Fields of the vendor header maps that the shown file has: the traces can be sorted " &
          "by a number one; traces without a value come last",
        "command \"sort\": order[].field", "", ""),
      soSortVendorFilter: row("sort.vendor.filter", "Filter fields", "", "",
        "Only narrows the vendor fields menu", ""),
      soSeismic: row("traces.seismic", "Seismic",
        "",
        "command \"trace filter\": filter.seismic", "", ""),
      soAux: row("traces.aux", "Aux",
        "",
        "command \"trace filter\": filter.auxiliary", "", ""),
      soCorrelate: row("correlate", "Correlate",
        "",
        "command \"correlate\": correlate", "", ""),
      soGear: row("gear", "Settings",
        "",
        "", "This control acts only in the window.", ""),
      soLookTab: row("gear.look", "Look", "", "", "Only switches the gear's tab", ""),
      soTracesTab: row("gear.traces", "Traces", "", "", "Only switches the gear's tab", ""),
      soScalesTab: row("gear.scales", "Scales", "", "", "Only switches the gear's tab", ""),
      soCursorLine: row("look.cursor-line", "Cursor time line",
        "",
        "", NoSettingsCommand, ""),
      soAcross: row("look.time-across", "Time across",
        "",
        "command \"display\": display.orientation", "", ""),
      soHideKilled: row("traces.hide-killed", "Hide killed traces",
        "On: killed traces are left out of the plot, the traces beside them close up. " &
      "Off: they are drawn blank. Either way they are left out of the levels and spectra.",
        "", NoSettingsCommand, ""),
      soAutoFields: row("header.automatic", "Automatic fields",
        "",
        "command \"display header\": header.auto", "", ""),
      soVendor: row("header.vendor", "Vendor fields",
        "Fields of the vendor header maps that the shown file has: tick one to show it as a " &
      "line of the display header, over the traces",
        "command \"display header\": header.fields", "", ""),
      soField: row("header.field", "",
        "",
        "command \"display header\": header.fields", "", ""),
      soVendorFilter: row("header.vendor.filter", "Filter fields",
        "Show only the fields whose name holds this text",
        "", "This control acts only in the window.", ""),
      soVendorField: row("header.vendor.field", "", "",
        "command \"display header\": header.fields", "", ""),
      soPresetName: row("preset.name", "a name",
        "The name to save the display shown under, or to give the preset clicked last",
        "", "This control acts only in the window.", ""),
      soPresetSave: row("preset.save", "Save",
        "Keep the display shown under the name in the box (a preset so named is replaced)",
        "command \"display preset\": presetAction: save, presetName", "", ""),
      soPreset: row("preset", "",
        "",
        "command \"display preset\": presetAction: apply, presetName", "", ""),
      soPresetRename: row("preset.rename", "Rename",
        "",
        "command \"display preset\": presetAction: rename, presetName, presetNewName", "", ""),
      soPresetDelete: row("preset.delete", "Delete",
        "",
        "command \"display preset\": presetAction: delete, presetName", "", ""),
      soPresetMenuApply: row("preset.menu.apply", "Apply", "",
        "command \"display preset\": presetAction: apply, presetName", "", ""),
      soPresetMenuName: row("preset.menu.name", "Rename to", "",
        "command \"display preset\": presetAction: rename, presetName, presetNewName", "", ""),
      soPresetMenuRename: row("preset.menu.rename", "Rename", "",
        "command \"display preset\": presetAction: rename, presetName, presetNewName", "", ""),
      soPresetMenuDelete: row("preset.menu.delete", "Delete", "",
        "command \"display preset\": presetAction: delete, presetName", "", ""),
      soPaper: row("colours.paper", "Paper",
        "White paper, black wiggles and fill, red negative fill, whatever the theme",
        "command \"display\": display.colours", "", ""),
      soTheme: row("colours.theme", "Follow the theme",
        "The theme's plot colours",
        "command \"display\": display.colours", "", ""),
      soCustom: row("colours.custom", "My own",
        "The colours you chose below",
        "command \"display\": display.colours", "", ""),
      soGrey: row("map.grey", "Grey",
        "Grey: positive amplitudes black, negative white, zero mid grey",
        "command \"display\": display.colourMap", "", ""),
      soRedWhiteBlue: row("map.red-white-blue", "Red-white-blue",
        "Red-white-blue: negative red, zero white, positive blue",
        "command \"display\": display.colourMap", "", ""),
      soViridis: row("map.viridis", "Viridis",
        "Viridis: dark purple (negative) to yellow (positive), readable in grey and by most " &
      "colour-blind viewers",
        "command \"display\": display.colourMap", "", ""),
      soRedBlack: row("map.red-black", "Red-black",
        "Red-black: negative red, zero white, positive black",
        "command \"display\": display.colourMap", "", ""),
      soColourHex: row("colours.hex", "Colour as #rrggbb",
        "The colour as #rrggbb: type one and press Enter",
        "command \"display\": display.colours, display.custom", "", ""),
      soComponentHex: row("component-colours.hex", "Colour as #rrggbb",
        "The colour as #rrggbb: type one and press Enter",
        "command \"component colours\": componentColours.hydrophone, componentColours.vertical, " &
          "componentColours.inline, componentColours.crossline", "", ""),
      soComponentReset: row("component-colours.reset", "Reset",
        "The component colours back to hydrophone blue, vertical green, inline yellow, " &
      "crossline teal",
        "command \"component colours\": componentColours.hydrophone, " &
          "componentColours.vertical, componentColours.inline, componentColours.crossline",
            "", ""),
      soColourSwatch: row("colours.swatch", "",
        "",
        "command \"display\": display.colours, display.custom", "", ""),
      soOverlap: row("traces.overlap", "Trace overlap",
        "Trace overlap: how far the strongest amplitudes swing a wiggle, in trace spacings (1 " &
      "reaches the next trace; anything stronger is clipped there)",
        "command \"display\": display.overlap", "", ""),
      soOverlapLess: row("traces.overlap.less", "-",
        "",
        "command \"display\": display.overlap", "", ""),
      soOverlapMore: row("traces.overlap.more", "+",
        "",
        "command \"display\": display.overlap", "", ""),
      soTraceScale: row("scale.traces", "Trace scale",
        "",
        "command \"view\": view.traces, view.timeMs", "", ""),
      soTimeScale: row("scale.time", "Time scale",
        "",
        "command \"view\": view.traces, view.timeMs", "", ""),
      soInch: row("scale.inch", "inch",
        "",
        "", NoSettingsCommand, ""),
      soCm: row("scale.cm", "centimetre",
        "",
        "", NoSettingsCommand, ""),
      soSpeed: row("scale.speed", "Time as speed",
        "Show time as a speed instead of milliseconds per inch or centimetre",
        "", NoSettingsCommand, ""),
      soDiagonal: row("screen.diagonal", "inch diagonal",
        "The monitor's diagonal, in inches, as its specification gives it",
        "", NoSettingsCommand, ""),
      soUseDiagonal: row("screen.use-diagonal", "Use the diagonal",
        "The picture's size corner to corner, as the monitor's specification gives it",
        "", NoSettingsCommand, ""),
      soRulerLength: row("screen.ruler-length", "Ruler length",
        "How long the ruler you hold to the screen is",
        "", NoSettingsCommand, ""),
      soRulerUnit: row("screen.ruler-unit", "",
        "The ruler's unit",
        "", NoSettingsCommand, ""),
      soRulerPx: row("screen.ruler-pixels", "pixels",
        "Type the bar's length in pixels (50 to 2400) until it matches the ruler you hold to " &
      "the screen",
        "", NoSettingsCommand, ""),
      soUseBar: row("screen.use-bar", "Use the bar",
        "Use the bar's length as this monitor's calibration",
        "", NoSettingsCommand, ""),
      soForgetCalibration: row("screen.forget", "Forget the calibration",
        "Forget this monitor's calibration and use the assumed size",
        "", NoSettingsCommand, ""),
      soGainChoose: row("gain.auto", "Let viewSEG choose",
        "AGC on shot, receiver and CMP records, none on stacked data. Untick to pick the " &
      "type yourself.",
        "command \"display\": display.gain", "", ""),
      soClip: row("gain.clip", "Full scale at the",
        "The percentile of |x| drawn at full scale at 0 dB (the colour map's ends: black and " &
      "white in grey, blue and red in red-white-blue; a wiggle's full swing): 98 clips harder " &
      "than 99, 100 is the " &
      "peak (" &
      significant(MinClipPercentile) &
      " to 100). A new value reads nothing from " &
      "the file.",
        "command \"display\": display.clipPercentile", "", "%"),
      soAgcWindow: row("gain.agc-window", "Window",
        "AGC scales each sample by the strength of the trace in this many " &
          "milliseconds around it. A short window follows loud and quiet stretches " &
          "closely; a long one evens the picture over a longer stretch.",
        "command \"display\": display.agcWindowMs", "", "ms"),
      soFixed: row("gain.fixed-level", "Full scale at |x| =",
        "The amplitude drawn at full scale, kept for every record and file. A smaller " &
          "value makes the picture louder; a larger one makes it quieter.",
        "command \"display\": display.fixedClip", "", ""),
      soFromRecord: row("gain.from-record", "From this record",
        "Sets that full-scale amplitude from the record shown, so later records keep " &
          "the same scale.",
        "", "The command takes an explicit level. Read the record level before setting it.", ""),
      soNormTrace: row("gain.norm-trace", "Each trace",
        "Each trace scaled to the same level, so a quiet trace is drawn as strongly " &
          "as a loud one.",
        "command \"display\": display.normScope, display.normAround", "", ""),
      soNormPanel: row("gain.norm-panel", "The whole record",
        "The whole record scaled by one level, so a quiet trace stays quieter than " &
          "its neighbours.",
        "command \"display\": display.normScope, display.normAround", "", ""),
      soNormAround: row("gain.norm-around", "Each trace, around the first break",
        "Each trace scaled by the level in a window around its expected first break, " &
          "so a weak arrival stays visible when stronger energy follows.",
        "command \"display\": display.normScope, display.normAround", "", ""),
      soNormBefore: row("gain.norm-before", "Window from",
        "How many milliseconds before the expected first break the level is taken " &
          "from. A larger value includes more of the quiet trace before the arrival.",
        "command \"display\": display.normBeforeMs", "", "ms"),
      soNormAfter: row("gain.norm-after", "ms before to",
        "How many milliseconds after the expected first break the level is taken " &
          "from. A larger value includes more of the energy after the arrival.",
        "command \"display\": display.normAfterMs", "", "ms"),
      soNormRms: row("gain.norm-rms", "RMS",
        "The trace's RMS is drawn at full scale, so a trace with more energy overall " &
          "is drawn quieter.",
        "command \"display\": display.normStat", "", ""),
      soNormPeak: row("gain.norm-peak", "peak",
        "The trace's largest |x| is drawn at full scale, so that peak reaches full " &
          "black and the rest of the trace is quieter.",
        "command \"display\": display.normStat", "", ""),
      soNormPercentile: row("gain.norm-percentile", "",
        "That percentile of |x| is drawn at full scale. A lower percentile clips more " &
          "of the trace to full scale; 100 is the peak.",
        "command \"display\": display.normStat", "", ""),
      soDbPerS: row("gain.db-per-second", "dB per second",
        "Gain rises by this many dB each second of record time, on the seismic traces " &
          "only. A larger rate makes the later times louder sooner.",
        "command \"display\": display.timeGain", "", ""),
      soDbPerSValue: row("gain.db-per-second.value", "",
        "How many dB are added each second, from -60 to 60. A larger value makes " &
          "later times louder; a negative one makes them quieter.",
        "command \"display\": display.timeGain, display.dbPerS", "", "dB/s"),
      soPower: row("gain.power", "Power of time, t^",
        "Gain rises as a power of time, on the seismic traces only. A larger power " &
          "makes the late times louder more sharply.",
        "command \"display\": display.timeGain", "", ""),
      soPowerValue: row("gain.power.value", "",
        "The power of time the gain follows, from -5 to 5. A larger value makes the " &
          "rise sharper; zero holds the gain flat.",
        "command \"display\": display.timeGain, display.power", "", ""),
      soUntil: row("gain.until", "Until",
        "The gain rises until this time and holds its value after it, so late times " &
      "(the basement) are not blown out",
        "command \"display\": display.untilMs", "", "ms"),
      soGain: row("gain", "Gain",
        "How amplitudes are scaled for the picture. The type and its settings are in " &
          "this list.",
        "command \"display\": display.gain", "", ""),
      soGainNone: row("gain.type.none", "None",
        "The samples as recorded, one scale for the record.",
        "command \"display\": display.gain", "", ""),
      soGainFixed: row("gain.type.fixed", "Fixed",
        "One scale for every record and file, so they compare.",
        "command \"display\": display.gain", "", ""),
      soGainNormalized: row("gain.type.normalized", "Normalized",
        "Every trace, or the record, brought to the same level.",
        "command \"display\": display.gain", "", ""),
      soGainExp: row("gain.type.exponential", "Exponential",
        "More gain later in the record, on the seismic traces only. An auxiliary " &
          "trace is left as recorded.",
        "command \"display\": display.gain", "", ""),
      soGainFloat: row("gain.type.float", "Float",
        "The scale follows the data in view, so the contrast stays as you pan and zoom.",
        "command \"display\": display.gain", "", ""),
      soGainAgc: row("gain.type.agc", "AGC",
        "Each sample scaled by the strength of the trace around it, over the window " &
          "below, so a quiet stretch shows beside a loud arrival.",
        "command \"display\": display.gain", "", ""),
      soGainLess: row("gain.less", "-",
        "Less gain, " & significant(GainStepDb, 2) & " dB; held, it repeats (" & dbKeysTip & ")",
        "command \"display\": display.gainDb", "", "dB"),
      soGainDb: row("gain.db", "Gain amount",
        "Gain amount in dB, -" &
      significant(MaxGainDb) &
      " to +" &
      significant(MaxGainDb) &
      ", on top of any gain type: it rescales the display at once (" &
      dbKeysTip &
      ")",
        "command \"display\": display.gainDb", "", "dB"),
      soGainMore: row("gain.more", "+",
        "More gain, " & significant(GainStepDb, 2) & " dB; held, it repeats (" & dbKeysTip & ")",
        "command \"display\": display.gainDb", "", "dB"),
      soDc: row("filter.dc", "DC removal",
        "Taken off each trace before the filter: its mean, or its mean and linear trend",
        "command \"processing\": processing.dc", "", ""),
      soBand: row("filter.band", "Pass band",
        "Which frequencies stay in the picture: none, low-cut, high-cut or band-pass, " &
          "each by its corners in Hz.",
        "command \"processing\": processing.band", "", ""),
      soF1: row("filter.f1", "Low-cut start",
        "f1: the gain is 0 below this frequency (type it in Hz)",
        "command \"processing\": processing.f1", "", "Hz"),
      soF2: row("filter.f2", "Low-cut end",
        "f2: the gain is 1 above this frequency, rising from f1 as a cos² ramp",
        "command \"processing\": processing.f2", "", "Hz"),
      soF3: row("filter.f3", "High-cut start",
        "f3: the gain is 1 below this frequency (type it in Hz)",
        "command \"processing\": processing.f3", "", "Hz"),
      soNotchOn: row("filter.notch.on", "On",
        "This notch on or off",
        "command \"processing\": processing.notches", "", ""),
      soNotchHz: row("filter.notch.hz", "Notch frequency",
        "The notch's frequency: the gain is 0 there",
        "command \"processing\": processing.notches", "", "Hz"),
      soNotchWidth: row("filter.notch.width", "Notch width",
        "The notch's width: the gain is 1 again half of it away",
        "command \"processing\": processing.notches", "", "Hz"),
      soHarmonics: row("filter.notch.harmonics", "Harmonics",
        "Notched at this many multiples of the frequency (x1: the frequency alone; " &
      "x3 at 60 Hz: 60, 120 and 180 Hz), below Nyquist",
        "command \"processing\": processing.notches", "", ""),
      soNotchRemove: row("filter.notch.remove", "Remove",
        "Takes this notch off, so that frequency is drawn again.",
        "command \"processing\": processing.notches", "", ""),
      soNotchAdd: row("filter.notch.add", "+ Notch",
        "Adds a notch at a frequency you set, in Hz, taking that frequency and its " &
          "harmonics out of the picture.",
        "command \"processing\": processing.notches", "", ""),
      soNoFilters: row("filter.reset", "No filters",
        "Takes every filter away, and Restore low frequencies (the corners and notches start " &
          "from their defaults again)",
        "command \"processing\": processing.dc, processing.band, processing.notches, " &
          "processing.raw, processing.geophone",
            "", ""),
      soFilters: row("filter", "Filters",
        "What the traces go through before the gain. The plot follows as you set them.",
        "command \"processing\": processing.band", "", ""),
      soF4: row("filter.f4", "High-cut end",
        "Frequencies above this are taken out of the picture, in Hz. A lower end " &
          "leaves less of the high frequencies; a higher one leaves more, up to the " &
          "highest frequency the record holds.",
        "command \"processing\": processing.f4", "", "Hz"),
      soAuxFilter: row("filter.aux", "Filter the Aux traces too",
        "On, the auxiliary traces go through the same filters; off, they are shown " &
          "as recorded.",
        "command \"processing\": processing.aux", "", ""),
      soNotchPreset: row("filter.notch.preset", "",
        "Adds a notch at a power-line frequency and its next two harmonics, in Hz, " &
          "so that hum is taken out of the picture.",
        "command \"processing\": processing.notches", "", "Hz"),
      soLowEnd: row("filter.geophone", "Restore low frequencies",
        "Undoes what the geophone lost below its natural frequency: each frequency is raised " &
          "by what was lost there and its phase is put back, so peaks move by a few ms. Below " &
          "the lowest frequency the trace is cut. Noise is raised as much as signal: what was " &
          "under the recorder's noise stays under it.",
        "command \"processing\": processing.geophone.on", "", ""),
      soLowEndHz: row("filter.geophone.lowest", "from",
        "The lowest frequency restored, the start of the sweep: 0 takes the lower frequency of " &
          "a generated reference",
        "command \"processing\": processing.geophone.lowestHz", "", "Hz"),
      soLowEndLimit: row("filter.geophone.limit", "at most",
        "No frequency is raised by more than this. Lower it when slow swings show above the " &
          "first breaks",
        "command \"processing\": processing.geophone.limitDb", "", "dB"),
      soRaw: row("filter.raw", "Raw",
        "The traces without the filters, under the same gain, so you can compare.",
        "command \"processing\": processing.raw", "", ""),
      soShowPicks: row("breaks.picks", "Show picks",
        "",
        "command \"display\": display.breakShowPicks", "", ""),
      soShowModel: row("breaks.model-bars", "Show model",
        "",
        "command \"display\": display.breakShowModel", "", ""),
      soShowWeak: row("breaks.weak", "Show weak picks",
        "Draw the picks that are not compared with the model (low in confidence, or no break " &
      "found) faint",
        "command \"display\": display.breakShowWeak", "", ""),
      soResetBreakColours: row("breaks.colours.reset", "Reset colours",
        "",
        "command \"display\": display.breakPickColour, display.breakModelColour", "", ""),
      soTwoLayers: row("breaks.model.two-layers", "Two layers",
        "",
        "command \"display\": display.breakModel.v2, display.breakModel.crossover", "", ""),
      soUseFit: row("breaks.model.use-fit", "Use this record's fit",
        "Copies this record's fitted velocity, intercept and crossover and holds them for every " &
      "record: a pick off the model then points to a wrong source or station.",
        "command \"display\": display.breakModel", "", ""),
      soBreakGear: row("breaks.settings", "Overlay settings",
        "Overlay settings: the model, picking, colours and size",
        "", "This control acts only in the window.", ""),
      soKeyModel: row("breaks.key.model", "model",
        "",
        "command \"display\": display.breakShowModel", "", ""),
      soKeyPicks: row("breaks.key.pick", "pick",
        "",
        "command \"display\": display.breakShowPicks", "", ""),
      soModelSource: row("breaks.model.source", "",
        "",
        "command \"display\": display.breakModel.source", "", ""),
      soV1: row("breaks.model.v1", "velocity",
        "",
        "command \"display\": display.breakModel.v1", "", ""),
      soIntercept: row("breaks.model.intercept", "intercept, ms",
        "",
        "command \"display\": display.breakModel.interceptMs", "", "ms"),
      soV2: row("breaks.model.v2", "second velocity",
        "",
        "command \"display\": display.breakModel.v2", "", ""),
      soCrossover: row("breaks.model.crossover", "beyond this offset",
        "",
        "command \"display\": display.breakModel.crossover", "", ""),
      soPickBasis: row("breaks.pick-on", "",
        "",
        "command \"display\": display.breakPickOn", "", ""),
      soPickColour: row("breaks.colours.pick", "pick bar",
        "",
        "command \"display\": display.breakPickColour", "", ""),
      soModelColour: row("breaks.colours.model", "model bar",
        "",
        "command \"display\": display.breakModelColour", "", ""),
      soBreakSize: row("breaks.size", "",
        "",
        "command \"display\": display.breakSize", "", ""),
      soPickSmoothed: row("breaks.pick-on.smoothed", "Smoothed",
        "",
        "command \"display\": display.breakPickOn", "", ""),
      soPickRecorded: row("breaks.pick-on.recorded", "As recorded",
        "",
        "command \"display\": display.breakPickOn", "", ""),
      soOwnClear: row("own-filter.clear", "Clear",
        "Clear the controls, and run after the plot's filters", "",
        "This control acts only in the window.", ""),
      soOwnAfter: row("own-filter.after", "After the plot's filters",
        "The trace's filter runs after the plot's filters, so both are in the picture.",
        "command \"own filter\": edited, on, processing, filterPlace: after",
        "", ""),
      soOwnInstead: row("own-filter.instead", "Instead of the plot's filters",
        "The trace's filter replaces the plot's filters, so only this one is in the picture.",
        "command \"own filter\": edited, on, processing, filterPlace: instead",
        "", ""),
      soOwnCancel: row("own-filter.cancel", "Cancel",
        "Close without changing the trace's filter", "",
        "This control acts only in the window.", ""),
      soOwnApply: row("own-filter.apply", "Apply",
        "Set this filter on the traces. With nothing set and \"After the plot's " &
          "filters\", it takes the trace's filter away",
              "command \"own filter\": edited, on, processing, filterPlace",
        "", ""),
      soShiftMs: row("time-shift.ms", "ms",
        "The shift in milliseconds, positive later. It is snapped to a whole sample.",
            "command \"time shift\": edited, on, ms",
        "", "ms"),
      soShiftLater: row("time-shift.later", "+500 ms",
        "Fill the field with +500 ms. Apply stores it.",
            "command \"time shift\": edited, on: true, ms: 500",
        "", ""),
      soShiftZero: row("time-shift.zero", "0",
        "Fill the field with 0. Apply takes the shift away.",
            "command \"time shift\": edited, on: false",
        "", ""),
      soShiftCancel: row("time-shift.cancel", "Cancel",
        "Close without changing the time shift", "",
        "This control acts only in the window.", ""),
      soShiftClear: row("time-shift.clear", "Clear",
        "Take the time shift away", "command \"time shift\": edited, on: false",
        "", ""),
      soShiftApply: row("time-shift.apply", "Apply",
        "Shift the traces by this many milliseconds, snapped to a whole sample",
            "command \"time shift\": edited, on: true, ms",
        "", ""),
    ]

template seismicWords*(option: SeismicOption): untyped =
  ## Borrows a control's wording and command route from the static table.
  Words[option]

func velocityLabel*(o: SeismicOption; unit: string): string =
  ## The label of a first-break model velocity box (`soV1` or `soV2`), with the unit it is in.
  seismicWords(o).label & ", " & unit

func recordOf*(st: AppState; p: Panel): GatherPlace =
  ## The record (gather) `p` shows and how many its file has, or zeros for none.
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    let i = st.findSession(p.layers[0].source.file)
    if i >= 0:
      result = GatherPlace(current: max(p.layers[0].source.gather, 0),
        count: st.sessions[i].gathers.len)

func seismicHasAux*(st: AppState; p: Panel): bool =
  ## Whether the record `p` shows holds auxiliary traces (the record list's
  ## count, from the index).
  if p.layers.len > 0 and p.layers[0].source.kind == lsRecord:
    let i = st.findSession(p.layers[0].source.file)
    let g = p.layers[0].source.gather
    result = i >= 0 and g in 0 ..< st.sessions[i].records.len and
      st.sessions[i].records[g].aux > 0

func breakTip*(on: bool; b: FirstBreaks): string =
  ## The overlay button's tooltip after its name: what the two bars are,
  ## whether it is on, and what it lacks.
  result = (if on: " (on)" else: " (off)") &
    "\nA bar across each trace at the time a refraction model fitted to the picks" &
    "\nexpects its first break (the cool colour), and another where the first" &
    "\nbreak was picked (the warm one; a pick low in confidence is shown only with" &
    "\nShow weak picks, in the overlay's settings)." &
    "\nA line joins them where the fit finds the pick off the model: further from" &
    "\nits neighbours' residuals than its threshold (12 ms or more)." &
    "\nThe model needs source-receiver offsets: a survey, or coordinates in the file." &
    "\nA record with several components is fitted from one kind of sensor."
  if on and b.statusWords.len > 0: result.add "\n" & b.statusWords

const
  CorrelateWords* = "Correlate with the selected reference"
    ## the correlation button's tooltip, before its state and hint
  NeedsRelationFile* = "Needs a relation file in the project: it says which traces each " &
    "shot's template holds."
    ## why the template button cannot be used
  NoVelocityWarning* = "Give a velocity: until then the model fitted to the record is shown."
    ## the warning, and the two-layer row's reason, when a given model has no velocity yet

func templateTip*(v: TemplateView; on: bool): string =
  ## The tooltip of the "Only traces in the template" button.
  if not v.available:
    return NeedsRelationFile
  let count = if v.known: " (" & $v.shown & " of " & $v.total & ")" else: ""
  result = "Show only the traces in this shot's template" & count
  if on and v.waiting: result.add "\nChecking the record against the template."
  elif on and not v.known:
    result.add "\nThis record has no template: every trace is shown."

func cutWords(b: FirstBreaks): string =
  ## "high cut 60 Hz": the cut the smoothed picking uses on `b`'s record (its sample interval),
  ## or says there is none at that interval.
  let cut = if b.dtMs > 0 and b.dtMs < Inf: pickCutHz(b.dtMs) else: PickHighCutHz
  if cut > 0: "high cut " & $int(round(cut)) & " Hz"
  else: "no high cut at this sample interval"

func gainChoiceTip*(g: DisplayGain; d: DisplaySettings): string =
  ## What the drop-down says after the type's name.
  case g
  of dgNone: "the samples as recorded, one scale for the record"
  of dgFixed: "one scale for every record and file, so they compare"
  of dgNormalized: "every trace, or the record, to the same level"
  of dgExponential: "more gain later in the record (seismic traces only)"
  of dgFloat: "the scale follows the data in view"
  of dgAgc: "automatic gain control, " & $int(round(d.agcWindowMs)) & " ms window"
  of dgAuto: ""

func seismicColourName*(i: int; m: Turn): string =
  ## The name of the plot's colour `i` (as `colourKeys` lists them), the
  ## fills' sides as the plot is turned (`m`).
  let (axis, sign) = m.swingOnScreen
  let (positive, negative) = if axis == saX: (if sign > 0: ("right of", "left of")
                                              else: ("left of", "right of"))
                             elif sign < 0: ("above", "below")
                             else: ("below", "above")
  case i
  of 0: "Background"
  of 1: "Wiggle line"
  of 2: "Positive fill (the lobes " & positive & " a trace)"
  of 3: "Negative fill (the lobes " & negative & " it)"
  of 4: "The trace under the pointer"
  else: "Selected traces"

const OverlapSteps = [0.1, 0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0,
  10.0] ## the values the overlap's - and + step through

func overlapStep*(now: float64; up: bool): float64 =
  ## The next of `OverlapSteps` above (`up`) or below `now`; `now` at the end.
  result = now
  if up:
    for v in OverlapSteps:
      if v > now + 1e-9: return v
  else:
    for i in countdown(OverlapSteps.high, 0):
      if OverlapSteps[i] < now - 1e-9: return OverlapSteps[i]

func filterLabel*(pr: Processing; lowEnd = ""): string =
  ## What the filters' tooltip and drop-down say: "Filters: 4-8-60-80 Hz",
  ## "Filters: none", and "(raw)" while they are not applied. `lowEnd` is how the low end
  ## is restored (`lowEndLabel`); "" says only that it is asked for.
  if not pr.changesPlot: return "Filters: none"
  result = "Filters: "
  if pr.geophone.on:
    result.add (if lowEnd.len > 0: lowEnd else: "restore low frequencies") &
      (if pr.hasFilters: ", " else: "")
  if pr.hasFilters: result.add describe(pr)
  if pr.raw: result.add " (raw)"

func reachText*(reach: FilterReach): string =
  ## What the filters' tooltip and drop-down say of the traces they do not
  ## reach; "" when they reach every one shown.
  case reach
  of frNoTrace: "They reach none of the traces shown: every one is auxiliary, and " &
    "\"Filter the Aux traces too\" is off."
  of frSeismic: "The auxiliary traces shown are not filtered: \"Filter the Aux traces " &
    "too\" is off."
  of frNone, frAll: ""

func filterRawTip*(pr: Processing): string =
  ## The Raw toggle tooltip.
  if not pr.changesPlot: "Raw: no filter is set, so the traces are shown as recorded"
  elif pr.raw: "Raw (on): the traces without the filters, under the same gain; " &
        "click to see them filtered (" & rawKeyTip & ")"
  else: "Raw (off): click to see the traces without the filters, under the same " &
        "gain (" & rawKeyTip & ")"

template gainChoiceWords*(gain: DisplayGain): untyped =
  ## The manual gain choice's row.
  Words[GainRows[gain]]

template colourSchemeWords*(scheme: PlotColours): untyped =
  ## The colour scheme's row. The Aux-only scheme has no choice of its own.
  Words[[soPaper, soTheme, soCustom, soPaper][scheme.ord]]

template colourMapWords*(map: ColourMap): untyped =
  ## The density colour map's row.
  Words[[soGrey, soRedWhiteBlue, soViridis, soRedBlack][map.ord]]

func cursorLineTip*(on: bool; turn: Turn): string =
  ## The cursor time line tooltip for the plot's current orientation.
  let way = if turn.along[axTraces] == saX: "across" else: "down"
  seismicWords(soCursorLine).label & (if on: " (on): a line from the pointer " & way &
    " to the time axis, and its time"
    else: " (off): click for a line from the pointer " & way & " to the time axis")

func timeAcrossTip*(across: bool): string =
  ## The Time across tooltip.
  const stacked = if FirstTraceAtTop: "from the top down" else: "from the bottom up"
  seismicWords(soAcross).label & (if across: " (on): time runs from left to right, the traces " &
    "stacked " & stacked & "; click to draw time downwards again"
    else: " (off): click to draw time from left to right, the traces stacked " &
    stacked & ", a positive amplitude up")

func overlapTip*(mode: DisplayMode): string =
  ## The overlap box's tooltip, including its density-only restriction.
  seismicWords(soOverlap).explain & (if mode == dmDensity: " (with wiggles)" else: "")

func overlapStepTip*(overlap: float64; up: bool): string =
  ## The tooltip of the overlap step button.
  (if up: "More" else: "Less") & " overlap: " &
    significant(overlapStep(overlap, up)) & " trace spacings"

func breakBasisLabel*(basis: PickBasis; b: FirstBreaks): string =
  ## The picking choice's label with the record's smoothing frequency.
  if basis == pbSmoothed:
    seismicWords(soPickSmoothed).label & " (" & b.cutWords & ")"
  else:
    seismicWords(soPickRecorded).label

func breakBasisTip*(): string =
  ## The tooltip common to both guided picking choices.
  "Both choices pick with a " & $int(GuidedWindowMs) & " ms window in the second pass"

func breakKeyTip*(on, model: bool; what: string): string =
  ## The tooltip of a clickable swatch in the first-break key.
  "Click to " & (if on: "hide" else: "show") & (if model: " the model" else: " the picks") &
    (if what.len > 0: "\n" & what else: "")

func recordTip*(record, count: int): string =
  ## The record button tooltip. The record index starts at zero.
  "Record " & $(record + 1) & " of " & $count &
    " in the file: click to go to another (Ctrl+G)"

func zoomInTip*(turn: Turn): string =
  ## The zoom-in tooltip, with the shortcuts' axes in this orientation.
  "Zoom in (+, or the wheel; Ctrl: " & $turn.axisAlong(saY) & " only, Shift: " &
    $turn.axisAlong(saX) & " only)"

func traceToggleTip*(what: string; on, other: bool): string =
  ## The tooltip for showing either seismic traces or auxiliary traces.
  "Show the record's " & what & " traces" & (if on: " (on)" else: " (off)") &
    (if on and not other: ": the plot shows them alone, so this one stays on" else: "") &
    ". With both, the auxiliary traces stand in the file's order among the seismic ones."

func anyMarked*(file, project: openArray[AuxMarkEntry]): bool =
  ## Whether any position is correlated by the file's marks or, where the file has no entry,
  ## the project's.
  for e in file:
    if e.marked: return true
  for e in project:
    if e.marked and not file.anyIt(it.position == e.position): return true

func auxHint*(st: AppState; k: int): string =
  ## What to do when the shown file holds auxiliary traces only and none is marked for
  ## correlation; "" otherwise.
  let i = st.shownFile(k)
  if i >= 0 and st.sessions[i].noSeismic and
      not anyMarked(st.editsAt(st.sessions[i].diskPath).auxMarks, st.projectAuxMarks):
    AuxMarkHint
  else: ""

func correlateTip*(hasRef, on: bool; hint: string): string =
  ## The correlation button's tooltip, including why it cannot be used.
  if not hasRef: NoReferenceChosen
  elif on: CorrelateWords & " (on)"
  elif hint.len > 0: CorrelateWords & "\n" & hint
  else: CorrelateWords

func seismicGearTip*(allTabs: bool): string =
  ## The options gear's tooltip on a panel with or without the Scales tab.
  if allTabs:
    "Display presets, colours, component colours, density's colour map, the cursor " &
      "time line, time across, killed traces, trace overlap, display header, the scale " &
      "boxes, scale units and screen calibration"
  else:
    "Colours, the cursor time line, time across, killed traces, trace overlap and " &
      "the display header"

func seismicNyquist*(dt: float64): float64 =
  ## The corner controls' highest frequency in Hz.
  if dt > 0 and dt < Inf: 500 / dt else: MaxFilterHz

func filterF4Tip*(nyq: float64): string =
  ## The high-cut end tooltip, including the record's Nyquist.
  "f4: the gain is 0 above this frequency, falling from f3 as a cos² ramp; " &
    "Nyquist is " & formatFloat(nyq, ffDecimal, 1) & " Hz"

func filterBandTip*(band: PassBand): string =
  ## What choosing this pass band does to the picture.
  case band
  of pbNone:
    "No pass band: the trace's frequencies are left as they are."
  of pbLowCut:
    "Takes the slow frequencies out of the picture, below the low-cut corners, in Hz. " &
      "A higher corner takes out more of them."
  of pbHighCut:
    "Takes the fast frequencies out of the picture, above the high-cut corners, in Hz. " &
      "A lower corner takes out more of them."
  of pbBandPass:
    "Keeps a band of frequencies and takes out what is slower and what is faster, in Hz. " &
      "A narrower band leaves less of the trace in the picture."

func notchPresetLabel*(hz: float64): string =
  ## The label for a quick power-line notch.
  "+ " & $int(hz) & " Hz"

func notchPresetTip*(hz: float64): string =
  ## The tooltip for a quick power-line notch.
  "A notch at " & $int(hz) & " Hz and its next two harmonics: power-line hum"

func filterAuxTip*(hasAux: bool): string =
  ## The auxiliary filter tooltip, including why it cannot be used.
  if hasAux: "Off: the auxiliary traces (time breaks, aux references) are shown as recorded"
  else: "This record has no auxiliary traces"

func filtersTip*(pr: Processing; ownLine: string; reach: FilterReach; lowEnd = "";
    lowEndWhy = ""): string =
  ## The filters button tooltip, including any trace edits and reach warning. `lowEnd` as
  ## `filterLabel`; `lowEndWhy` is why a low end asked for is not restored.
  let why = reachText(reach)
  filterLabel(pr, lowEnd) & (if ownLine.len > 0: "\n" & ownLine else: "") &
    (if why.len > 0: "\n" & why else: "") &
    (if pr.geophone.on and lowEndWhy.len > 0: "\nThe low end is not restored: " & lowEndWhy
      else: "") &
    "\nWhat the traces go through before the gain (DC removal, low-cut, " &
    "high-cut, band-pass, notches): click to set them. The plot follows as you do."

func gainTypeTip*(canChoose: bool): string =
  ## The gain drop-down's tooltip after its current name, if that name was truncated.
  if canChoose:
    "Gain: how amplitudes are scaled for display. Let viewSEG choose, or pick a type; " &
      "its settings are in this list."
  else:
    "Gain: how amplitudes are scaled for display, none, fixed or normalized; " &
      "the type's settings are in this list. The Aux window's gain is its own."

func gainAmountTip*(option: SeismicOption; none: bool): string =
  ## The gain amount or step button tooltip, including why gain is unavailable.
  if none: noGainTip else: seismicWords(option).explain

func fromRecordTip*(percentile: float64): string =
  ## The tooltip for setting the fixed gain level from the record.
  "Takes the " & significant(percentile, 3) & "th percentile of |x| of the record shown"

func normAroundTip*(d: DisplaySettings; around: AroundInfo): string =
  ## The normalized gain tooltip for the window around the expected first arrival.
  aroundWords(d, around) &
    "\nThe level is taken over that window, not the whole trace, so a weak first arrival " &
    "stays visible when stronger energy follows. It needs the record's first-break model, not " &
    "the picks or the overlay; choosing it makes the record's first breaks as the overlay " &
    "does, so Trace quality's noisy-trace test uses the panel's pick settings while it is on."

func sortInUse*(order: openArray[SortKey]; presets: openArray[SortPreset]): string =
  ## What the sort drop-down names: a preset's name, "file order", or "custom".
  if order.len == 0: return "file order"
  let i = presetOf(order, presets)
  if i >= 0: presets[i].name else: "custom"

func sortLabel*(order: openArray[SortKey]; presets: openArray[SortPreset]): string =
  ## The drop-down's label.
  "Sort: " & sortInUse(order, presets)

func sortTip*(order: openArray[SortKey]): string =
  ## The drop-down's tooltip: the keys in use.
  "Now: " & describe(order) & "."

func presetUsable*(keys: openArray[SortKey]; known: set[HeaderField]; inUse: bool): bool =
  ## A preset the traces have none of the keys of does nothing, unless it
  ## is the order in use (it stays selectable, so the order can be seen).
  if inUse: return true
  for k in keys:
    if k.field in known: return true
  false

func presetTip*(keys: openArray[SortKey]; usable: bool): string =
  ## The sentence the preset's button had, without the click that put the
  ## file's order back (that row is "File order" now).
  "Sort the traces by " & describe(keys) &
    (if usable: "." else: " (these traces have none of them).")

func sortRows*(order: openArray[SortKey]; presets: openArray[SortPreset];
    known: set[HeaderField]): seq[SortRow] =
  ## The drop-down's rows: the file's order, each preset, a separator, then
  ## Custom... A preset is greyed when the file has none of its keys, unless
  ## it is the order in use.
  let current = presetOf(order, presets)
  result.add SortRow(kind: srFileOrder, label: "File order", inUse: order.len == 0,
    tip: "The traces as they are in the file.")
  for i, s in presets:
    let inUse = i == current
    let usable = presetUsable(s.keys, known, inUse)
    result.add SortRow(kind: srPreset, label: s.name, preset: i, greyed: not usable,
      inUse: inUse, tip: presetTip(s.keys, usable))
  result.add SortRow(kind: srSeparator)
  let own = order.len > 0 and current < 0
  result.add SortRow(kind: srCustom, label: "Custom...", inUse: own,
    tip: "Sort the traces by keys of your own: header fields, the first first, each " &
      "ascending or descending." & (if own: "\nNow: " & describe(order) &
      ".\nFile order, in the list it opens, gives the file's order back." else: ""))

func sortPick*(row: SortRow; presets: openArray[SortPreset]): SortPick =
  ## What a click on `row` does. The preset already in use does nothing;
  ## so does a greyed one, and the separator.
  case row.kind
  of srSeparator: discard
  of srFileOrder:
    if not row.inUse: result = SortPick(acts: true)
  of srPreset:
    if not row.inUse and not row.greyed and row.preset >= 0 and row.preset <= presets.high:
      result = SortPick(acts: true, order: presets[row.preset].keys)
  of srCustom:
    result = SortPick(opensCustom: true)

func onOff(on: bool): string =
  if on: "on" else: "off"

proc describe(option: SeismicOption; value, whyNot, label, explain, suffix: string): OptionDoc =
  result = seismicWords(option)
  result.value = value
  result.available = whyNot.len == 0
  result.whyNot = whyNot
  if label.len > 0: result.label = label
  if explain.len > 0: result.explain = explain
  if suffix.len > 0: result.id.add("." & suffix)

template add(rows: var seq[OptionDoc]; option: SeismicOption; value = ""; whyNot = "";
    label = ""; explain = ""; suffix = "") =
  rows.add describe(option, value, whyNot, label, explain, suffix)

proc addBreaks(rows: var seq[OptionDoc]; state: AppState; p: Panel; panel: int) =
  let d = p.layers[0].display
  let b = state.shownBreaks(panel)
  rows.add(soBreak, onOff(d.firstBreaks),
    explain = seismicWords(soBreak).label & breakTip(d.firstBreaks, b))
  if d.firstBreaks:
    let unit = state.breakOffsetUnit(panel)
    var words = b.modelWords(unit, state.breakUnitFromSurvey(panel))
    if words.len == 0: words = b.statusWords
    elif b.statusWords.len > 0 and not b.isGiven: words.add "\n" & b.statusWords
    rows.add(soKeyModel, onOff(d.breakShowModel),
      explain = breakKeyTip(d.breakShowModel, true, words))
    rows.add(soKeyPicks, onOff(d.breakShowPicks),
      explain = breakKeyTip(d.breakShowPicks, false, words))
    rows.add(soBreakGear)
    let model = d.breakModel
    for source in BreakModelSource:
      rows.add(soModelSource, onOff(model.source == source), label = $source, suffix = $source.ord)
    if model.source == bmGiven:
      let velocity = unit.velocityShort
      rows.add(soV1, $model.v1, label = velocityLabel(soV1, velocity))
      rows.add(soIntercept, $model.interceptMs)
      rows.add(soTwoLayers, onOff(model.segments == 2),
        if model.v1 <= 0: NoVelocityWarning else: "")
      if model.segments == 2:
        rows.add(soV2, $model.v2, label = velocityLabel(soV2, velocity))
        rows.add(soCrossover, $model.crossover)
    let fitWhy =
      if b.fitAsModel.v1 > 0: ""
      else:
        let refusal = b.fitRefusal(unit)
        if refusal.len > 0: refusal else: "This record has no fitted first-break model"
    rows.add(soUseFit, whyNot = fitWhy)
    for basis in PickBasis:
      let option = if basis == pbSmoothed: soPickSmoothed else: soPickRecorded
      rows.add(option, onOff(d.breakPickOn == basis), label = breakBasisLabel(basis, b),
        explain = breakBasisTip())
    rows.add(soShowPicks, onOff(d.breakShowPicks))
    rows.add(soShowModel, onOff(d.breakShowModel))
    rows.add(soShowWeak, onOff(d.breakShowWeak))
    rows.add(soPickColour, if d.breakPickColour.a == 0: "theme" else: colourText(d.breakPickColour))
    rows.add(soModelColour, if d.breakModelColour.a == 0: "theme" else: colourText(
        d.breakModelColour))
    rows.add(soResetBreakColours, whyNot = if d.breakPickColour.a == 0 and
      d.breakModelColour.a == 0: "Both colours already follow the theme" else: "")
    for size in BreakSize:
      rows.add(soBreakSize, onOff(size == d.breakSize),
        label = capitalizeAscii($size), suffix = $size)

proc addGain(rows: var seq[OptionDoc]; p: Panel) =
  let d = p.layers[0].display
  let effective = d.effectiveGain(p.kind)
  let caps = p.caps
  let bar = gainBarLabel(d, p.kind, p.around)
  rows.add(soGain, $d.gain, label = bar, explain = gainTypeTip(caps.chooseGain))
  if caps.chooseGain:
    rows.add(soGainChoose, onOff(d.gain == dgAuto))
  for gain in SeismicGainTypes:
    if gain in caps.gains:
      rows.add GainRows[gain].describe(onOff(effective == gain), "", "",
        gainChoiceTip(gain, d), "")
  case effective
  of dgAgc:
    rows.add(soAgcWindow, $d.agcWindowMs)
  of dgFixed:
    rows.add(soFixed, if d.fixedClip.isNaN: "" else: significant(d.fixedClip, 4))
    rows.add(soFromRecord, explain = fromRecordTip(d.clipPercentile))
  of dgNormalized:
    let around = d.normScope == perTrace and d.normAround
    rows.add(soNormTrace, onOff(d.normScope == perTrace and not around))
    rows.add(soNormPanel, onOff(d.normScope == perPanel))
    rows.add(soNormAround, onOff(around),
      explain = normAroundTip(d, if around: p.around else: AroundInfo()))
    if around:
      rows.add(soNormBefore, $d.normBeforeMs)
      rows.add(soNormAfter, $d.normAfterMs)
    rows.add(soNormRms, onOff(d.normStat == normRms))
    rows.add(soNormPeak, onOff(d.normStat == normMax))
    rows.add(soNormPercentile, onOff(d.normStat == normPercentile),
      label = significant(d.clipPercentile, 3) & "th percentile")
  of dgExponential:
    rows.add(soDbPerS, onOff(d.timeGain == tgDbPerSecond))
    rows.add(soDbPerSValue, $d.dbPerS, label = seismicWords(soDbPerS).label)
    rows.add(soPower, onOff(d.timeGain == tgPower))
    rows.add(soPowerValue, $d.power, label = seismicWords(soPower).label)
    rows.add(soUntil, $d.untilMs)
  else:
    discard
  rows.add(soClip, significant(d.clipPercentile, 4))
  let none = effective == dgNone
  let why = if none: noGainTip else: ""
  rows.add(soGainLess, whyNot = why, explain = gainAmountTip(soGainLess, none))
  rows.add(soGainDb, if none: "0.0 dB" else: gainDbText(d.gainDb), why,
    explain = gainAmountTip(soGainDb, none))
  rows.add(soGainMore, whyNot = why, explain = gainAmountTip(soGainMore, none))

func filterDcLabel*(mode: DcRemoval): string =
  ## The radio button for DC removal.
  const labels: array[DcRemoval, string] = ["None", "Mean", "Mean and trend"]
  labels[mode]

func filterBandLabel*(mode: PassBand): string =
  ## The radio button for the pass band.
  const labels: array[PassBand, string] = ["None", "Low-cut", "High-cut", "Band-pass"]
  labels[mode]

proc addFilterSettings(rows: var seq[OptionDoc]; pr: Processing; dtMs: float64) =
  for dc in DcRemoval:
    rows.add(soDc, onOff(pr.dc == dc), label = filterDcLabel(dc), suffix = $dc.ord)
  for band in PassBand:
    rows.add(soBand, onOff(pr.band == band), label = filterBandLabel(band),
      explain = filterBandTip(band), suffix = $band)
  if pr.band.hasLow:
    rows.add(soF1, $pr.f1)
    rows.add(soF2, $pr.f2)
  if pr.band.hasHigh:
    rows.add(soF3, $pr.f3)
    rows.add(soF4, $pr.f4, explain = filterF4Tip(seismicNyquist(dtMs)))
  for i, notch in pr.notches:
    rows.add(soNotchOn, onOff(notch.on), suffix = $i)
    rows.add(soNotchHz, $notch.hz, suffix = $i)
    rows.add(soNotchWidth, $notch.widthHz, suffix = $i)
    rows.add(soHarmonics, $notch.harmonics, suffix = $i)
    rows.add(soNotchRemove, suffix = $i)
  let notchLimit = if pr.notches.len >= MaxNotches: "All notch slots are in use" else: ""
  for hz in NotchPresets:
    rows.add(soNotchPreset, whyNot = notchLimit, label = notchPresetLabel(hz),
      explain = notchPresetTip(hz), suffix = $int(hz))
  rows.add(soNotchAdd, whyNot = notchLimit)

proc addFilters(rows: var seq[OptionDoc]; state: AppState; p: Panel; aux: bool;
    inputs: SeismicInputs) =
  let pr = p.layers[0].processing
  let run = state.geophoneRun(p)
  let tally = state.geophoneTally(p, run)
  let why = run.why(tally)
  let lowEnd = if pr.geophone.on and why.len == 0 and tally.restored != {}:
                 run.lowEndLabel(tally) else: ""
  rows.add(soFilters, filterLabel(pr, lowEnd),
    explain = filtersTip(pr, inputs.filterEdits, inputs.filterReach, lowEnd, why))
  rows.addFilterSettings(pr, p.layout.dtMs)
  let auxTip = filterAuxTip(aux)
  rows.add(soAuxFilter, onOff(pr.aux), if aux: "" else: auxTip, explain = auxTip)
  # one that is on can always be turned off: what stops it is then in its explanation
  rows.add(soLowEnd, onOff(pr.geophone.on), if pr.geophone.on: "" else: why,
    explain = seismicWords(soLowEnd).explain &
      (if pr.geophone.on and why.len > 0: "\nIt does not run: " & why else: ""))
  rows.add(soLowEndHz, $pr.geophone.lowestHz)
  rows.add(soLowEndLimit, $pr.geophone.limitDb)
  rows.add(soNoFilters)
  let rawTip = filterRawTip(pr)
  rows.add(soRaw, onOff(pr.raw and pr.changesPlot), if pr.changesPlot: "" else: rawTip,
    explain = rawTip)

proc addOwnFilter(rows: var seq[OptionDoc]; draft: OwnFilter; dtMs: float64) =
  let first = rows.len
  rows.addFilterSettings(draft.spec, dtMs)
  for i in first ..< rows.len:
    rows[i].id = "seismic.own-" & rows[i].id["seismic.".len .. ^1]
    rows[i].change = "command \"own filter\": edited, on, filterPlace, " &
      rows[i].change["command \"processing\": ".len .. ^1]
  rows.add(soOwnClear)
  rows.add(soOwnAfter, onOff(draft.place == fpAfter))
  rows.add(soOwnInstead, onOff(draft.place == fpInstead))
  rows.add(soOwnCancel)
  rows.add(soOwnApply)

func seismicShift*(text: string; dtMs: float64):
    tuple[ms: float64; line, refusal: string] =
  ## The applied shift preview or the same refusal as the time shift popover.
  let typed = text.strip
  if typed.len == 0 or parseFloatGuarded(typed, result.ms) != typed.len: return
  if not shiftStorable(result.ms): result.refusal = shiftRefusal(result.ms)
  elif not (dtMs > 0): result.refusal = "the sample interval is not known"
  else: result.line = shiftApplies(result.ms, dtMs)

proc addTimeShift(rows: var seq[OptionDoc]; text: string; dtMs: float64) =
  let shift = seismicShift(text, dtMs)
  let why =
    if shift.refusal.len > 0: shift.refusal
    elif shift.line.len == 0: "Enter the time shift in milliseconds"
    else: ""
  rows.add(soShiftMs, text)
  for option in soShiftLater..soShiftClear:
    rows.add(option)
  rows.add(soShiftApply, whyNot = why)

func presetRenameTip*(name: string; known: bool): string =
  ## The preset Rename button tooltip.
  if known: "Give \"" & name & "\" the name in the box"
  else: "Click or right-click a preset first, then type its new name"

func presetDeleteTip*(name: string; known: bool): string =
  ## The preset Delete button tooltip.
  if known: "Forget \"" & name & "\""
  else: "Click or right-click a preset first"

func presetMenuDeleteLabel*(name: string): string =
  ## The preset context menu's Delete item, naming its target.
  seismicWords(soPresetMenuDelete).label & " \"" & name & "\""

func displayPresetTip*(name: string): string =
  ## The tooltip of a named display preset in the gear.
  "Click: draw the plot as \"" & name & "\" says (it stays turned as it is).\n" &
    "Right-click: apply, rename or delete it, without drawing it first."

func headerFieldLabel*(field: HeaderField; known: bool): string =
  ## The built-in header checkbox label for the current file.
  $field & (if known: "" else: "  (not in this file)")

func sortDraftKeys*(order: seq[SortKey]; settings: Settings): seq[SortKey] =
  ## The keys put in the editor when it opens.
  if order.len > 0 and presetOf(order, settings.sortPresets) < 0: order
  elif settings.customOrder.len > 0: settings.customOrder
  elif order.len > 0: order
  else: SortPresets[0].keys

func sortKeyLabel*(key: SortKey; known: set[HeaderField]; list: Option[VendorFieldList]): string =
  ## The key's field, with the file's absence note once its fields are known.
  if key.field != hfVendor: return headerFieldLabel(key.field, key.field in known)
  result = key.name
  if list.isSome and not list.get.entries.anyIt(it.name == key.name):
    result.add "  (not in this file)"

func sortDirectionLabel*(descending: bool): string =
  ## The direction button's visible text.
  if descending: "Descending" else: "Ascending"

proc addSortEditor(rows: var seq[OptionDoc]; state: AppState; p: Panel; inputs: SeismicInputs) =
  let keys = inputs.sortDraft.get(sortDraftKeys(p.layers[0].order, state.settings))
  let file = state.shownFile(state.findPanel(p.id))
  let list = if file < 0: some(VendorFieldList()) else: state.vendorFields(state.sessions[file].id)
  for i, key in keys:
    let id = $i
    let field = sortKeyLabel(key, p.known, list)
    rows.add(soSortKey, field, label = field, suffix = id)
    let dir = sortDirectionLabel(key.descending)
    rows.add(soSortDirection, dir, label = dir, suffix = id)
    rows.add(soSortUp, whyNot = if i == 0: "This is the first key" else: "", suffix = id)
    rows.add(soSortDown, whyNot = if i == keys.high: "This is the last key" else: "", suffix = id)
    rows.add(soSortRemove, suffix = id)
  let full = if keys.len >= MaxSortKeys: "All sort key slots are in use" else: ""
  rows.add(soSortAdd, whyNot = full)
  rows.add(soSortVendor, whyNot = full)
  var lines: seq[HeaderRef]
  for key in keys:
    if key.field == hfVendor: lines.add vendorRef(key.name)
  let menu = vendorFieldMenu(list, lines, inputs.sortVendorFilter)
  if menu.filtered: rows.add(soSortVendorFilter, inputs.sortVendorFilter, full)
  for i, field in menu.items:
    rows.add(soSortKey, onOff(field.ticked), if field.enabled: full else: field.tip,
      label = field.label, explain = field.tip, suffix = "vendor." & $i)
  rows.add(soSortApply)
  rows.add(soSortFile)
  rows.add(soSortCancel)

func scaleLengthLabel*(u: LengthUnit): string =
  ## The radio button's length unit.
  if u == luInch: "inch" else: "cm"

func traceScaleTip*(u: ScaleUnits): string =
  ## The trace scale box tooltip.
  "Traces per " & scaleLengthLabel(u.length) & ": type a value and press Enter"

func timeScaleTip*(u: ScaleUnits): string =
  ## The time scale box tooltip.
  let per = scaleLengthLabel(u.length)
  let what = if u.speed: per & "es per second" else: "Milliseconds per " & per
  what & ": type a value and press Enter"

func scaleSpeedLabel*(u: ScaleUnits): string =
  ## The speed checkbox's label in the chosen length unit.
  seismicWords(soSpeed).label & " (" & $u.length & "/s, not ms/" & $u.length & ")"

func scaleUnitTip*(unit: LengthUnit): string =
  ## The length unit radio's tooltip.
  "Show the scales in " & (if unit == luInch: "inches" else: "centimetres")

func seismicComponentColourTip*(doc: OptionDoc): string =
  ## The Seismic version of a component colour row's explanation.
  doc.label & ": the " & ComponentColourNoun & "."

proc addGear(rows: var seq[OptionDoc]; state: AppState; p: Panel; inputs: SeismicInputs) =
  let d = p.layers[0].display
  let caps = p.caps
  let s = state.settings
  let across = d.orientation == orTimeAcross
  rows.add(soGear, explain = seismicGearTip(caps.settingsTabs == {stLook, stTraces, stScales}))
  let tab = if inputs.gearTab.len == 0: seismicWords(soLookTab).label else: inputs.gearTab
  for (part, option) in [(stLook, soLookTab), (stTraces, soTracesTab), (stScales, soScalesTab)]:
    if part in caps.settingsTabs:
      rows.add(option, onOff(seismicWords(option).label == tab))
  if stLook in caps.settingsTabs:
    rows.add(soCursorLine, onOff(s.cursorLine), explain = cursorLineTip(s.cursorLine, d.turn))
    rows.add(soAcross, onOff(across), explain = timeAcrossTip(across))
    if caps.displayPresets:
      let presets {.cursor.} = state.livePresets
      let active = presets.shownPreset(d)
      for i, preset in presets:
        rows.add(soPreset, onOff(i == active), label = preset.name,
          explain = displayPresetTip(preset.name), suffix = $i)
        let draft = if inputs.presetMenu == preset.name: inputs.presetMenuName else: preset.name
        let why = if draft.len == 0: "Type a new name"
                  elif draft == preset.name: "Type a different name"
                  else: ""
        rows.add(soPresetMenuApply, preset.name, suffix = $i)
        rows.add(soPresetMenuName, draft, suffix = $i)
        rows.add(soPresetMenuRename, preset.name, why, suffix = $i)
        rows.add(soPresetMenuDelete, preset.name, label = presetMenuDeleteLabel(preset.name),
          suffix = $i)
      let picked = inputs.presetPicked
      let known = presets.find(picked) >= 0
      rows.add(soPresetName, inputs.presetName)
      rows.add(soPresetSave, whyNot = if inputs.presetName.len == 0: "Type a preset name" else: "")
      let renameTip = presetRenameTip(picked, known)
      let renameWhy = if not known: renameTip
                      elif inputs.presetName.len == 0: "Type a new name"
                      elif inputs.presetName == picked: "Type a different name"
                      else: ""
      rows.add(soPresetRename, whyNot = renameWhy, explain = renameTip)
      let deleteTip = presetDeleteTip(picked, known)
      rows.add(soPresetDelete, whyNot = if known: "" else: deleteTip, explain = deleteTip)
    for scheme in pcPaper..pcCustom:
      var doc = colourSchemeWords(scheme)
      doc.value = onOff(scheme == d.colours)
      doc.available = true
      rows.add doc
    let custom = inputs.plotColours.get(d.custom)
    for i, c in [custom.background, custom.line, custom.positive, custom.negative,
        custom.hover, custom.selected]:
      rows.add(soColourSwatch, if inputs.plotColours.isSome or d.colours == pcCustom: colourText(c)
        else: $d.colours,
        label = seismicColourName(i, d.turn), suffix = $i)
    rows.add(soColourHex, inputs.plotHex)
    if caps.densityMap:
      for map in ColourMap:
        var doc = colourMapWords(map)
        doc.value = onOff(map == d.colourMap)
        doc.available = true
        rows.add doc
    if caps.componentColours:
      for source in componentColourDocs(s.componentColours):
        var doc = source
        doc.explain = seismicComponentColourTip(source)
        rows.add doc
      rows.add(soComponentReset)
      rows.add(soComponentHex, inputs.componentHex)
  if stTraces in caps.settingsTabs:
    let overlap = d.effectiveOverlap
    let overlapWhy = if d.mode == dmDensity: "Trace overlap (with wiggles)" else: ""
    rows.add(soOverlapLess, whyNot = overlapWhy, explain = overlapStepTip(overlap, false))
    rows.add(soOverlap, significant(overlap), overlapWhy, explain = overlapTip(d.mode))
    rows.add(soOverlapMore, whyNot = overlapWhy, explain = overlapStepTip(overlap, true))
    rows.add(soHideKilled, onOff(s.hideKilled))
    let why = if p.header.auto: "Automatic fields are on" else: ""
    rows.add(soAutoFields, onOff(p.header.auto))
    let shown = p.shownFields
    for f in HeaderField:
      if f != hfVendor:
        rows.add(soField, onOff(f in shown), why, label = headerFieldLabel(f, f in p.known),
          suffix = $f.ord)
    rows.add(soVendor, whyNot = why)
    let file = state.shownFile(state.findPanel(p.id))
    let fields = if file < 0: some(VendorFieldList())
                 else: state.vendorFields(state.sessions[file].id)
    let menu = vendorFieldMenu(fields, shown, inputs.vendorFilter)
    if menu.filtered:
      rows.add(soVendorFilter, inputs.vendorFilter, why)
    for i, field in menu.items:
      let reason = if not field.enabled: field.tip else: why
      rows.add(soVendorField, onOff(field.ticked), reason, label = field.label,
        explain = field.tip, suffix = $i)
  if stScales in caps.settingsTabs:
    rows.add(soTraceScale, inputs.traceScale, label = traceLabel(s.scale),
      explain = traceScaleTip(s.scale))
    rows.add(soTimeScale, inputs.timeScale, label = timeLabel(s.scale),
      explain = timeScaleTip(s.scale))
    rows.add(soInch, onOff(s.scale.length == luInch), label = scaleLengthLabel(luInch),
      explain = scaleUnitTip(luInch))
    rows.add(soCm, onOff(s.scale.length == luCm), label = scaleLengthLabel(luCm),
      explain = scaleUnitTip(luCm))
    rows.add(soSpeed, onOff(s.scale.speed), label = scaleSpeedLabel(s.scale))
    let diagonalWhy = if inputs.canUseDiagonal: "" else: "The monitor's pixel size is unknown"
    rows.add(soDiagonal, if inputs.monitor.len > 0: $inputs.diagonal else: "", diagonalWhy)
    rows.add(soUseDiagonal, whyNot = diagonalWhy)
    rows.add(soRulerLength, if inputs.monitor.len > 0: $inputs.rulerLength else: "")
    for u in LengthUnit:
      rows.add(soRulerUnit, onOff(u == inputs.rulerUnit), label = $u, suffix = $u)
    rows.add(soRulerPx, if inputs.monitor.len > 0: $inputs.rulerPixels else: "")
    rows.add(soUseBar)
    if inputs.monitor.len > 0 and not s.calibration(inputs.monitor).isNaN:
      rows.add(soForgetCalibration)

func componentToggleTip*(face: ComponentFace; on, alone: bool): string =
  ## The component button tooltip for the shown record.
  face.name & ", " & $face.count & " traces" & (if on: " (on)" else: " (off)") &
    (if on and alone: ": the plot shows it alone, so this one stays on" else: "")

proc seismicDocs*(state: AppState; inputs = SeismicInputs()): seq[OptionDoc] =
  ## Reads the Seismic strip and its options in draw order from the current panel.
  ## An empty start screen has no rows. A frontend can supply drafts and words
  ## already calculated for the controls on screen. Place is the text in the open
  ## Go to record popup, or the current one-based record index while it is closed.
  let panel = state.findPanel(MainPanel)
  if panel < 0 or state.panels[panel].layers.len == 0: return
  template p: untyped = state.panels[panel]
  let caps = p.caps
  let d = p.layers[0].display
  let f = p.layers[0].filter
  let aux = seismicHasAux(state, p)
  let place = state.recordOf(p)
  let (record, count) = (place.current, place.count)
  if caps.stepsRecords:
    result.add(soPrev, whyNot = if record == 0: "This is the first record" else: "")
    result.add(soRecord, $(record + 1) & " / " & $count,
      explain = recordTip(record, count))
    result.add(soPlace, if inputs.goToOpen: inputs.position else: $(record + 1))
    result.add(soFfid, inputs.ffid)
    result.add(soGo)
    result.add(soCancel)
    result.add(soNext, whyNot = if record >= count - 1: "This is the last record" else: "")
  result.add(soZoomOut)
  result.add(soZoomIn, explain = zoomInTip(d.turn))
  result.add(soFit)
  result.add(soBack, whyNot = if p.back.len == 0: "No earlier view" else: "")
  if caps.modes.card > 1:
    for mode in caps.modes:
      result.add([soDensity, soWiggle, soWiggleDensity][mode.ord], onOff(d.mode == mode))
  if d.mode != dmDensity:
    result.add(soPositive, onOff(wfPositive in d.fills))
    result.add(soNegative, onOff(wfNegative in d.fills))
  if caps.templateButton:
    let view = state.templateView(panel)
    let explain = templateTip(view, f.templateOnly)
    result.add(soTemplate, onOff(f.templateOnly), if view.available: "" else: explain,
      explain = explain)
  if caps.breaks:
    result.addBreaks(state, p, panel)
  result.addGain(p)
  if caps.filters:
    result.addFilters(state, p, aux, inputs)
  if caps.sort:
    let order = p.layers[0].order
    let presets = state.settings.sortPresets
    result.add(soSort, describe(order), label = sortLabel(order, presets), explain = sortTip(order))
    for entry in sortRows(order, presets, p.known):
      if entry.kind != srSeparator:
        let suffix = if entry.kind == srPreset: "preset." & $entry.preset
                     elif entry.kind == srFileOrder: "file" else: "custom"
        result.add(soSortChoice, onOff(entry.inUse), if entry.greyed: entry.tip else: "",
          label = entry.label, explain = entry.tip, suffix = suffix)
    result.addSortEditor(state, p, inputs)
  if caps.traceChoice and (aux or not f.seismic or f.auxiliary):
    for (option, kind, on, other) in [(soSeismic, "seismic", f.seismic, f.auxiliary),
        (soAux, "auxiliary", f.auxiliary, f.seismic)]:
      let explain = traceToggleTip(kind, on, other)
      result.add(option, onOff(on), if on and not other: explain else: "", explain = explain)
  if caps.traceChoice and p.componentCodes.len > 1:
    for face in buttonFaces(p.componentCodes, p.componentSensors, p.componentCounts):
      let on = componentShown(f.components, face.code)
      let alone = toggled(p.componentCodes, f.components, face.code) == f.components
      let tip = componentToggleTip(face, on, alone)
      result.add OptionDoc(id: "seismic.component." & $face.code, label: face.letter,
        explain: tip, value: onOff(on), available: not (on and alone),
        whyNot: (if on and alone: tip else: ""),
        change: "command \"trace filter\": filter.components (codes to hide)")
  if caps.filters:
    let hasRef = state.chosenReference.len > 0
    let explain = correlateTip(hasRef, state.correlateOn, state.auxHint(panel))
    result.add(soCorrelate, onOff(state.correlateOn), if hasRef: "" else: explain,
      explain = explain)
  result.addGear(state, p, inputs)
  if inputs.ownFilter.isSome:
    result.addOwnFilter(inputs.ownFilter.get, p.layout.dtMs)
  if inputs.timeShift.isSome:
    result.addTimeShift(inputs.timeShift.get, p.layout.dtMs)
