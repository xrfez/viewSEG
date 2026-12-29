## With Slice's alignment change replaced by a refusal, the window settings command check fails.
## Seen to fail: seismic.gain.agc-window has an empty explanation.
## Removing the AGC, gain choice, plot pass band, trace pass band or trace high-cut end
## tooltip call fails its source check. Clearing After fails the own-filter explanation check.
## Restoring the old wording loses the scope, cutoff, Nyquist and plot-filter qualifications.
## Restoring the weak-pick tooltip without its exception omits the comparison beside a hand pick.
## With Raw's row or tip naming the plot filters alone, the low-end restoration check fails.
## With the automatic gain's row naming shot, receiver and CMP records alone, the offset
## gather and unknown kind checks fail.
## Pointer-based placement overlaps AGC. Dropping either edge constraint on placement lets
## the disabled + Notch tip leave the viewport. Dropping the hover check shows help at rest.
## Removing the exception for a checked correlation box stops it being cleared.
## Removing the start check loses the correlation refusal for a nonzero start.
## Changing the phase row to a different command fails the store contract.
## With the old Name label, the sort row fails the sortable-header label check.
## Omitting the one-file scope of choose crs fails the chooser command check.
## With the Automatic radio row of Settings giving the choice's name as its value instead of
## on or off, the settings-window assertion on soNoiseAuto fails.
## With the Headers combo label left as "Find field", the Find label assertion fails.
## With the f-k Raw tip left as "the traces as recorded", the f-k sentence pin fails.
## With the old plot-window.md, "the f-k Raw pages omit the edits"; with the old
## agent-control.md or keyboard-shortcuts.md, the assertion on its link to the filters fails.
## With the shared Reset tip sent directly, the wheel omits the project's limits. With the old
## Roles text the page still claims a Ref exception. With wrapping ended above the problems,
## "folder problems must wrap with the totals".
##
## The map's options described for the window and for the agent: every filter
## and every layer listed has a doc with an id, a label and an explanation; ids
## are unique; a filter's value says on or off as the settings do; a layer's
## `change` names an offered command and its value follows the layer's toggle;
## the window's own names (`mapLayers`) are the docs' labels.
##
## Seen to fail: with the Presets row left with neither a command nor a refusal, "Columns
## command for coPresets".
## With the map reference omitted, Apply did not name the staged map. Omitting the field
## from a value row lost the link between the control and the field Apply sends.
## Seen to fail: with the Show Columns row kept, "a row that is no control of Columns".
## Seen to fail: with `filterDocs` reading the filter's value from `hits`
## rather than the settings, "a filter is on when the settings say so" failed;
## with the highlight left out of `layerDocs`, "the highlight has a doc" failed.
##
## The Files window's option IDs follow draw order, and the rows report the saved values
## and any reason a control is unavailable.
## Missing traces now has 33 options; export.pdf and pdf.paper are the two additions.
## Seen to fail with the original filter text ("the name filter describes its saved value and
## byte limit") and with the signature checkbox visibility ignored ("Signature files visibility
## for none(FileKind) with tick true").

##
## Reopen, seen to fail with the original literal label and tip for Check every trace header.
## Removing either the option row's disabled reason or the shared standard check failed
## "demultiplexed folder availability for SEG-Y".
##
## Restoring "First-break overlay" failed "restores a menu literal".
## With the nonpositive comparison restored, a NaN interval read "nan".
## With the large-value cutoff restored, a whole interval of 1e15 us kept its ".0".
## Copying the velocity warning, the project-reference prefix, the survey width or
## Spectrogram's Freeze row each failed its own source check.

## Files rows: with `hasFileRows` judging `entries.len`, "only hidden signature files are
## listed" failed. With the old seismic/signature-only check, "an SPS-only folder has a
## selectable file row" failed. With template half-widths printed by `$`, "the half-width
## reads with the box's one decimal" failed ("12.25").
##
## Headers rows: with `whyNot` giving no reason for a row that needs a file, "no file shown" failed.
##
## Reopen rows with no `change` or `refused` ("neither: ...") failed before they were filled.
##
## Spectrum, broken one at a time: with the window's dB radio given a literal label,
## "Spectrum must draw the dB label and tip from its option row" failed; with Processed's
## tip taken from the row of Response, "the Processed row says why it is locked" failed; with
## a locked box's value read from the stored choice, "a locked box reads off" failed; with
## the Reset row listed for the live panel, "Reset is for FFT windows" failed; with the
## frozen window's time left out of the tip, "a frozen window's tip names its time" failed.
##
## Seismic, with the original cursor line label and tip, "Seismic must draw the cursor
## time line label and tip from its option row" failed.
## With the trace filter's Pass band heading taking the DC removal row, "own filter
## heading must draw Pass band" failed.
## With the AGC window's explanation left empty, "seismic.gain.agc-window has an empty explanation".
## With the high-cut end's static explanation left empty, "seismic.filter.f4 has an empty explanation".

## Routing Reset or Freeze to the analysis window's generic words fails the Spectrogram
## draw checks.
## Drawing the Correlation's lags through literals fails `correlationDrawsOptionWords`.
## Drawing the Envelope's Phase or reference through literals fails
## `envelopeDrawsOptionWords`; so does drawing the reference only while its row is available
## (the bar names a reference the answer did not use, and the note says why).
## The reference rows on hand-made answers (`referenceRowsSayTheHeldReason`), each seen to
## fail: with the reason cut at its first full stop; with an awaited answer dropping the shown
## reason ("that answer is of the plot before"); with the fallback said while the first answer
## is still awaited ("nothing is said while it works"); with the Correlation row not reading the
## problem; with
## the error area's References row written out again ("a second copy of the words"); with its
## record row built apart from the bar's.

## Binding the Processed widget to the Response row fails the Spectrum draw check.
## Drawing Files rows through a private sweep filter fails the shared filter check.
## Changing the shortcut filter hint fails the label check for shortcuts.filter.
## With the FFT phase rows restored, "FFT or live controls are out of order".

import std/[assertions, importutils, json, options, os, sequtils, sets, strutils]
import imguin/cimgui
from parseSEG import skSegd, skSegy, skUnknown
import viewSEG/core/[agentlevel, command, comparedocs, crsdocs, filesdocs, foldjobs, gendocs,
  headersdocs, leapdocs,
  mapdocs, mapkinds, memorydocs, optiondocs, outputdocs,
  outputbinarydocs, outputtextdocs,
  refdocs, reopendocs, seismicdocs, plotdocs, reportdocs, processing, settingsdocs, sigtypes,
  slicedocs,
  spectrogramdocs, spectra,
  spectrumdocs, state,
  traceorder, tracetable,
  underlaystate, underlays, vibdocs, vibqcdocs, windowbook]
from viewSEG/core/vibjudge import ProjectReferencePrefix
from viewSEG/core/vibfolderconf import VibQcConfig
from viewSEG/core/orientation import turnOf
from viewSEG/core/shortcutdocs import ShortcutOptions
import viewSEG/remote/[schema, tools]
from viewSEG/core/geometry import Rect, Rgba
import viewSEG/ui/imgui/[geophonegroup, mapstrip, marks, plotfilters, plotgain]
from viewSEG/view/theme import EverforestDark
import viewSEG/view/[filetable, vibfolderwords]
from viewSEG/view/outputwords import OutputTip
from viewSEG/view/shotlogwords import PatternTip, NameTip, PresetsTip
import viewSEG/view/maplayers
import utils/[fixtures, waiting]

proc offeredKind(change: string): bool =
  for k in Offered:
    if change.startsWith("command \"" & $k & "\""): return true

proc rowOf(rows: seq[OptionDoc]; id: string): OptionDoc =
  for r in rows:
    if r.id == id: return r
  doAssert false, "no row " & id

proc checkPlotTip(control: string; scale: float32) =
  let ctx = igCreateContext(nil)
  defer: igDestroyContext(ctx)
  let io = igGetIO_Nil()
  io.IniFilename = nil
  io.DisplaySize = ImVec2_c(x: 1024, y: 768)
  io.DeltaTime = 1.0 / 60
  io.BackendFlags = ImGui_BackendFlags_RendererHasTextures.cint
  let style = igGetStyle()
  style.FontSizeBase = 13 * scale
  ImGuiStyle_ScaleAllSizes(style, scale)
  let filter = Processing(notches: newSeq[NotchFilter](MaxNotches))
  let panel = Panel(id: MainPanel, layers: @[Layer(display: DisplaySettings(gain: dgAgc),
    processing: filter)])
  var own = OwnFilter()
  var shift: array[32, char]
  var shiftMs = 0.0
  var st = initAppState()
  defer: st.shutdown()
  var flags: MapStripUi
  var lowEnd: LowEndView
  var box: GainBox
  var askSensors = false
  proc frame(open: bool): Rect =
    var marks: Marks
    var cmds: seq[Command]
    var notes: seq[string]
    igNewFrame()
    igSetNextWindowPos(ImVec2_c(), 0, ImVec2_c())
    igSetNextWindowSize(io.DisplaySize, 0)
    discard igBegin("Plot", nil, ImGui_WindowFlags_NoTitleBar.cint)
    let corner = if control == "plot.filters notch add":
        ImVec2_c(x: 740 - 120 * (scale - 1), y: 440 - 325 * (scale - 1))
      else:
        ImVec2_c(x: 120, y: 20)
    case control
    of "plot.gain agc window":
      igSetCursorScreenPos(corner)
      if open:
        let combo = igImHashStr("##ComboPopup", 0, igGetID_Str("##gain"))
        discard igOpenPopupEx(combo, 0)
      discard drawGainControls(panel, box, EverforestDark, marks, cmds, notes, io.DisplaySize.x)
    of "plot.filters notch add":
      igSetCursorScreenPos(corner)
      if open: igOpenPopup_Str("##filterspopup", 0)
      drawFilterControls(st, panel, lowEnd, flags, true, frAll, EverforestDark, marks, cmds,
        askSensors)
    of "plot.timeshift +500":
      if open: openTimeShift()
      igSetNextWindowPos(corner, 0, ImVec2_c())
      discard drawTimeShift(shift, false, 1, 4, marks, shiftMs)
    else:
      if open: openOwnFilter()
      igSetNextWindowPos(corner, 0, ImVec2_c())
      discard drawOwnFilter(own, false, 1, 4, corner, marks)
    igEnd()
    igRender()
    for (name, rect) in marks:
      if name == control: result = rect

  discard frame(true)
  discard frame(false)
  if control == "plot.filters notch add":
    let item = frame(false)
    io.DisplaySize = ImVec2_c(x: item.pos.x + item.size.x + 14 * scale,
      y: item.pos.y + item.size.y + 6 * scale)
  let item = frame(false)
  doAssert item.size.x > 0 and item.size.y > 0, control & " has no item rectangle"
  doAssert igFindWindowByName("##Tooltip_00") == nil,
    control & " shows a tooltip without hover"
  ImGuiIO_AddMousePosEvent(io, item.pos.x + 4 * scale, item.pos.y + 3 * scale)
  for _ in 0..<30:
    discard frame(false)
  let window = igFindWindowByName("##Tooltip_00")
  doAssert window != nil, control & " has no visible tooltip"
  doAssert window.Active and not window.Hidden, control & " has no visible tooltip"
  let (pos, size) = (window.Pos, window.Size)
  doAssert pos.x >= 0 and pos.y >= 0 and pos.x + size.x <= io.DisplaySize.x and
    pos.y + size.y <= io.DisplaySize.y, control & " tooltip leaves the viewport"
  doAssert pos.x + size.x <= item.pos.x or pos.x >= item.pos.x + item.size.x or
    pos.y + size.y <= item.pos.y or pos.y >= item.pos.y + item.size.y,
    control & " tooltip overlaps its control at " & $scale

proc main*() =
  block shortcutsOptions:
    const
      Ids = ["filter", "group.files", "group.plot", "group.edits", "group.spectrum", "group.map",
        "group.tables", "group.windows"]
      Labels = ["Filter, such as zoom or ctrl", "Files and projects", "Seismic plot",
        "Selection and edits", "Spectrum and graphs", "Map", "Tables", "Windows"]
    doAssert ShortcutOptions.len == Ids.len
    for i, row in ShortcutOptions:
      doAssert row.id == "shortcuts." & Ids[i] and row.label == Labels[i], $row
      doAssert row.explain.len > 0 and row.refused.len > 0 and row.change.len == 0, $row
      doAssert row.value == "", $row

  block archiveOptions:
    const ids = ["use", "view", "rename", "delete", "compare.a", "compare.b", "sort", "none",
      "radio", "chosen", "name", "confirm.delete", "confirm.cancel", "store.name",
      "store.phase", "store.from", "store.to", "store.ok", "store.cancel", "overwrite.ok",
      "overwrite.cancel", "fix"]
    for option, row in ReferenceWords:
      doAssert row.id == "reference." & ids[ord(option)], row.id
      doAssert row.label.len > 0 and row.explain.len > 0, row.id
      if option == roSort:
        doAssert row.label == "Length, Sample interval, Frequency, Source, Date",
          "sort row does not name the additional sortable headers"
      let kind = case option
        of aaUse, roNone, roRadio, roChosen: "select reference"
        of aaView: "view reference"
        of aaRename, roName: "rename reference"
        of aaDelete, roConfirm: "delete reference"
        of aaCompareA, aaCompareB: "set compare"
        of roStoreName..roStore: "store reference"
        of roSort, roCancel, roFix, roStoreCancel, roOverwrite, roOverwriteCancel: ""
      doAssert row.change.startsWith("command \"" & kind & "\"") == (kind.len > 0), row.id
      doAssert (row.refused.len > 0) == (kind.len == 0), row.id
    doAssert "phaseDeg" in ReferenceWords[roPhase].change
    doAssert "refNewName" in ReferenceWords[roName].change
  block memoryOptions:
    var state = initAppState()
    defer: state.shutdown()
    let rows = state.memoryDocs(MemoryChoices(selected: true, days: some(35), gone: 2,
      old: 3, confirmingForget: true, confirmingCompact: true))
    const Labels = ["Remove", "Remove the gone (2)", "Refresh", "Remove old records",
      "Remove those not opened for", "days",
      "days: the age limit for removing old records (0: none)",
      "Remove", "Cancel", "Remove old records", "Cancel"]
    for option, row in rows:
      doAssert row.id == $option and row.label == Labels[ord(option)], $row
      doAssert row.explain.len > 0, $row
      doAssert (row.change.len == 0) != (row.refused.len == 0), $row
    doAssert rows[moDays].value == "35" and rows[moDays].unit == "days"
    doAssert rows[moAge].value == $state.settings.recordsAgeDays and rows[moAge].unit == "days"
    doAssert rows[moOld].explain ==
      "Forget the files not opened for this many days or more (3 now)"
    doAssert rows[moRefresh].change ==
      "command \"list file memory\", then \"look at records database\". " &
      "Read the results in memory. Requires look."
    for option in [moRemove, moGone, moOld, moConfirmRemove]:
      doAssert rows[option].refused == writeRefused(ckForgetFiles)
    for option in [moCompact, moCompactGo]:
      doAssert rows[option].refused == writeRefused(ckCompactDatabase)
    doAssert rows[moAge].refused == writeRefused(ckSettings)
    # no window drew the choices: the days and the selection are the user's, not invented zeros
    let closed = state.memoryDocs()
    for option in [moRemove, moOld]:
      doAssert closed[option].available, $closed[option]
      doAssert "window's choice" in closed[option].explain, $closed[option]
    doAssert "(0 now)" notin closed[moOld].explain

  block leapOptions:
    const
      suffixes = ["year", "month", "plus", "minus", "apply", "remove", "reload", "reset"]
      labels = ["Year", "Month", "+1", "-1", "Apply", "Remove last", "Reload", "Reset"]
      actions = [ckAddLeap, ckAddLeap, ckAddLeap, ckAddLeap, ckAddLeap, ckRemoveLeap,
        ckReloadLeaps, ckResetLeaps]
    for option, row in leapDocs(""):
      let i = ord(option)
      doAssert row.id == "leap." & suffixes[i] and row.label == labels[i], $row
      doAssert row.explain.len > 0 and row.value.len == 0, $row
      doAssert row.change.len == 0 and row.refused == writeRefused(actions[i]), $row
      doAssert actions[i] notin Offered, $actions[i]

  block sliceOptions:
    var st = initAppState()
    defer: st.shutdown()
    let rows = st.sliceDocs
    const ids = ["file", "source", "length", "start", "align", "format", "order", "text", "binary",
      "correlated", "destination", "name", "run", "close", "open", "folder"]
    for option, row in rows:
      doAssert row.id == "slice." & ids[ord(option)], row.id
      doAssert row.label.len > 0 and "##" notin row.label and row.explain.len > 0, row.id
      doAssert row.available == (row.whyNot.len == 0), row.id
      doAssert (row.change.len > 0) != (row.refused.len > 0), row.id
      case option
      of slStart, slAlign, slFormat, slOrder, slText, slBinary, slName:
        doAssert "windowPatch.slice." in row.change and offeredKind(row.change), row.id
      of slRun:
        doAssert "slice by shot log" in row.change and "cutOptions" in row.change and
          "cutDest" in row.change and NeedOf[ckCutGather] == nWrite
      of slOpen:
        doAssert "show file" in row.change and offeredKind(row.change)
      else:
        doAssert row.refused.len > 0, row.id
    doAssert rows[slLength].unit == "ms" and rows[slLength].value == $st.settings.cutGather.recordMs
    doAssert rows[slStart].unit == "ms" and rows[slStart].value == "0.0"
    doAssert rows[slCorrelated].refused == writeRefused(ckSettings)
    doAssert rows[slFile].label == "Choose file..."
    st.apply Command(kind: ckWindows, window: widSlice, windowPatch: WindowPatch(slice:
      SlicePatch(startMs: some(-200.5), align: some(sakSinc), order: some(sokStation),
        useBinary: some(false))))
    let changed = st.sliceDocs
    doAssert changed[slStart].value == "-200.5"
    doAssert changed[slCorrelated].whyNot.startsWith("A correlated slice must begin at the shot"),
      "the correlation refusal omitted the nonzero start"
    doAssert changed[slAlign].value == "sinc" and "Sinc" in changed[slAlign].explain
    doAssert changed[slOrder].value == "station" and changed[slBinary].value == "off"
    doAssert changed[slText].value == "on"
    var settings = st.settings
    settings.cutGather.correlated = true
    st.apply Command(kind: ckSettings, settings: settings)
    let checked = st.sliceDocs[slCorrelated]
    doAssert checked.available and checked.value == "on", "an unusable tick can be cleared"
  block generateOptions:
    let rows = generateDocs("")
    const ids = [
      "source", "name", "f1", "f2", "length", "dt", "amplitude", "law", "boost", "shape",
      "beta", "sigma", "exponent", "taper0", "taper1", "phase", "filter.kind",
      "filter.by.linear", "filter.by.minimum", "filter.coef", "filter.taps", "filter.family",
      "filter.high", "filter.highslope", "filter.highorder", "filter.low", "filter.lowslope",
      "filter.loworder", "filter.ripple", "filter.shift.linear", "filter.shiftcalc",
      "filter.shift.minimum", "filter.usesuggested", "record.kind", "record.n",
      "record.start", "record.length", "record.phase", "ok", "cancel"]
    for option, row in rows:
      doAssert row.id == "generate." & ids[ord(option)]
      doAssert row.label.len > 0 and row.explain.len > 0, row.id
      doAssert row.available and row.whyNot.len == 0 and row.value.len == 0, row.id
      doAssert (row.refused.len > 0) == (option != goGenerate), row.id
      doAssert (row.change.len > 0) == (option == goGenerate), row.id
    let change = rows[goGenerate].change
    doAssert "\"generate reference\" with your refGenerate" in change, change
    doAssert "\"reference from record\" with your refFromRecord" in change, change
    doAssert "Now: 4 000 samples at 2 ms" in generateWords(goLength, 8000, 2).explain
    doAssert "Now: 10 samples at 2 ms" in generateWords(goRecordLength, 20, 2).explain
  block qualityWindowOptions:
    let st = initAppState()
    let rows = st.qualityDocs
    doAssert rows.len == 44 and st.qualityDocs(overview = true).len == 10
    for row in rows:
      if row.id.startsWith("quality.sort."):
        doAssert row.explain == headerTip(row.label) and row.value == "" and
          "user's choice" in row.whyNot, $row
    doAssert st.missingDocs.len == 33
    doAssert st.missingDocs.rowOf("missing.export.pdf").id == "missing.export.pdf"
    doAssert st.missingDocs.rowOf("missing.pdf.paper").id == "missing.pdf.paper"
    doAssert st.missingDocs(overview = true).len == 9
    for row in st.missingDocs:
      doAssert row.id.startsWith("missing.") and row.id != "missing.side", $row


  block outputWindowOptions:
    var st = initAppState()
    defer: st.shutdown()
    let rows = st.outputDocs
    for option in OutputOption:
      let row = rows.rowOf("output." & $option)
      doAssert row.label == option.outputLabel and row.explain.len > 0, $row
      if row.change.len > 0:
        doAssert row.change.offeredKind and row.refused.len == 0, $row
    doAssert rows.rowOf("output.selection.shown").explain ==
      "Tick the file the Seismic window shows, and no other.",
      "Only the shown file says another tip"
    doAssert rows.rowOf("output.revision").refused.startsWith(writeRefused(ckSettings)),
      "the Revision refusal is not the settings refusal"
    doAssert rows.rowOf("output.filter").label == "Filter by file name"
    doAssert rows.rowOf("output.revision").refused.contains("output.segyRevision/segdRevision")
    doAssert rows.rowOf("output.names").value == "As the source file"

  block outputTextsNameNoLibrary:
    ## Seen to fail: with the Binary header choice left as "... or library default",
    ## "output.binary says library".
    var st = initAppState()
    defer: st.shutdown()
    for row in st.outputDocs & st.textDocs & st.binaryDocs:
      for text in [row.label, row.explain, row.value, row.change, row.refused, row.whyNot]:
        doAssert "library" notin text.toLowerAscii, row.id & " says library"
    doAssert "library" notin OutputTip.toLowerAscii, "the Output menu tip says library"

  block outputTextWindowOptions:
    ## Seen to fail: giving the Only the shown file row BinShownTip fails "says another tip".
    ## Seen to fail: giving the Save as new row the Save words made the label check fail.
    ## Giving Save as new the words "as for Save" loses the whole template's location.
    var st = initAppState()
    defer: st.shutdown()
    let rows = st.textDocs
    doAssert rows.len == ord(high(TextOption)) + 1, "a Text header control is not described"
    for option in TextOption:
      let row = rows.rowOf("outputText." & $option)
      doAssert row.label == option.textLabel and row.explain == option.textTip, $row
      if row.change.len > 0:
        doAssert row.change.offeredKind and row.refused.len == 0, $row
    doAssert rows.rowOf("outputText.charset.ascii").label == "ASCII"
    doAssert rows.rowOf("outputText.save.new").label == "Save as new"
    doAssert rows.rowOf("outputText.save").change != rows.rowOf("outputText.save.new").change
    for id in ["outputText.save", "outputText.save.new"]:
      doAssert "project.textHeaders.items" in rows.rowOf(id).change,
        id & " does not name the whole template's location"

  block outputBinaryWindowOptions:
    ## Seen to fail: giving the Save as new row the Save words made the label check fail.
    ## Omitting the whole set's location from Save as new's change fails the location check.
    var st = initAppState()
    defer: st.shutdown()
    let rows = st.binaryDocs
    doAssert rows.len == ord(high(BinaryOption)) + 1, "a Binary header control is not described"
    for option in BinaryOption:
      let row = rows.rowOf("outputBinary." & $option)
      doAssert row.label == option.binaryLabel and row.explain == option.binaryTip, $row
      doAssert (row.change.len > 0) != (row.refused.len > 0), "change or refused: " & $row
      if row.change.len > 0:
        doAssert row.change.offeredKind and row.refused.len == 0, $row
    doAssert rows.rowOf("outputBinary.filter").label == "Filter the fields"
    doAssert rows.rowOf("outputBinary.save.new").label == "Save as new"
    doAssert rows.rowOf("outputBinary.save").change != rows.rowOf("outputBinary.save.new").change
    for id in ["outputBinary.save", "outputBinary.save.new"]:
      doAssert "project.binaryHeaders.items" in rows.rowOf(id).change,
        id & " does not name the whole set's location"

  block settingsWindowOptions:
    let saved = Settings()
    let rows = saved.settingsDocs(alKeep)
    let map = saved.noise.noiseDocs
    let window = saved.noise.noiseDocs(ndSettings)
    doAssert map[0].label == "Noise exclusion area" and window[0].label == "Automatic"
    for i, option in [soNoiseAuto, soTimeBox, soRadiusBox]:
      doAssert rows[option].id == map[i].id and (option == soNoiseAuto or
        rows[option].value == map[i].value)
      doAssert rows[option].unit == map[i].unit and map[i].change in rows[option].change
      doAssert rows[option].label == window[i].label and rows[option].explain == window[i].explain
    doAssert rows[soNoiseTime].explain == window[1].explain
    doAssert rows[soNoiseRadius].explain == window[2].explain
    doAssert rows[soKeep].value == "on" and rows[soLook].value == "off"
    doAssert rows[soNoiseAuto].value == "on" and rows[soNoiseTime].value == "off"
    doAssert rows[soStepsBox].value == rows[soFallback].value

  block compareWindowOptions:
    # Formatting unset times as numbers fails the checks for off and span defaults.
    var st = initAppState()
    defer: st.shutdown()
    let rows = st.compareDocs
    doAssert rows.len == ord(high(CompareOption)) + 1
    for option in CompareOption:
      let row = rows[ord(option)]
      doAssert row.id == "compare." & $option, $row
      doAssert row.label == option.compareLabel and row.explain == option.compareTip, $row
      doAssert row.change.offeredKind and row.refused.len == 0, $row
      if option >= cpoDifference:
        doAssert "compareOptions.compareShow" in row.change, $row
    doAssert rows.rowOf("compare.shift.ms").unit == "ms"
    doAssert rows.rowOf("compare.shift.ms").value == "off", "the unset shift is not off"
    doAssert rows.rowOf("compare.from").value == "start of span"
    doAssert rows.rowOf("compare.to").value == "end of span"
    doAssert rows.rowOf("compare.shift.typed").value == "off"
    doAssert rows.rowOf("compare.whole").value == "on"

  block headersWindowOptions:
    var st = initAppState()
    defer: st.shutdown()
    let rows = st.headersDocs
    doAssert rows.len == ord(high(HeadersOption)) + 1 and st.headersDocs(overview = true).len == 7
    doAssert rows[ord(hoFindField)].label == FindLabel,
      "the Headers Find field row differs from the window label"
    doAssert rows[ord(hoScope)].label == "Rows", "the table scope uses the window's Rows label"
    doAssert rows[ord(hoFindValue)].label == findValueText(),
      "the Find value row uses the window's hint"
    var seen: HashSet[string]
    for o in HeadersOption:
      let row = rows[ord(o)]
      doAssert row.id == "headers." & $o and row.id notin seen, $row
      seen.incl row.id
      doAssert row.label == o.headersLabel and row.explain.len > 0, $row
      doAssert (row.change.len > 0) != (row.refused.len > 0), "change or refused: " & $row
      if row.refused.len > 0:
        doAssert row.value == "" and ("user's choice" in row.refused or
          "clipboard" in row.refused), $row
      if o notin {hoTab, hoFollow, hoTraceTab, hoEdits, hoAsDisplayed, hoColumns, hoScope}:
        doAssert not row.available and row.whyNot == NoFileShown, "no file shown: " & $row
      else:
        doAssert row.available and row.whyNot == "", $row
    var s = st.settings
    s.headers.followPointer = false
    s.headers.tableScope = tsFile
    st.apply Command(kind: ckSettings, settings: s)
    for row in st.headersDocs:
      if row.id == "headers.follow-pointer": doAssert row.value == "off", $row
      if row.id == "headers.table-scope.file": doAssert row.value == "on", $row
      if row.id == "headers.table-scope.record": doAssert row.value == "off", $row

  block shotColumnsOptionWords:
    var st = initAppState()
    defer: st.shutdown()
    let docs = st.shotColumnsDocs
    doAssert docs.len == ord(high(ColumnsOption)) + 1, "a row that is no control of Columns"
    for option in ColumnsOption:
      let drawn = columnsWords(option)
      let row = docs[ord(option)]
      doAssert row.id == drawn.id and row.label == drawn.label and row.explain == drawn.explain,
        "Columns display words differ for " & $option
      doAssert (row.change.len > 0) != (row.refused.len > 0), "Columns command for " & $option
      doAssert row.explain.len > 0 and row.value == "", "Columns row of no import " & $option
    doAssert "shotColumnsOptions.map" in docs[ord(coApply)].change,
      "Apply does not name the staged map"
    for (option, field) in [(coDelimiter, "delimiter"), (coSkip, "skipLines"),
        (coHeader, "hasHeader"), (coClock, "clock"), (coPattern, "dateTimePattern"),
        (coSentinels, "sentinels"), (coRole, "roles"), (coName, "names")]:
      let change = docs[ord(option)].change
      doAssert "Apply" in change and "shotColumnsOptions.map" in change and
        field in change, "Apply needs the staged map with its " & field & " changed"
    doAssert PatternTip == columnsWords(coPattern).explain and
      NameTip == columnsWords(coName).explain and PresetsTip == columnsWords(coPresets).explain

  block shotLogOptionWords:
    var st = initAppState()
    defer: st.shutdown()
    let docs = st.shotLogDocs
    for option in ShotLogOption:
      let drawn = shotLogWords(option)
      let row = docs[ord(option)]
      doAssert row.id == drawn.id and row.label == drawn.label and row.explain == drawn.explain,
        "Shot log display words differ for " & $option
      doAssert (row.change.len > 0) != (row.refused.len > 0), "Shot log command for " & $option
    doAssert docs[ord(slFollowPlot)] == st.settings.shotLog.shotLogDocs[0]

  block mapRowsInDrawOrder:
    var st = initAppState()
    defer: st.shutdown()
    let rows = st.mapDocs(MapInputs())
    var ids: seq[string]
    for r in rows:
      doAssert r.id notin ids and r.label.len > 0, "a Map row is repeated or has no label: " & r.id
      ids.add r.id
      doAssert (r.change.len > 0) xor (r.refused.len > 0), "neither change nor refused: " & r.id
      if r.change.len > 0:
        doAssert offeredKind(r.change), r.id & ": " & r.change
      doAssert r.available == (r.whyNot.len == 0), r.id
    for f in st.filterDocs: doAssert f.id in ids, "the filter " & f.id & " is not in the read"
    for n in st.settings.noise.noiseDocs: doAssert n.id in ids, n.id
    for (a, b) in [("map.zoom.out", "map.colour.by"), ("map.colour.by", "map.group.preplot"),
        ("map.group.preplot", "map.template"), ("map.template", "map.fold.stored"),
        ("map.fold.stored", "map.fold.preplot"), ("map.fold.difference", "map.fold.along"),
        ("map.fold.sectors.pick", "map.group.recorded"), ("map.group.recorded", "map.shots"),
        ("map.shots", "map.group.underlays"), ("map.group.underlays",
            "map.filter.dead-in-the-headers"),
        ("map.filter.header-position-disagrees-with-the-survey", "map.filter.tolerance"),
        ("map.filter.tolerance", "map.filter.first-break-off-the-model"),
        ("map.filter.first-break-off-its-neighbours", "map.more.add-underlay"),
        ("map.more.add-underlay", "map.more.lengths.metres")]:
      doAssert ids.find(a) >= 0 and ids.find(b) > ids.find(a), a & " is not before " & b
    for l in st.layerDocs: doAssert l.id notin ids, "a layer popover row is in the read"

  block mapRowsFollowTheState:
    var st = initAppState()
    defer: st.shutdown()
    var s = st.settings
    s.map.colourBy = cbFaults
    s.map.colourSide = 1
    s.map.foldActual = true
    s.map.foldOffsets = "0, 1000"
    s.map.templateBox = true
    st.apply Command(kind: ckSettings, settings: s)
    var inputs = MapInputs()
    inputs.foldWhy[fkPreplot] = "needs a relation file"
    inputs.foldLabels[fkActual] = "Actual fold: max fold 7"
    privateAccess(AppState)
    var entry = initUnderlayEntry("", "/a/b.tif")
    entry.opacity = 0.4
    st.underlays = @[UnderlayRow(id: 1, entry: entry, status: usShown),
      UnderlayRow(id: 2, entry: initUnderlayEntry("", "/a/c.tif"), status: usMissing)]
    let rows = st.mapDocs(inputs)
    doAssert rows.rowOf("map.colour.by").value == "faults"
    doAssert rows.rowOf("map.colour.side").value == "sources"
    doAssert rows.rowOf("map.colour.side").available
    doAssert rows.rowOf("map.fold.actual").value == "on" and
      rows.rowOf("map.fold.actual").label == "Actual fold: max fold 7"
    let preplot = rows.rowOf("map.fold.preplot")
    doAssert not preplot.available and preplot.whyNot == "needs a relation file" and
      preplot.explain == preplot.whyNot, "the fold layer's reason is not its tip"
    doAssert rows.rowOf("map.fold.offsets").value == "0, 1000"
    doAssert rows.rowOf("map.fold.offsets.pick").available
    doAssert not rows.rowOf("map.fold.sectors.pick").available
    doAssert rows.rowOf("map.template.lines").available
    doAssert not rows.rowOf("map.template.inline").available
    doAssert rows.rowOf("map.underlay.show.1").value == "on"
    doAssert rows.rowOf("map.underlay.opacity.1").value == "40%"
    doAssert not rows.rowOf("map.underlay.up.1").available
    doAssert rows.rowOf("map.underlay.down.1").available
    doAssert rows.rowOf("map.underlay.system.1").available
    doAssert not rows.rowOf("map.underlay.file-system.1").available
    doAssert rows.rowOf("map.underlay.find.2").available
    for r in rows:
      doAssert r.id != "map.underlay.find.1", "an absent menu item has a row"
    s.map.colourBy = cbOff
    st.apply Command(kind: ckSettings, settings: s)
    doAssert not st.mapDocs(MapInputs()).rowOf("map.colour.side").available
    doAssert not st.mapDocs(MapInputs()).rowOf("map.more.lengths.metres").available,
      "metres are on offer while no unit is given"
    doAssert st.mapDocs(MapInputs()).rowOf("map.more.lengths.metres").whyNot == NotConvertible
    doAssert not st.mapDocs(MapInputs()).rowOf("map.back").available

  block seismicDrawsOptionWords:
    # The Seismic marks expose widget bounds, not the text sent to ImGui. Check the
    # widget calls and their tooltip arguments for the row or dynamic text they use.
    const gear = staticRead("../src/viewSEG/ui/imgui/plotgear.nim")
    doAssert "igCheckbox(seismicWords(soCursorLine).label.cstring, addr line)" in gear and
      "tip(cursorLineTip(line, turn))" in gear,
      "Seismic must draw the cursor time line label and tip from its option row"
    const strip = staticRead("../src/viewSEG/ui/imgui/tracestrip.nim")
    const filters = staticRead("../src/viewSEG/ui/imgui/plotfilters.nim")
    const gain = staticRead("../src/viewSEG/ui/imgui/plotgain.nim")
    const breaks = staticRead("../src/viewSEG/ui/imgui/breakdraw.nim")
    for (source, widget, option) in [(strip, "igInputText((", soPlace),
        (strip, "igInputText((", soFfid), (gear, "igCheckbox(", soAutoFields),
        (gear, "igCheckbox(", soAcross), (gear, "igCheckbox(", soHideKilled),
        (filters, "igCheckbox(", soAuxFilter), (gain, "igCheckbox(", soGainChoose),
        (breaks, "igCheckbox(", soShowPicks), (breaks, "igCheckbox(", soShowWeak)]:
      doAssert widget & "seismicWords(" & $option & ").label" in source, seismicWords(option).id
    doAssert "tip(timeAcrossTip(across))" in gear
    doAssert "tip(seismicWords(soHideKilled).explain)" in gear
    doAssert "tip(filterAuxTip(hasAux))" in filters
    doAssert "tip(seismicWords(soGainChoose).explain)" in gain
    doAssert "setWrappedTooltip(seismicWords(soShowWeak).explain.cstring)" in breaks
    doAssert "visible hand pick" in breakTip(true, FirstBreaks()),
      "the overlay tooltip omits the hand-pick exception for weak picks"
    let filterDraws = filters.split("\nproc drawOwnFilter*", maxsplit = 1)
    doAssert filterDraws.len == 2, "expected panel and own filter draw routines"
    for i, name in ["panel filter", "own filter"]:
      for option in [soBand, soDc]:
        let call = "igSeparatorText(seismicWords(" & $option & ").label.cstring)"
        doAssert filterDraws[i].count(call) == 1,
          name & " heading must draw " & seismicWords(option).label
    doAssert "tip(seismicWords(soDc).explain)" in filterDraws[0]
    const symbols = staticRead("../src/viewSEG/ui/imgui/symbols.nim")
    doAssert "syDensity = seismicWords(soDensity).label" in symbols
    doAssert "syFirstBreaks = seismicWords(soBreak).label" in symbols
    const sort = staticRead("../src/viewSEG/ui/imgui/plotsort.nim")
    doAssert "igButton(seismicWords(soSortApply).label.cstring," in sort and
      "tip(seismicWords(soSortApply).explain)" in sort
    doAssert "seismicShift(typed, dtMs)" in filters
    doAssert seismicWords(soPlace).label == "Place in the file"
    doAssert seismicWords(soFfid).label == "or FFID"
    doAssert seismicWords(soAutoFields).label == "Automatic fields"
    doAssert filterAuxTip(false) == "This record has no auxiliary traces"
    doAssert cursorLineTip(false, turnOf(orTimeDown)) ==
      "Cursor time line (off): click for a line from the pointer across to the time axis"
    for option in SeismicOption:
      let row = seismicWords(option)
      doAssert (row.change.len > 0) xor (row.refused.len > 0), row.id
      doAssert row.change.len == 0 or offeredKind(row.change), row.change

  block noTableLabelIsWrittenAgainInTheWindow:
    # A label the table owns is drawn from it: no window source holds it as a literal.
    var sources: seq[(string, string)]
    const windows = ["symbols", "plotgear", "plotfilters", "plotgain", "plotsort", "tracestrip",
      "breakdraw", "reopendialog"]
    for name in windows:
      let path = currentSourcePath().parentDir / ".." / "src" / "viewSEG" / "ui" / "imgui" /
        (name & ".nim")
      var code: string
      for line in readFile(path).splitLines:
        if not line.strip.startsWith("#"): code.add line & "\n"
      sources.add (name, code)
    var labels: seq[(string, string)]
    for option in SeismicOption:
      labels.add ("Seismic " & $option, seismicWords(option).label)
    for option in ReopenOption:
      labels.add ("Reopen " & $option, reopenWords(option).label)
    for (name, label) in labels:
      if label.len >= 5:
        for (file, text) in sources:
          doAssert ("\"" & label & "\"") notin text,
            name & " label \"" & label & "\" is written again in " & file

  block reopenDrawsOptionWords:
    # Reopen's marks identify controls. The source records which labels and tips the
    # controls actually receive, including the rows picked inside the radio groups.
    const dialog = staticRead("../src/viewSEG/ui/imgui/reopendialog.nim").replace("\r\n", "\n")
    for (o, widget) in [("roVerify", "igCheckbox("), ("roTwos", "igCheckbox("),
        ("roSwap", "igCheckbox("), ("roFirstFrame", "igCheckbox("),
        ("roDemux", "igTextUnformatted("), ("interval", "igTextUnformatted("),
        ("all", "igCheckbox(("), ("roReopen", "igButton("), ("roDefaults", "igButton("),
        ("roCancel", "igButton("), ("roDecode", "igButton("), ("roSignatureDefaults", "igButton(")]:
      let row = "reopenWords(" & o & ")"
      doAssert widget & row & ".label" in dialog and "tip(" & row & ".explain)" in dialog,
        "Reopen must draw the " & o & " label and tip from its option row"
    for o in ["roStandard", "roReading"]:
      doAssert "igTextUnformatted(reopenWords(" & o & ").label.cstring, nil)" in dialog, o
    doAssert "igButton(reopenWords(roSignatureCancel).label.cstring," in dialog
    for (o, key, group) in [("ReopenStandards[s]", "s", "standard"),
        ("ReopenAccess[a]", "a", "access")]:
      doAssert ("let o = " & o & "\n    let label = reopenWords(o).label & \"##" & group &
        "\" & $ord(" & key & ")\n    if igRadioButton_Bool(label.cstring, ui.choice." &
        group & " == " & key & ")") in dialog, o
    doAssert dialog.count("tip(reopenWords(o).explain)") == 2
    doAssert reopenWords(roVerify).label == "Check every trace header"
    doAssert reopenWords(roVerify).explain ==
      "Read every trace header at the open and report those that disagree with the " &
      "binary header. A fixed-length SEG-Y file is otherwise indexed from its size and 64 " &
      "of its headers. Slower on a large file"
    doAssert reopenWords(roDatInterval).explain ==
      "The file does not state its sample interval: " & $defaultIntervalUs(sgDat) &
      " us is assumed for a .dat. Type the interval the controller was set to."
    doAssert reopenWords(roVibInterval).explain ==
      "The file does not state its sample interval: " & $defaultIntervalUs(sgVib) &
      " us is assumed for a .vib. Type the interval the controller was set to."

  block reopenRowsSayHowToChange:
    for kind in SignatureKind:
      for row in reopenDocs(OpenChoice(), OpenFacts(), kind, "", false):
        doAssert (row.change.len > 0) xor (row.refused.len > 0), "neither: " & row.id
        doAssert row.change.len == 0 or offeredKind(row.change), row.change
    let mux = OpenFacts(kind: skSegd, detected: skSegd, demuxed: true)
    let rows = reopenDocs(OpenChoice(), mux, sgNone, "", false)
    doAssert "openChoice.verifyAll" in rows.rowOf("reopen.verify").change
    doAssert "openChoice.access" in rows.rowOf("reopen.access.mapped").change
    let demux = rows.rowOf("reopen.demux")
    doAssert demux.refused.len > 0 and demux.change.len == 0
    doAssert "reopenPath" in rows.rowOf("reopen.reopen").change

  block reopenDemuxAvailability:
    let mux = OpenFacts(kind: skSegd, detected: skSegd, demuxed: true)
    for standard in StandardChoice:
      let expected = standard in {scDetect, scSegd}
      let choice = OpenChoice(standard: standard, demuxDir: "/copy")
      let rows = reopenDocs(choice, mux, sgNone, "", false)
      let shown = rows.anyIt(it.id == "reopen.demux")
      doAssert shown == expected, "demultiplexed folder visibility for " & $standard
      if shown:
        let demux = rows.rowOf("reopen.demux")
        doAssert demux.value == "/copy" and demux.available
      doAssert rows.rowOf("reopen.verify").available

  block reopenRowsOfAnotherStandard:
    # Seen to fail: with `now.kind` in place of `now.detected` under Detect, "Detect takes the
    # last open's standard"; with no rows for a standard the file was not read as, "SEG-D
    # after SEG-Y".
    proc rowsOf(standard: StandardChoice; now: OpenFacts; twos = false): seq[string] =
      for row in reopenDocs(OpenChoice(standard: standard), now, sgNone, "", false,
          twosMantissas = twos):
        if row.id in ["reopen.twos", "reopen.demux"]: result.add row.id
    const Both = @["reopen.twos", "reopen.demux"]
    let named = OpenFacts(kind: skSegd, detected: skSegy, demuxed: true)
    doAssert rowsOf(scSegd, named) == @["reopen.demux"], "the last open's facts are known"
    doAssert rowsOf(scDetect, named).len == 0, "Detect takes the last open's standard"
    let segy = OpenFacts(kind: skSegy, detected: skSegy)
    doAssert rowsOf(scSegd, segy) == Both, "SEG-D after SEG-Y"
    doAssert rowsOf(scSeg2, segy) == @["reopen.twos"], "SEG-2 after SEG-Y"
    doAssert rowsOf(scDetect, segy).len == 0 and rowsOf(scSegy, segy).len == 0
    let segd = OpenFacts(kind: skSegd, detected: skSegd)
    doAssert rowsOf(scSegy, segd, twos = true).len == 0, "SEG-Y after SEG-D"
    doAssert rowsOf(scDetect, OpenFacts(kind: skSegy, detected: skSegd)) == Both,
      "SEG-D detected after SEG-Y"
    doAssert rowsOf(scDetect, OpenFacts(kind: skSegy, detected: skUnknown)).len == 0

  block everyFilterHasADoc:
    var st = initAppState()
    let docs = st.filterDocs
    doAssert docs.len == ord(high(MapFilter)) + 1, "a filter is missing from the docs"
    var ids: HashSet[string]
    for d in docs:
      doAssert d.id.startsWith("map.filter.") and d.label.len > 0 and d.explain.len > 0, $d
      doAssert d.id == d.id.toLowerAscii and not ids.containsOrIncl(d.id), "id: " & d.id
      doAssert d.value == "off" and "map filters" in d.change and d.refused.len == 0, $d
      doAssert d.available == (d.whyNot.len == 0), "a reason when it is not available: " & $d

  block filterIsOnWhenSettingsSay:
    var st = initAppState()
    var set = st.settings
    set.map.filters.incl mfDead
    st.apply Command(kind: ckSettings, settings: set)
    for d in st.filterDocs:
      doAssert (d.value == "on") == (d.id == "map.filter." & ($mfDead).toLowerAscii.replace(
        ' ', '-')), $d

  block layersHaveDocs:
    withFixtures fx:
      let sps = fx.mapSps()
      var st = initAppState()
      st.apply Command(kind: ckLoadSurvey, paths: @[sps.s])
      doAssert st.settle(st.survey.layers.len == 1)
      let docs = st.layerDocs
      let views = st.mapLayers(MapInk())
      doAssert docs.len == views.len + 1 and views.len >= 2, "docs against layers, and the marks'"
      var ids: HashSet[string]
      for i, d in docs[0 ..< views.len]:
        doAssert d.label.len > 0 and d.explain.len > 0 and d.id.len > 0, $d
        doAssert d.id == d.id.toLowerAscii and not ids.containsOrIncl(d.id), "id: " & d.id
        doAssert d.change.offeredKind, "not an offered command: " & d.change
        doAssert d.label == layerLabel(views[i].name, views[i].points), $d
        doAssert d.value == (if views[i].shown: "on" else: "off"), $d
        doAssert d.explain == layerTip(views[i].key.kind, views[i].role), $d
      doAssert docs[^2].id == "map.layer.highlight", "the highlight has a doc"
      doAssert docs[^1].id == "map.layer.marks" and docs[^1].change.offeredKind, $docs[^1]
      st.apply Command(kind: ckMapLayer, mapLayer: views[0].key, shown: false)
      doAssert st.layerDocs[0].value == "off", "hidden layer reads off"

  block filesRowsAreInDrawOrder:
    var st = initAppState()
    let docs = st.filesDocs
    const ids = ["folder", "data-folder", "open-folder", "refresh", "up", "choose-system",
      "filter", "follow", "subfolders", "signatures", "controller", "vibrator", "sort",
      "enter-folder", "file", "treat-as", "treat-as.automatic", "treat-as.shot",
      "treat-as.continuous", "treat-as.sliced", "trace-order", "trace-order.automatic",
      "trace-order.none", "trace-order.flag", "trace-order.component", "trace-order.station",
      "trace-order.time", "cancel", "wait.cancel", "retry"]
    doAssert docs.mapIt(it.id) == ids.mapIt("files." & it),
      "each Files control has a row in draw order"
    for d in docs:
      doAssert d.label.len > 0 and d.explain.len > 0, $d
      doAssert d.available == (d.whyNot.len == 0), $d
      doAssert (d.change.len == 0) == (d.refused.len > 0), "offered or refused: " & $d
      if d.change.len > 0: doAssert d.change.offeredKind, d.change
    doAssert docs[ord(foSubfolders)].value == "off", "the subfolders value"
    doAssert not docs[ord(foUp)].available and docs[ord(foUp)].whyNot ==
      "The list holds chosen files, not a folder", "up with no folder"
    doAssert not docs[ord(foVibrator)].available and not docs[ord(foController)].available,
      "a sweep drop-down is unavailable without signature files"
    doAssert docs[ord(foDataFolder)].whyNot == "No folder is listed"
    doAssert docs[ord(foTreat)].whyNot == "Right-click a seismic file to use its row menu"
    doAssert not docs[ord(foChooseSystem)].available, "no survey file waits"
    doAssert not docs[ord(foEnterFolder)].available, "no subfolder rows"
    doAssert not docs[ord(foFile)].available, "no file rows"
    doAssert not docs[ord(foRefresh)].available, "nothing to refresh"
    doAssert not docs[ord(foCancel)].available, "no listing to cancel"
    doAssert not docs[ord(foWaitCancel)].available, "no waiting job to cancel"
    doAssert not docs[ord(foRetry)].available, "no listing to retry"

  block filesControlDetails:
    var st = initAppState()
    privateAccess(AppState)
    st.files.folder = "/records"
    st.files.chosen = "/records/shot.sgy"
    st.files.entries.add FileEntry(name: "shot.sgy", path: st.files.chosen, kind: fkSegy)
    st.files.entries[0].treat.grouping = some(tgByComponent)
    st.apply Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
      filter: some("shot"), order: some(FilesOrder(column: fscSize, descending: true))))
    let docs = st.filesDocs
    var tab: array[3, int] = [-1, -1, -1]
    for i, d in docs:
      case d.id
      of "files.data-folder":
        tab[0] = i
        doAssert d.value == "off" and not d.available and d.whyNot == "no project is open"
      of "files.filter":
        doAssert d.value == "shot" and "layout.nif" in d.change and "128 bytes" in d.change,
          "the name filter describes its saved value and byte limit"
      of "files.sort":
        tab[1] = i
        doAssert d.value == "size descending" and d.available and "layout.nif" in d.explain
      of "files.trace-order.component":
        tab[2] = i
        doAssert d.label == "By component" and d.value == "on" and d.available
        doAssert "treatGrouping" in d.change and "component" in d.change
      else: discard
    doAssert 0 < tab[0] and tab[0] < tab[1] and tab[1] < tab[2],
      "data folder, saved sort and row menu follow the window's draw order"
    st.files.entries[0].kind = fkSpsSource
    doAssert not st.filesDocs[ord(foTreat)].available, "a survey row has no Treat as menu"
    st.files.job = JobId(12)
    doAssert not st.filesDocs[ord(foCancel)].available, "a finished listing cannot be cancelled"
    st.files.scanning = true
    let cancel = st.filesDocs[ord(foCancel)]
    doAssert cancel.available and cancel.value == "12", "the running listing offers its job ID"

  block signatureTickMatchesTheListing:
    var st = initAppState()
    privateAccess(AppState)
    for kind in [none(FileKind), some(fkSegy), some(fkDat), some(fkVib)]:
      st.files.entries.setLen(0)
      if kind.isSome:
        st.files.entries.add FileEntry(path: "example", kind: kind.get)
      for listed in [true, false]:
        var settings = st.settings
        settings.files.listSignatureFiles = listed
        st.apply Command(kind: ckSettings, settings: settings)
        let docs = st.filesDocs
        let tick = docs[ord(foSignatures)]
        let hasSignatures = kind in [some(fkDat), some(fkVib)]
        let expected = not listed or hasSignatures
        doAssert tick.available == expected, "Signature files visibility for " &
          $kind & " with tick " & $listed
        doAssert tick.value == (if listed: "on" else: "off")
        doAssert tick.whyNot == (if expected: "" else: "The listing holds no signature files")
        for control in [foController, foVibrator]:
          doAssert docs[ord(control)].available == (listed and hasSignatures),
            $control & " visibility for " & $kind & " with tick " & $listed

  block filesValuesFollowTheState:
    var st = initAppState()
    st.apply Command(kind: ckSubfolders, subfolders: true)
    st.apply Command(kind: ckWindows, window: widFiles, windowPatch: WindowPatch(
      filter: some("shot"), vibrator: some(7)))
    var set = st.settings
    set.files.followLatest = true
    st.apply Command(kind: ckSettings, settings: set)
    let docs = st.filesDocs
    doAssert docs[ord(foSubfolders)].value == "on", "the subfolders value"
    doAssert docs[ord(foFilter)].value == "shot" and docs[ord(foVibrator)].value == "7", $docs
    doAssert docs[ord(foVibrator)].available, "a choice in force is shown"
    doAssert docs[ord(foFollow)].value == "on"

  block fileRowOnlyWhenADrawnRowExists:
    var st = initAppState()
    privateAccess(AppState)
    st.files.folder = "/records"
    proc checkRow(entry: FileEntry; shown: bool; message: string) =
      st.files.entries = @[entry]
      var table = FileTable()
      let book = st.windows.files
      table.update(st.fileList, book.filter, FileOrder(), st.filesSweepFilter)
      doAssert (table.rows.len > 0) == shown, "Files table: " & message
      let answer = st.stateReport(Frontend(), """{"parts":["fileList"]}""")
      let data = parseJson(parseJson(answer)["content"][0]["text"].getStr)
      let rows = data["fileList"]["options"].getElems.filterIt(it["id"].getStr == "files.file")
      doAssert rows.len == 1, "expected one files.file row"
      doAssert rows[0]["available"].getBool == shown, message
      doAssert rows[0]{"whyNot"}.getStr == (if shown: "" else: "No file rows"), message
      doAssert rows[0]["explain"].getStr ==
        "Select a file to show it. A survey file opens in Import survey, or is read again " &
          "if it is on the map."

    checkRow(FileEntry(name: "survey.sps", path: "/records/survey.sps", kind: fkSpsSource),
      true, "an SPS-only folder has a selectable file row")
    st.apply Command(kind: ckWindows, window: widFiles,
      windowPatch: WindowPatch(filter: some("missing")))
    checkRow(FileEntry(name: "shot.sgy", path: "/records/shot.sgy", kind: fkSegy),
      false, "the name filter hides the only SEG-Y row")
    st.apply Command(kind: ckWindows, window: widFiles,
      windowPatch: WindowPatch(filter: some(""), controller: some(8'i64)))
    var set = st.settings
    set.files.listSignatureFiles = true
    st.apply Command(kind: ckSettings, settings: set)
    var sweep = FileEntry(name: "a.dat", path: "/records/a.dat", kind: fkDat)
    sweep.sweep.controller = 7
    sweep.sweep.serialFrom = sfFile
    sweep.sweep.vibrator = 2
    checkRow(sweep, false, "the controller filter hides the only .dat row")
    st.apply Command(kind: ckWindows, window: widFiles,
      windowPatch: WindowPatch(controller: some(-1'i64)))
    set.files.listSignatureFiles = false
    st.apply Command(kind: ckSettings, settings: set)
    checkRow(sweep, false, "only hidden signature files are listed")
    set.files.listSignatureFiles = true
    st.apply Command(kind: ckSettings, settings: set)
    checkRow(sweep, true, "a listed signature file is a file row")
    st.apply Command(kind: ckWindows, window: widFiles,
      windowPatch: WindowPatch(vibrator: some(3)))
    checkRow(sweep, false, "the vibrator filter hides the only .dat row")

    # Individual row tooltips have no text mark. Check the argument passed to the tooltip.
    const window = staticRead("../src/viewSEG/ui/imgui/filelist.nim")
    doAssert "ui.table.update(f, ui.filterText, order, st.filesSweepFilter)" in window,
      "Files must draw rows through its shared sweep filter"
    doAssert "tip(e.path & \"\\n\" & text.size & \", modified \" & text.fullDate" in
      window, "the Files row tooltip must describe the individual file"

  block templateHalfWidthsReadAsTheBoxesDraw:
    var st = initAppState()
    var set = st.settings
    set.map.spreadTemplate.inlineHalf = 12.25
    st.apply Command(kind: ckSettings, settings: set)
    doAssert st.mapDocs(MapInputs()).rowOf("map.template.inline").value == "12.2",
      "the half-width reads with the box's one decimal"

  block spectrumRowsAreWhatTheWindowDraws:
    const window = staticRead("../src/viewSEG/ui/imgui/spectrumwindow.nim").replace("\r\n", "\n")
    for (o, widget) in [("soDb", "igRadioButton_Bool("), ("soLinear", "igRadioButton_Bool("),
        ("soLog", "igCheckbox("), ("soRaw", "igCheckbox("), ("soProcessed", "lockedCheck("),
        ("soResponse", "lockedCheck("),
        ("soTime", "igCheckbox("), ("soReset", "igSmallButton((")]:
      let name = o[2 .. ^1].toLowerAscii & "Row"
      doAssert ("let " & name & " = row(" & o & ")") in window and
        (widget & name & ".label") in window and ("tip(" & name & ".explain)") in window,
        "Spectrum must draw the " & o & " label and tip from its option row"
    doAssert "drawFreeze(name, row(soFreeze).explain," in window
    const chrome = staticRead("../src/viewSEG/ui/imgui/chrome.nim")
    doAssert "style.ItemSpacing.x + igCalcTextSize(FreezeLabel," in chrome and
      "FreezeLabel.cstring" in chrome and "tooltip(tipText, \"\", t)" in chrome,
      "the pin must draw and measure its shared words"
    let spectrum = SpectrumWindow().spectrumRow(soFreeze)
    let spectrogram = spectrogramWords(sgoFreeze)
    doAssert spectrum.label == FreezeLabel and spectrogram.label == FreezeLabel and
      spectrum.explain == FreezeTip and spectrogram.explain == FreezeTip,
      "both Freeze rows must use the pin's words"
    doAssert "let auxRow = w.spectrumRow(soAux)" in window and
      "igSmallButton(auxRow.label.cstring)" in window and "tip(auxRow.explain)" in window
    for literal in ["\"dB\"", "\"Linear\"", "\"Log frequency\"", "\"Raw\"", "\"Processed\"",
        "\"Response\"", "\"Phase\"", "\"Visible time\"", "Reset options", "Filter the Aux"]:
      doAssert (literal & ",") notin window and (literal & ")") notin window,
        "Spectrum writes " & literal & " again in the window"

  block spectrogramDrawsOptionWords:
    # Numeric boxes and the hidden combo ID have no label marks of their own.
    const window = staticRead("../src/viewSEG/ui/imgui/plotwindows.nim")
    for (id, name) in [("sgoFrame", "frame"), ("sgoOverlap", "overlap"), ("sgoFloor", "floor")]:
      doAssert ("let " & name & " = spectrogramWords(" & id & ")") in window and
        (if name == "frame": "label(frame.label)" else: ".label") in window and
        ("tip(" & name & ".explain)") in window,
        "Spectrogram must draw the " & id & " label and tip from its option row"
    doAssert "unit(floor.unit)" in window
    doAssert "mapCombo(spectrogramWords(sgoMap).explain)" in window
    doAssert "frame.unit & \"  \" & overlap.label" in window and
      "overlap.unit & \"  \" & floor.label" in window,
      "Spectrogram must draw the unit of the box before a label from the rows"
    doAssert "igSmallButton((ResetLabel & \"##reset\")" in window and "tip(ResetTip)" in window and
      "drawFreeze(name, FreezeTip," in window,
      "every plot window must draw Reset and Freeze from the shared words"
    doAssert "spectrogramWords(sgoReset).explain == ResetTip" notin window
    doAssert spectrogramWords(sgoReset).explain == ResetTip and
      spectrogramWords(sgoReset).label == ResetLabel and
      spectrogramWords(sgoFreeze).explain == FreezeTip,
      "Spectrogram's Reset and Freeze rows must use the shared words"
    const output = staticRead("../src/viewSEG/ui/imgui/plotoutput.nim")
    const vibWindow = staticRead("../src/viewSEG/ui/imgui/vibsettings.nim")
    const sgDocs = staticRead("../src/viewSEG/core/spectrogramdocs.nim")
    const vibDocs = staticRead("../src/viewSEG/core/vibdocs.nim")
    doAssert "PlotFreeze" notin window and "PlotFreeze" notin output,
      "the old Freeze sentence constant must stay removed"
    doAssert "ResetTip*" notin vibWindow,
      "Reset's tip lives in core"
    doAssert "tip(st.vibSettingTip(w, vsReset))" in vibWindow,
      "the vibrator wheel omits the project's limits"
    doAssert "igSmallButton((ResetLabel & \"##reset\")" in vibWindow and
      "\"Reset options##reset\"" notin vibWindow and "\", and \" & ResetLabel" in vibDocs,
      "the vibrator wheel must draw Reset's shared label"
    doAssert colourMapWords() == "\"grey\", \"red-white-blue\", \"viridis\" or \"red-black\""
    doAssert "\"grey\", \"red-white-blue\"" notin sgDocs, "the colour maps come from the enum"
    doAssert "return freezeRow(\"spectrogram.\" & $w.id, w)" in sgDocs,
      "Spectrogram's Freeze row must be freezeRow"
    doAssert "if w.frozen:" notin sgDocs and "plotFrozen (true or false)" notin sgDocs,
      "Spectrogram must not rebuild the Freeze value or command"

  block envelopeDrawsOptionWords:
    const window = staticRead("../src/viewSEG/ui/imgui/plotwindows.nim")
    for needle in ["line.phaseShowCombo(name, marks, p, changed)",
        "let reference = st.envelopeRow(w, eoReference)", "unit(reference.value)",
        "st.envelopeRow(w, eoFileReference)", "tip(row.explain)"]:
      doAssert needle in window, "Envelope must draw from its option rows: " & needle
    doAssert "if reference.value.len > 0" in window and "if reference.available" notin window,
      "the bar names the reference whenever the row has one, used or not"
    const vib = staticRead("../src/viewSEG/ui/imgui/vibsettings.nim")
    doAssert "PhaseLabel" in vib and "tip(PhaseShowTip)" in vib

  block correlationDrawsOptionWords:
    const window = staticRead("../src/viewSEG/ui/imgui/plotwindows.nim")
    for needle in ["let references = correlationWords(cwReferences)",
        "let reference = st.correlationRow(w, cwReference)",
        "if reference.value.len > 0: label(reference.value)", "tip(references.explain)",
        "line.fileReferenceButton(st.correlationRow(w, cwFileReference))",
        "let lags = correlationWords(cwLags)", "label(lags.label)", "tip(lags.explain)",
        "unit(lags.unit)"]:
      doAssert needle in window, "Correlation must draw from its option rows: " & needle
    doAssert "The lags shown either side" notin window, "the Correlation tips live in core"
    for needle in ["let areaReferences = correlationAreaReferences(w)",
        "tip(areaReferences.explain)", "let areaRecord = st.correlationAreaRecord(w)",
        "tip(areaRecord.explain)"]:
      doAssert needle in window, "the error area must draw from its rows: " & needle
    doAssert "\"References##area\"" notin window, "the error area must not repeat the label"
    let buttonAt = window.find("template fileReferenceButton")
    doAssert buttonAt >= 0
    let buttonBody = window[buttonAt ..< window.find("let mapW", buttonAt)]
    doAssert "let row " in buttonBody and
      buttonBody.find("let row ") < buttonBody.find("row.available"),
      "the record button must bind its row once before testing availability"

  block referenceRowsSayTheHeldReason:
    ## The reference row of an Envelope and of a Correlation window on hand-made answers: the
    ## reason comes whole (full stops, decimals and a dotted name in it), and an answer still
    ## awaited does not drop the shown result's reason. The fallback is empty only while the
    ## first answer is still awaited.
    var st = initAppState()
    defer: st.shutdown()
    const reason = "the reference \"same.interval v1.2\" is 0.5 ms. This file is 2 ms"
    var env = AnalysisWindow(id: 3, view: avEnvelope,
      result: AnalysisResult(view: avEnvelope, reference: "same.interval v1.2", notUsed: reason,
        note: "The reference was not used: " & reason & "."))
    var row = st.envelopeRow(env, eoReference)
    doAssert not row.available and row.whyNot == reason, row.whyNot
    doAssert row.value == "Project's reference: same.interval v1.2", "the bar still names it"
    env.waiting = true
    row = st.envelopeRow(env, eoReference)
    doAssert not row.available and row.whyNot == reason, "that answer is of the plot before"
    env.waiting = false
    env.result.notUsed = ""
    row = st.envelopeRow(env, eoReference)
    doAssert row.available and row.whyNot.len == 0, "a reference in use has no reason"
    env.result.reference = ""
    row = st.envelopeRow(env, eoReference)
    doAssert not row.available and row.whyNot == ChooseReference and row.value.len == 0
    env.waiting = true
    row = st.envelopeRow(env, eoReference)
    doAssert not row.available and row.whyNot.len == 0, "nothing is said while it works"

    var corr = AnalysisWindow(id: 4, view: avCorrelation,
      result: AnalysisResult(view: avCorrelation, reference: "half ms", problem: reason))
    row = st.correlationRow(corr, cwReference)
    doAssert not row.available and row.whyNot == reason, row.whyNot
    doAssert row.value == "Project's reference: half ms", "the bar still names it"
    corr.waiting = true
    row = st.correlationRow(corr, cwReference)
    doAssert not row.available and row.whyNot == reason, "that problem is of the plot before"
    corr.waiting = false
    let bar = correlationWords(cwReferences)
    let area = correlationAreaReferences(corr)
    doAssert area.id == "correlation.4.references.area" and area.available and
      area.label == bar.label and area.explain == bar.explain and area.refused == bar.refused,
      "the error area's References button is the bar's row under another id"
    let barRecord = st.correlationRow(corr, cwFileReference)
    let areaRecord = st.correlationAreaRecord(corr)
    doAssert areaRecord.id == barRecord.id & ".area" and areaRecord.label == barRecord.label and
      areaRecord.change == barRecord.change and
      barRecord.explain.startsWith(areaRecord.explain & ", "),
      "the error area's record button is the bar's row with the shorter tip"
    corr.result.problem = ""
    row = st.correlationRow(corr, cwReference)
    doAssert row.available and row.whyNot.len == 0, "a correlation that drew has no reason"
    # one source for each of the words: no row reads the note or cuts a drawn sentence
    const docs = staticRead("../src/viewSEG/core/plotdocs.nim")
    doAssert ".note" notin docs, "a row must read the reason the answer holds, not its note"
    doAssert "[4 .. ^1]" notin docs, "a row must not cut the article off drawn words"
    for once in ["Open References, where", "The button opens the References window",
        "reference code (21)"]:
      doAssert docs.count(once) == 1, "a second copy of the words: " & once
    doAssert "Choose a reference to see the phase against it." notin docs,
      "that sentence is the analysis's"

  block spectrumRowsSayWhatTheyDo:
    var st = initAppState()
    defer: st.shutdown()
    let fft = SpectrumWindow(id: 1, frozen: true, visibleMs: Span(lo: 100, hi: 350))
    doAssert st.spectra.len == 1, "the live panel is the one window of a new state"
    let rows = st.spectrumDocs & st.spectrumRows(fft)
    var ids: HashSet[string]
    for r in rows:
      doAssert r.id notin ids and r.label.len > 0 and r.id.startsWith("spectrum."), r.id
      ids.incl r.id
      doAssert (r.change.len > 0) xor (r.refused.len > 0), "neither or both: " & r.id
      doAssert r.change.len == 0 or offeredKind(r.change), r.change
      doAssert r.available == (r.whyNot.len == 0), r.id
    var order: seq[string]
    for r in rows: order.add r.id
    doAssert order == ["spectrum.0.db", "spectrum.0.linear", "spectrum.0.log", "spectrum.0.raw",
      "spectrum.0.processed", "spectrum.0.response", "spectrum.0.time", "spectrum.0.freeze",
      "spectrum.1.db",
      "spectrum.1.linear", "spectrum.1.log", "spectrum.1.raw", "spectrum.1.processed",
      "spectrum.1.response",
      "spectrum.1.time", "spectrum.1.reset", "spectrum.1.freeze"],
      "FFT or live controls are out of order: " & $order
    let reset = rows.rowOf("spectrum.1.reset")
    doAssert reset.label == ResetLabel and
      reset.explain == "Back to the built-in options for an FFT window. They are then what " &
        "a new FFT window opens with", reset.explain
    const spectrumSrc = staticRead("../src/viewSEG/core/spectrumdocs.nim")
    doAssert "resetTip(\"an FFT window\", \"a new FFT window\")" in spectrumSrc,
      "the FFT Reset tooltip must be the shared sentence"
    doAssert "label: \"Reset options\"" notin spectrumSrc,
      "the FFT Reset label must be the shared ResetLabel"
    const arch = staticRead("../docs/architecture.md")
    let analysisAt = arch.find("The analysis windows (New plot)")
    let signatureAt = arch.find("## Signature files", analysisAt)
    let paragraph = arch[analysisAt ..< signatureAt]
    doAssert "core/spectrumdocs" in paragraph and "core/plotdocs" in paragraph and
      "the Freeze sentence" notin paragraph, paragraph
    doAssert rows.rowOf("spectrum.0.db").value == "on" and
      rows.rowOf("spectrum.0.linear").value == "off"
    doAssert "spectrumShow (scale: \"linear\")" in rows.rowOf("spectrum.1.linear").change and
      "spectrum (the window's id: 1)" in rows.rowOf("spectrum.1.linear").change
    doAssert rows.rowOf("spectrum.0.time").value == "on" and
      rows.rowOf("spectrum.1.time").value == "off"
    let processed = rows.rowOf("spectrum.0.processed")
    doAssert not processed.available and processed.whyNot == "No filter is on in the plot" and
      processed.explain == processed.whyNot, "the Processed row says why it is locked"
    doAssert processed.value == "off", "a locked box reads off"
    doAssert st.spectra[0].display.processed, "the stored choice stays"
    var filtered = SpectrumWindow(id: 1, processing: Processing(band: pbBandPass))
    filtered.spectrum.processed = @[1.0, 2.0]
    filtered.spectrum.filters = "4-8-60-80 Hz"
    let filteredRows = st.spectrumRows(filtered)
    doAssert filteredRows.rowOf("spectrum.1.processed").available and
      filteredRows.rowOf("spectrum.1.processed").explain ==
      "Through the plot's filters: 4-8-60-80 Hz", "the Processed row says what it went through"
    doAssert filteredRows.rowOf("spectrum.1.response").whyNot ==
      "The plot has no pass band or notch to draw", "the Response row says why it is locked"
    doAssert "is frozen on (100 to 350 ms)" in rows.rowOf("spectrum.1.time").explain,
      "a frozen window's tip names its time"
    doAssert rows.rowOf("spectrum.0.time").explain ==
      "The time the Seismic window shows; off: the whole trace"
    doAssert rows.rowOf("spectrum.1.freeze").explain ==
      "Freeze: keep these traces while the plot moves on" and
      "frozen (true or false)" in rows.rowOf("spectrum.1.freeze").change
    doAssert rows.rowOf("spectrum.1.freeze").value == "on"
    doAssert rows.rowOf("spectrum.1.reset").refused.len > 0

  block fkControlWords:
    const labels = ["From", "to", "floor", "Colour map", "Raw", ResetLabel, FreezeLabel]
    const units = ["ms", "ms", "dB", "", "", "", ""]
    for option in FkOption:
      let words = fkWords(option)
      doAssert words.label == labels[ord(option)] and words.unit == units[ord(option)], $words
      doAssert words.explain.len > 0, $words
    doAssert "Raw leaves out the plot's filters; a trace's own filter and its edits stay." in
      fkWords(fkoRaw).explain, fkWords(fkoRaw).explain
    let docsRoot = currentSourcePath().parentDir.parentDir / "docs"
    doAssert readFile(docsRoot / "plot-window.md").count(
      "a trace's own filter and its edits stay") >= 2, "the f-k Raw pages omit the edits"
    doAssert "plot-window.md#filters" in readFile(docsRoot / "agent-control.md")
    doAssert "../plot-window.md#filters" in readFile(docsRoot / "user" / "keyboard-shortcuts.md")
    doAssert fkWords(fkoReset).explain == ResetTip and fkWords(fkoFreeze).explain == FreezeTip
    doAssert fkWords(fkoFloor) == spectrogramWords(sgoFloor)
    doAssert fkWords(fkoMap) == spectrogramWords(sgoMap)

  block vibratorControlWords:
    const plotPage = staticRead("../docs/plot-window.md")
    doAssert "except Ref" notin plotPage, "the Roles page still claims a Ref exception"
    const labels = ["Ground force:", "Harmonics to", PhaseLabel, "Top frequency (Hz)",
      "Reaction mass", "baseplate", "kg", "Target force (%)", "100 % force =",
      "Set from this sweep", "Advanced: force in pounds", "Force scale: counts per lbf",
      "Hold-down", "Baseplate", "Reaction mass", "Judge set", "B", "A", ResetLabel,
      "Average phase ≤", "Peak phase ≤", "Average distortion ≤", "Peak distortion ≤",
      "Average force ≥", "Peak force ≤", "Same sweep ≤", "Delay ≤", "QC window"]
    for setting in VibSetting:
      let words = vibSettingWords(setting)
      doAssert words.label == labels[ord(setting)], $words
    doAssert vibSettingWords(vsReset).explain == ResetTip and
      vibSettingWords(vsPhase).explain == PhaseShowTip
    doAssert vibWords(voFreeze).explain == FreezeTip and vibWords(voFreeze).label == FreezeLabel

  block vibQcControlWords:
    const folderWindow = staticRead("../src/viewSEG/ui/imgui/vibfolderwindow.nim")
    doAssert "marks.mark(\"vibfolder.problem \" & said)\n      igPopTextWrapPos()" in folderWindow,
      "folder problems must wrap with the totals"
    # Seen to fail: with the window's Include subfolders tip a literal again ("Also run the
    # files below"), "the window's Include subfolders tip is the table's" failed; with Cancel's
    # label given as "Stop", "the window's labels are the table's" failed; with a row's id
    # repeated, "ids are unique" failed.
    var ids: seq[string]
    for option in VibQcOption:
      let words = vibQcWords(option)
      doAssert words.id == $option and words.label.len > 0 and words.explain.len > 0, $words
      doAssert words.id notin ids, "ids are unique: " & words.id
      ids.add words.id
    doAssert SubfoldersTip == vibQcWords(vqSubfolders).explain,
      "the window's Include subfolders tip is the table's"
    doAssert [FolderButton, FilesButton, SubfoldersLabel, RunButton, AllButton, NoneButton,
      CancelButton, CopyButton, ExportButton, FilesTab, ResultsTab, FilterHint] ==
      [vibQcWords(vqFolder).label, vibQcWords(vqFiles).label, vibQcWords(vqSubfolders).label,
      vibQcWords(vqRun).label, vibQcWords(vqAll).label, vibQcWords(vqNone).label,
      vibQcWords(vqCancel).label, vibQcWords(vqCopy).label, vibQcWords(vqExport).label,
      vibQcWords(vqTabFiles).label, vibQcWords(vqTabResults).label,
      vibQcWords(vqFilter).label], "the window's labels are the table's"
    # the window's greyed Run says what the shared rule says
    let off = VibQcConfig(blocked: "Set a QC limit.")
    let on = VibQcConfig(configured: true)
    doAssert runWhyFor(off, true, false, true, 3) == off.blocked
    doAssert runWhyFor(VibQcConfig(configured: true, blocked: "x"), true, false, true, 3) == "x"
    doAssert runWhyFor(on, false, false, false, 0) == NothingChosen
    doAssert runWhyFor(on, true, true, false, 0) == Listing
    doAssert runWhyFor(on, true, false, false, 0) == Listing
    doAssert runWhyFor(on, true, false, true, 0) == NoTicked
    doAssert runWhyFor(on, true, false, true, 2) == ""

  block sharedControlWords:
    # Seen to fail: with reopenIntervalText deleting ".0" again, "1000.05" read "10005"; with
    # the component colour tip lower-casing the explanation and dropping its last character, the
    # tip lost its full stop and "the component colour tip is the row's words" failed.
    doAssert reopenIntervalText(1000.05) == "1000.05"
    doAssert reopenIntervalText(2000.0) == "2000"
    doAssert reopenIntervalText(0.5) == "0.5"
    doAssert reopenIntervalText(NaN) == "", "a NaN interval is blank"
    doAssert reopenIntervalText(0.0) == ""
    doAssert reopenIntervalText(1e15) == "1000000000000000",
      "a large whole interval omits the decimal suffix"
    for doc in componentColourDocs(default(array[4, Rgba])):
      doAssert doc.explain == ComponentColourExplain
      doAssert seismicComponentColourTip(doc) == doc.label & ": " &
        "t" & doc.explain.substr(1), "the component colour tip is the row's words"
    doAssert seismicWords(soShiftClear).explain == "Take the time shift away"
    doAssert correlateTip(true, false, "") == CorrelateWords
    doAssert templateTip(TemplateView(available: false), false) == NeedsRelationFile
    doAssert ProjectReferencePrefix == "Project's reference: "
    doAssert NoVelocityWarning ==
      "Give a velocity: until then the model fitted to the record is shown."
    doAssert lengthLabel(dlSurvey, $suUsFeet & ", " & suUsFeet.abbreviation) ==
      mapWords(moLenSurvey).label & " (US survey feet, ftUS)"
    let root = currentSourcePath.parentDir.parentDir / "src" / "viewSEG"
    doAssert "refNoun(" in readFile(root / "core/analysisreader.nim")
    let plotsSrc = readFile(root / "core/flows/plots.nim")
    doAssert "vibRefNoun(" in plotsSrc
    doAssert "proc vibRefNoun*(state: AppState; w: AnalysisWindow): string\n  ##" in plotsSrc,
      "vibRefNoun's explanation must sit on its forward declaration"
    doAssert "proc vibRefWords*(state: AppState; w: AnalysisWindow): string\n" notin plotsSrc,
      "the unused vibRefWords forward must stay removed"
    doAssert "vibRefNoun(" in readFile(root / "ui/imgui/vibsettings.nim")
    doAssert "vibRefNoun(" in readFile(root / "core/plotdocs.nim")
    doAssert ".replace(\".0\"" notin readFile(root / "core/reopendocs.nim")
    let menus = readFile(root / "ui/imgui/menus.nim")
    let traceMenus = readFile(root / "ui/imgui/tracemenus.nim")
    let mapStrip = readFile(root / "ui/imgui/mapstrip.nim")
    for (file, text, old) in [("menus.nim", menus, "\"First-break overlay\""),
        ("menus.nim", menus, "\"Only traces in the template\""),
        ("menus.nim", menus,
          "Needs a relation file in the project: it says which traces each shot's "),
        ("tracemenus.nim", traceMenus, "\"Take the time shift away\""),
        ("tracemenus.nim", traceMenus, "\"Correlate with the selected reference\""),
        ("mapstrip.nim", mapStrip, "In US survey feet (ftUS: 1200/3937 m)"),
        ("mapstrip.nim", mapStrip, "As the survey gives them (US survey feet, ftUS)"),
        ("mapstrip.nim", mapStrip, "In a strip along the map's bottom"),
        ("mapstrip.nim", mapStrip, " (US survey feet, ftUS)")]:
      doAssert old notin text, file & " restores a menu literal: " & old
    doAssert "lengthLabel(dlSurvey, $suUsFeet & \", \" & suUsFeet.abbreviation)" in mapStrip
    let breakDraw = readFile(root / "ui/imgui/breakdraw.nim")
    doAssert "Give a velocity:" notin breakDraw, "breakdraw copies the velocity warning"
    doAssert readFile(root / "core/seismicdocs.nim").count(NoVelocityWarning) == 1
    for file in ["ui/imgui/vibsettings.nim", "core/plotdocs.nim", "core/analysisreader.nim",
        "core/flows/plots.nim", "core/vibdocs.nim", "view/vibfolderwords.nim"]:
      doAssert "Project's reference: " notin readFile(root / file),
        file & " copies the project-reference prefix"
    doAssert readFile(root / "core/vibjudge.nim").count(ProjectReferencePrefix) == 1

  block coordinateChooserWords:
    ## With Open project grids available when no project is open, "grids with no project".
    var st = initAppState()
    defer: st.shutdown()
    let docs = st.crsDocs
    doAssert docs.len == ord(high(CrsOption)) + 1
    doAssert docs[crsQuery].label ==
      "a code (2278, EPSG:2278) or words of the name, the area or the unit"
    doAssert docs[crsProjected].label == "Projected"
    doAssert docs[crsGeographic].label == "Geographic"
    doAssert docs[crsDeprecated].label == "Include deprecated"
    doAssert docs[crsUse].label == "Use"
    doAssert docs[crsGrids].label == "Open project grids folder"
    doAssert docs[crsOk].label == "OK"
    doAssert docs[crsCancel].label == "Cancel"
    doAssert docs[crsClose].label == "Close"
    for option in CrsOption:
      let row = docs[option]
      doAssert row.id == $option and row.explain.len > 0 and row.value.len == 0, $row
      doAssert (row.change.len > 0) != (row.refused.len > 0), $row
    doAssert not docs[crsGrids].available and docs[crsGrids].whyNot == "No project is open",
      "grids with no project"
    doAssert docs[crsQuery].available and
      "no read of the coordinate-system list" in docs[crsQuery].refused
    doAssert docs[crsUse].change == docs[crsOk].change
    doAssert "command \"project crs\"" in docs[crsOk].change and
      "\"choose crs\" sets the system for one file" in docs[crsOk].change and
      "underlayDo system" in docs[crsOk].change

  block stripGainAndFilterExplain:
    # Every gain and filter option the plot strip names has an explanation.
    # The AGC window and the static high-cut end were empty; so were the other
    # gain and filter rows that had no sentence of their own.
    for option in SeismicOption:
      let row = seismicWords(option)
      if row.id == "seismic.gain" or row.id == "seismic.filter" or
          row.id.startsWith("seismic.gain.") or row.id.startsWith("seismic.filter.") or
          row.id.startsWith("seismic.own-filter."):
        doAssert row.explain.len > 0, row.id & " has an empty explanation"
    let ui = currentSourcePath().parentDir.parentDir / "src" / "viewSEG" / "ui" / "imgui"
    let gain = readFile(ui / "plotgain.nim")
    let filters = readFile(ui / "plotfilters.nim")
    doAssert "tip(seismicWords(soAgcWindow).explain)" in gain,
      "the AGC window box has no tooltip"
    doAssert "tip(gainChoiceTip(" in gain, "a gain type has no tooltip"
    let filterDraws = filters.split("\nproc drawOwnFilter*", maxsplit = 1)
    doAssert filterDraws.len == 2
    doAssert "tip(filterBandTip(" in filterDraws[0], "a pass band has no tooltip"
    doAssert "tip(filterBandTip(" in filterDraws[1],
      "the trace filter's pass band has no tooltip"
    doAssert "tip(filterF4Tip(nyq))" in filterDraws[1],
      "the trace filter's high-cut end has no tooltip"

  block plotControlWords:
    var missing: seq[string]
    for (words, text) in [
        (seismicWords(soFixed).explain, "at 0 dB"),
        (seismicWords(soNormRms).explain, "RMS of the selected scope"),
        (seismicWords(soNormPeak).explain, "largest |x| in the selected scope"),
        (seismicWords(soNormPercentile).explain, "percentile of |x| in the selected scope"),
        (seismicWords(soDbPerSValue).explain, "falling gain"),
        (seismicWords(soPowerValue).explain, "falling curve"),
        (seismicWords(soGainChoose).explain, "offset and other gathers"),
        (seismicWords(soGainChoose).explain, "record of unknown kind"),
        (seismicWords(soUntil).explain, "holds steady"),
        (gainChoiceTip(dgExponential, DisplaySettings()), "holds steady after Until"),
        (seismicWords(soNotchRemove).explain, "Removes this notch."),
        (seismicWords(soNotchAdd).explain, "optional harmonics"),
        (seismicWords(soNotchPreset).explain, "below Nyquist"),
        (notchPresetTip(60), "below Nyquist"),
        (seismicWords(soOwnAfter).explain, "applicable plot filters"),
        (seismicWords(soRaw).explain, "plot filters"),
        (seismicWords(soRaw).explain, "low-end restoration"),
        (seismicWords(soRaw).explain, "own filter still runs"),
        (filterRawTip(Processing(geophone: GeophoneFix(on: true))), "low-end restoration"),
        (filterRawTip(Processing(band: pbHighCut, raw: true)), "low-end restoration"),
        (filterRawTip(Processing()), "plot filter"),
        (filterRawTip(Processing(band: pbHighCut)), "plot filters"),
        (filterRawTip(Processing(band: pbHighCut, raw: true)), "plot filters"),
        (seismicWords(soAuxFilter).explain, "plot filtering"),
        (filterAuxTip(true), "plot filtering")]:
      if text notin words:
        missing.add "Expected " & text & " in " & words
    doAssert missing.len == 0, missing.join("\n")

  block plotControlTips:
    for scale in [1'f32, 2'f32]:
      for control in ["plot.gain agc window", "plot.filters notch add", "plot.ownfilter after",
          "plot.timeshift +500"]:
        checkPlotTip(control, scale)

  echo "toptiondocs: ok"

when isMainModule:
  main()
